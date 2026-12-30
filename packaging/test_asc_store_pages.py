import contextlib
import datetime
import hashlib
import io
import json
import os
import sys
import unittest
import urllib.error
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_listing
import asc_store_pages as pages
import asc_submit

APP = asc_submit.APP
UPLOAD_HOST = "https://upload.example/part"
TODAY = datetime.date(2026, 12, 29)
EXTRA_WORD = "elsewhere"


class FakeStore:
    """App Store Connect as far as asc_store_pages uses it, kept as plain state."""

    def __init__(self):
        self.territories = {"USA": True, "IND": True, "KIR": True, "GBR": True, "FRA": False}
        self.events, self.event_texts, self.event_art = {}, {}, {}
        self.pages, self.versions, self.texts, self.sets, self.shots = {}, {}, {}, {}, {}
        self.offered = {}
        self.assigned = {}
        self.submissions = {}
        self.parts = {}
        self.requests = []
        self.next_id = 0
        self.ignore_event_patch = False
        self.split_schedules = False
        self.refuse_events = False
        self.cancel_polls = 0

    def new_id(self, prefix):
        self.next_id += 1
        return f"{prefix}{self.next_id}"

    def writes(self):
        return [(method, path) for method, path in self.requests if method != "GET"]

    def __call__(self, request, timeout=None):
        method = request.get_method()
        if request.full_url.startswith(UPLOAD_HOST):
            self.requests.append((method, "upload"))
            item_id = request.full_url.rsplit("/", 1)[1]
            self.parts[item_id] = self.parts.get(item_id, b"") + request.data
            return io.BytesIO(b"")
        url = urllib.parse.urlsplit(request.full_url)
        query = dict(urllib.parse.parse_qsl(url.query))
        self.requests.append((method, url.path))
        body = json.loads(request.data) if request.data else None
        code, answer = self.route(method, url.path.strip("/").split("/"), query, body)
        if code >= 400:
            raise urllib.error.HTTPError(request.full_url, code, "error", {},
                                         io.BytesIO(json.dumps(answer).encode()))
        return io.BytesIO(json.dumps(answer).encode() if answer is not None else b"")

    @staticmethod
    def item(item_id, attributes, **relationships):
        found = {"id": item_id, "attributes": dict(attributes)}
        if relationships:
            found["relationships"] = {kind: {"data": data} for kind, data in relationships.items()}
        return found

    def operations(self, item_id, size):
        half = size // 2
        return [{"method": "PUT", "url": f"{UPLOAD_HOST}/{item_id}", "offset": 0, "length": half,
                 "requestHeaders": [{"name": "Content-Type", "value": "image/png"}]},
                {"method": "PUT", "url": f"{UPLOAD_HOST}/{item_id}", "offset": half, "length": size - half,
                 "requestHeaders": []}]

    def stored_schedules(self, schedules):
        """Apple writes times its own way and may group territories otherwise."""
        out = []
        for schedule in schedules:
            groups = [[t] for t in schedule["territories"]] if self.split_schedules else [schedule["territories"]]
            for territories in groups:
                out.append({"territories": territories, **{
                    name: pages.instant(schedule[name]).strftime("%Y-%m-%dT%H:%M:%S.000+00:00")
                    for name in ("publishStart", "eventStart", "eventEnd")}})
        return out

    def route(self, method, parts, query, body):
        version, parts = parts[0], parts[1:]
        attributes = ((body or {}).get("data") or {}).get("attributes") if isinstance((body or {}).get("data"), dict) else None
        rel = lambda name: body["data"]["relationships"][name]["data"]["id"]
        # availability
        if parts == ["apps", APP, "appAvailabilityV2"]:
            return 200, {"data": {"id": "availability"}}
        if version == "v2" and parts == ["appAvailabilities", "availability", "territoryAvailabilities"]:
            return 200, {"data": [self.item(f"ta-{t}", {"available": a}, territory={"type": "territories", "id": t})
                                  for t, a in self.territories.items()]}
        # events
        if parts == ["apps", APP, "appEvents"]:
            return 200, {"data": [self.item(i, e) for i, e in self.events.items()]}
        if parts == ["appEvents"] and method == "POST":
            event_id = self.new_id("event")
            self.events[event_id] = {**attributes, "eventState": "DRAFT",
                                     "territorySchedules": self.stored_schedules(attributes["territorySchedules"])}
            return 201, {"data": {"id": event_id}}
        if parts[0] == "appEvents" and len(parts) == 2:
            if method == "PATCH":
                if not self.ignore_event_patch:
                    change = dict(attributes)
                    if "territorySchedules" in change:
                        change["territorySchedules"] = self.stored_schedules(change["territorySchedules"])
                    self.events[parts[1]].update(change)
                return 200, {}
            return 200, {"data": self.item(parts[1], self.events[parts[1]])}
        if parts[0] == "appEvents" and parts[2:] == ["localizations"]:
            return 200, {"data": [self.item(i, {k: v for k, v in t.items() if k != "event"})
                                  for i, t in self.event_texts.items() if t["event"] == parts[1]]}
        if parts == ["appEventLocalizations"] and method == "POST":
            text_id = self.new_id("etext")
            self.event_texts[text_id] = {"event": rel("appEvent"), **attributes}
            return 201, {"data": {"id": text_id}}
        if parts[0] == "appEventLocalizations" and len(parts) == 2:
            if method == "PATCH":
                self.event_texts[parts[1]].update(attributes)
                return 200, {}
            return 200, {"data": self.item(parts[1], {k: v for k, v in self.event_texts[parts[1]].items()
                                                      if k != "event"})}
        if parts[0] == "appEventLocalizations" and parts[2:] == ["appEventScreenshots"]:
            return 200, {"data": [self.event_picture(i) for i, a in self.event_art.items() if a["text"] == parts[1]]}
        if parts == ["appEventScreenshots"] and method == "POST":
            art_id = self.new_id("eart")
            self.event_art[art_id] = {"text": rel("appEventLocalization"), "fileName": attributes["fileName"],
                                      "appEventAssetType": attributes["appEventAssetType"],
                                      "size": attributes["fileSize"], "state": "AWAITING_UPLOAD"}
            return 201, {"data": {"id": art_id, "attributes": {
                "uploadOperations": self.operations(art_id, attributes["fileSize"])}}}
        if parts[0] == "appEventScreenshots" and len(parts) == 2:
            if method == "DELETE":
                del self.event_art[parts[1]]
                return 204, None
            if method == "PATCH":
                art = self.event_art[parts[1]]
                assert attributes == {"uploaded": True} and len(self.parts[parts[1]]) == art["size"]
                art["state"] = "COMPLETE"
                return 200, {}
            return 200, {"data": self.event_picture(parts[1])}
        # pages
        if parts == ["apps", APP, "appCustomProductPages"]:
            return 200, {"data": [self.item(i, p) for i, p in self.pages.items()]}
        if parts == ["appCustomProductPages"] and method == "POST":
            page_id = self.new_id("page")
            self.pages[page_id] = {"name": attributes["name"], "visible": False,
                                   "url": f"https://apps.apple.com/app/id{APP}?ppid={page_id}"}
            version_id = self.new_id("pv")
            self.versions[version_id] = {"page": page_id, "version": "1", "state": "PREPARE_FOR_SUBMISSION"}
            for included in body["included"]:
                if included["type"] == "appCustomProductPageLocalizations":
                    self.texts[self.new_id("ptext")] = {"version": version_id, **included["attributes"]}
            return 201, {"data": {"id": page_id}}
        if parts[0] == "appCustomProductPages" and len(parts) == 2:
            if method == "PATCH":
                self.pages[parts[1]].update(attributes)
                return 200, {}
            return 200, {"data": self.item(parts[1], self.pages[parts[1]])}
        if parts[0] == "appCustomProductPages" and parts[2:] == ["appCustomProductPageVersions"]:
            return 200, {"data": [self.item(i, {k: v for k, v in v_.items() if k != "page"})
                                  for i, v_ in self.versions.items() if v_["page"] == parts[1]]}
        if parts == ["appCustomProductPageVersions"] and method == "POST":
            page_id = rel("appCustomProductPage")
            number = 1 + max(int(v["version"]) for v in self.versions.values() if v["page"] == page_id)
            version_id = self.new_id("pv")
            self.versions[version_id] = {"page": page_id, "version": str(number), "state": "PREPARE_FOR_SUBMISSION"}
            return 201, {"data": self.item(version_id, self.versions[version_id])}
        if parts[0] == "appCustomProductPageVersions" and len(parts) == 2:
            if method == "PATCH":
                self.versions[parts[1]].update(attributes)
                return 200, {}
            return 200, {"data": self.item(parts[1], {k: v for k, v in self.versions[parts[1]].items() if k != "page"})}
        if parts[0] == "appCustomProductPageVersions" and parts[2:] == ["appCustomProductPageLocalizations"]:
            return 200, {"data": [self.item(i, {k: v for k, v in t.items() if k != "version"})
                                  for i, t in self.texts.items() if t["version"] == parts[1]]}
        if parts == ["appCustomProductPageLocalizations"] and method == "POST":
            text_id = self.new_id("ptext")
            self.texts[text_id] = {"version": rel("appCustomProductPageVersion"), **attributes}
            return 201, {"data": {"id": text_id}}
        if parts[0] == "appCustomProductPageLocalizations" and len(parts) == 2:
            if method == "PATCH":
                self.texts[parts[1]].update(attributes)
                return 200, {}
            return 200, {"data": self.item(parts[1], {k: v for k, v in self.texts[parts[1]].items() if k != "version"})}
        if parts[0] == "appCustomProductPageLocalizations" and parts[2:] == ["appScreenshotSets"]:
            return 200, {"data": [self.item(s, {"screenshotDisplayType": d}) for s, (t, d) in self.sets.items()
                                  if t == parts[1]]}
        if parts[0] == "appCustomProductPageLocalizations" and parts[2:] == ["relationships", "searchKeywords"]:
            held = self.assigned.setdefault(parts[1], set())
            locale = self.texts[parts[1]]["locale"]
            if method == "GET":
                return 200, {"data": [{"type": "appKeywords", "id": i} for i in sorted(held)]}
            ids = {item["id"] for item in body["data"]}
            if method == "POST":
                if not ids <= set(self.offered.get(locale, [])):
                    return 409, {"errors": [{"code": "ENTITY_ERROR.RELATIONSHIP.INVALID"}]}
                held.update(ids)
            else:
                held.difference_update(ids)
            return 204, None
        if parts == ["apps", APP, "searchKeywords"]:
            assert query.get("filter[platform]") == "IOS"
            return 200, {"data": [{"type": "appKeywords", "id": word}
                                  for word in self.offered.get(query.get("filter[locale]"), [])]}
        if parts == ["appScreenshotSets"] and method == "POST":
            set_id = self.new_id("set")
            self.sets[set_id] = (rel("appCustomProductPageLocalization"), attributes["screenshotDisplayType"])
            self.shots[set_id] = []
            return 201, {"data": {"id": set_id}}
        if parts[0] == "appScreenshotSets" and parts[2:] == ["appScreenshots"]:
            return 200, {"data": [self.screenshot(s) for s in self.shots[parts[1]]]}
        if parts[0] == "appScreenshotSets" and parts[2:] == ["relationships", "appScreenshots"]:
            by_id = {s["id"]: s for s in self.shots[parts[1]]}
            assert sorted(by_id) == sorted(item["id"] for item in body["data"])
            self.shots[parts[1]] = [by_id[item["id"]] for item in body["data"]]
            return 204, None
        if parts == ["appScreenshots"] and method == "POST":
            shot_id = self.new_id("shot")
            set_id = rel("appScreenshotSet")
            self.shots[set_id].append({"id": shot_id, "checksum": None, "state": "AWAITING_UPLOAD"})
            return 201, {"data": {"id": shot_id, "attributes": {
                "uploadOperations": self.operations(shot_id, attributes["fileSize"])}}}
        if parts[0] == "appScreenshots" and len(parts) == 2:
            shot = next(s for shots in self.shots.values() for s in shots if s["id"] == parts[1])
            if method == "DELETE":
                for shots in self.shots.values():
                    if shot in shots:
                        shots.remove(shot)
                return 204, None
            if method == "PATCH":
                assert hashlib.md5(self.parts[shot["id"]]).hexdigest() == attributes["sourceFileChecksum"]
                shot.update(checksum=attributes["sourceFileChecksum"], state="COMPLETE")
                return 200, {}
            return 200, {"data": self.screenshot(shot)}
        # review
        if parts == ["reviewSubmissions"] and method == "GET":
            states = query["filter[state]"].split(",")
            return 200, {"data": [self.item(i, {"state": s["state"]}) for i, s in self.submissions.items()
                                  if s["state"] in states]}
        if parts == ["reviewSubmissions"] and method == "POST":
            submission_id = self.new_id("sub")
            self.submissions[submission_id] = {"state": "READY_FOR_REVIEW", "items": []}
            return 201, {"data": {"id": submission_id}}
        if parts[0] == "reviewSubmissions" and parts[2:] == ["items"]:
            return 200, {"data": [self.item(row_id, {"state": "READY_FOR_REVIEW"},
                                            **({kind: {"type": kind + "s", "id": item_id}} if kind != "other" else {}))
                                  for kind, item_id, row_id in self.submissions[parts[1]]["items"]]}
        if parts == ["reviewSubmissionItems"] and method == "POST":
            relations = body["data"]["relationships"]
            [kind] = [k for k in relations if k != "reviewSubmission"]
            target = relations[kind]["data"]["id"]
            if kind == "appEvent" and (self.refuse_events or not self.events[target].get("deepLink")):
                return 409, {"errors": [{"code": "ENTITY_ERROR.ATTRIBUTE.REQUIRED",
                                         "detail": "You must provide a value for the attribute 'deepLink'"}]}
            item_id = self.new_id("item")
            self.submissions[rel("reviewSubmission")]["items"].append((kind, target, item_id))
            return 201, {"data": {"id": item_id}}
        if parts[0] == "reviewSubmissionItems" and len(parts) == 2 and method == "DELETE":
            for submission in self.submissions.values():
                submission["items"] = [item for item in submission["items"] if item[2] != parts[1]]
            return 204, None
        if parts[0] == "reviewSubmissions" and len(parts) == 2 and method == "GET":
            submission = self.submissions[parts[1]]
            if submission["state"] == "CANCELING":
                if self.cancel_polls:
                    self.cancel_polls -= 1
                else:
                    submission["state"] = "COMPLETE"
                    for kind, item_id, _row in submission["items"]:
                        self.versions[item_id]["state"] = "PREPARE_FOR_SUBMISSION"
            return 200, {"data": self.item(parts[1], {"state": submission["state"]})}
        if parts[0] == "reviewSubmissions" and len(parts) == 2 and method == "PATCH" \
                and attributes == {"canceled": True}:
            submission = self.submissions[parts[1]]
            assert submission["state"] == "WAITING_FOR_REVIEW"
            submission["state"] = "CANCELING"
            return 200, {"data": self.item(parts[1], {"state": submission["state"]})}
        if parts[0] == "reviewSubmissions" and len(parts) == 2 and method == "PATCH":
            submission = self.submissions[parts[1]]
            assert attributes == {"submitted": True}
            submission["state"] = "WAITING_FOR_REVIEW"
            for kind, item_id, _row in submission["items"]:
                if kind == "appEvent":
                    self.events[item_id]["eventState"] = "WAITING_FOR_REVIEW"
                elif kind == "appCustomProductPageVersion":
                    self.versions[item_id]["state"] = "WAITING_FOR_REVIEW"
            return 200, {"data": self.item(parts[1], {"state": submission["state"]})}
        raise AssertionError(f"unexpected {method} /{version}/{'/'.join(parts)}")

    def event_picture(self, art_id):
        art = self.event_art[art_id]
        return self.item(art_id, {"fileName": art["fileName"], "appEventAssetType": art["appEventAssetType"],
                                  "assetDeliveryState": {"state": art["state"]}})

    def screenshot(self, shot):
        return self.item(shot["id"], {"sourceFileChecksum": shot["checksum"],
                                      "assetDeliveryState": {"state": shot["state"]}})


class AscStorePagesTest(unittest.TestCase):
    def setUp(self):
        self.api = FakeStore()
        self.patch(asc_submit.urllib.request, "urlopen", self.api)
        self.patch(asc_submit, "token", lambda: "token")
        self.patch(asc_listing, "DELIVERY_POLL_SECONDS", 0)
        self.patch(asc_listing.time, "sleep", lambda seconds: None)
        self.patch(pages, "today", lambda: TODAY)
        self.patch(pages, "now", lambda: datetime.datetime(2026, 12, 29, 6, tzinfo=datetime.timezone.utc))
        pages.OFFERED.clear()
        self.addCleanup(pages.OFFERED.clear)
        self.addCleanup(os.environ.pop, "START", None)
        os.environ.pop("START", None)
        self.copy = pages.event_copy()
        self.page_files = pages.page_copies()
        for page in self.page_files:
            for locale, words in page["keywords"].items():
                self.api.offered.setdefault(locale, [EXTRA_WORD]).extend(words)

    def patch(self, owner, name, value):
        original = getattr(owner, name)
        setattr(owner, name, value)
        self.addCleanup(setattr, owner, name, original)

    def run_mode(self, mode, dry_run=False):
        pages.OFFERED.clear()
        with contextlib.redirect_stdout(io.StringIO()) as out:
            try:
                pages.MODES[mode](dry_run)
            except SystemExit as stop:
                return out.getvalue(), str(stop.code)
        return out.getvalue(), None

    def local(self, schedules, territory, name="eventStart"):
        zone = pages.zoneinfo.ZoneInfo(pages.zones()[territory])
        return pages.by_territory(schedules)[territory][
            ("publishStart", "eventStart", "eventEnd").index(name)].astimezone(zone)

    # files and dates

    def test_check_passes_on_the_repository(self):
        out, failed = self.run_mode("check")
        self.assertIsNone(failed)
        self.assertIn("within Apple's limits", out)
        self.assertEqual(self.api.requests, [])

    def test_every_territory_starts_at_local_midnight_on_the_start_day(self):
        schedules = pages.schedules(self.copy, sorted(pages.zones()))
        for territory in pages.zones():
            start = self.local(schedules, territory)
            self.assertEqual((start.date(), start.time()), (datetime.date(2026, 12, 31), datetime.time(0)), territory)
            self.assertEqual(self.local(schedules, territory, "eventEnd").date(),
                             datetime.date(2026, 12, 31) + datetime.timedelta(days=self.copy["days"]))
            self.assertEqual(self.local(schedules, territory, "publishStart").date(), datetime.date(2026, 12, 30))
        moments = pages.by_territory(schedules)
        self.assertEqual(pages.iso(moments["USA"][1]), "2026-12-31T05:00:00Z")
        self.assertEqual(pages.iso(moments["IND"][1]), "2026-12-30T18:30:00Z")
        self.assertEqual(pages.iso(moments["KIR"][1]), "2026-12-30T12:00:00Z")

    def test_the_start_moves_a_day_for_each_day_it_is_sent_later(self):
        self.assertEqual(pages.start_day(self.copy), datetime.date(2026, 12, 31))
        self.patch(pages, "today", lambda: datetime.date(2027, 1, 2))
        self.assertEqual(pages.start_day(self.copy), datetime.date(2027, 1, 4))
        os.environ["START"] = "2027-01-09"
        self.assertEqual(pages.start_day(self.copy), datetime.date(2027, 1, 9))
        os.environ["START"] = "9 Jan"
        with self.assertRaises(SystemExit):
            pages.start_day(self.copy)

    def test_a_territory_without_a_zone_is_refused(self):
        with self.assertRaises(SystemExit) as stop:
            pages.schedules(self.copy, ["USA", "ZZZ"])
        self.assertIn("ZZZ", str(stop.exception.code))

    def test_a_page_keyword_on_two_pages_is_refused(self):
        twice = [dict(page, keywords=dict(page["keywords"])) for page in self.page_files]
        twice[1]["keywords"]["en-US"] = twice[1]["keywords"]["en-US"] + [twice[0]["keywords"]["en-US"][0]]
        loaded = iter(twice)
        load = asc_listing.load
        self.patch(asc_listing, "load", lambda path: dict(next(loaded)) if path.startswith(pages.PAGES) else load(path))
        with self.assertRaises(SystemExit) as stop:
            pages.page_copies()
        self.assertIn("is on both", str(stop.exception.code))

    # event

    def test_event_dry_run_writes_nothing(self):
        out, failed = self.run_mode("event", dry_run=True)
        self.assertIsNone(failed)
        self.assertEqual(self.api.writes(), [])
        self.assertIn("4 territories", out)
        self.assertIn("event is added", out)
        self.assertIn("dry run: nothing was written", out)

    def test_event_is_made_with_its_text_and_pictures_and_read_back(self):
        out, failed = self.run_mode("event")
        self.assertIsNone(failed, out)
        [(event_id, event)] = self.api.events.items()
        self.assertEqual(event["referenceName"], "1.37.0 Notebooks")
        self.assertEqual(event["badge"], "MAJOR_UPDATE")
        self.assertEqual(sorted(pages.by_territory(event["territorySchedules"])), ["GBR", "IND", "KIR", "USA"])
        self.assertEqual(self.local(event["territorySchedules"], "IND").isoformat(), "2026-12-31T00:00:00+05:30")
        [text] = self.api.event_texts.values()
        self.assertEqual(text["name"], "Notebooks for Every Project")
        kinds = sorted(art["appEventAssetType"] for art in self.api.event_art.values())
        self.assertEqual(kinds, ["EVENT_CARD", "EVENT_DETAILS_PAGE"])
        for art_id, art in self.api.event_art.items():
            path = self.copy["art"][art["appEventAssetType"]]
            with open(path, "rb") as handle:
                self.assertEqual(self.api.parts[art_id], handle.read())
        self.assertIn("read back as sent; nothing was sent for review", out)
        self.assertNotIn(UPLOAD_HOST, out)
        self.assertEqual(self.api.submissions, {})

    def test_event_run_twice_writes_nothing_the_second_time(self):
        self.run_mode("event")
        self.api.split_schedules = True
        before = len(self.api.writes())
        out, failed = self.run_mode("event")
        self.assertIsNone(failed, out)
        self.assertEqual(len(self.api.writes()), before)
        self.assertIn("its settings already match", out)
        self.assertEqual(len(self.api.events), 1)

    def test_event_sent_later_moves_its_schedule(self):
        self.run_mode("event")
        self.patch(pages, "today", lambda: datetime.date(2026, 12, 30))
        out, failed = self.run_mode("event")
        self.assertIsNone(failed, out)
        self.assertIn("changes: territorySchedules", out)
        [event] = self.api.events.values()
        self.assertEqual(self.local(event["territorySchedules"], "USA").date(), datetime.date(2027, 1, 1))

    def test_event_changed_picture_is_replaced(self):
        self.run_mode("event")
        [card] = [i for i, a in self.api.event_art.items() if a["appEventAssetType"] == "EVENT_CARD"]
        self.api.event_art[card]["fileName"] = "someone-else.png"
        out, failed = self.run_mode("event")
        self.assertIsNone(failed, out)
        self.assertNotIn(card, self.api.event_art)
        self.assertEqual(len(self.api.event_art), 2)
        self.assertIn(("DELETE", f"/v1/appEventScreenshots/{card}"), self.api.writes())

    def test_event_with_apple_is_left_alone(self):
        self.run_mode("event")
        [event] = self.api.events.values()
        event["eventState"] = "WAITING_FOR_REVIEW"
        before = len(self.api.writes())
        _, failed = self.run_mode("event")
        self.assertIn("only a draft or a rejected event is changed", failed)
        self.assertEqual(len(self.api.writes()), before)

    def test_event_fails_when_apple_holds_another_schedule(self):
        self.run_mode("event")
        self.api.ignore_event_patch = True
        self.patch(pages, "today", lambda: datetime.date(2026, 12, 30))
        _, failed = self.run_mode("event")
        self.assertIn("read back the event: territorySchedules", failed)

    def test_event_only_schedules_territories_where_the_app_is(self):
        self.run_mode("event")
        [event] = self.api.events.values()
        self.assertNotIn("FRA", pages.by_territory(event["territorySchedules"]))

    def test_a_failed_upload_never_prints_its_url(self):
        def refuse(request, timeout=None):
            if request.full_url.startswith(UPLOAD_HOST):
                raise urllib.error.HTTPError(request.full_url, 403, "forbidden", {}, io.BytesIO(b""))
            return self.api(request, timeout)

        self.patch(asc_submit.urllib.request, "urlopen", refuse)
        out, failed = self.run_mode("event")
        self.assertIn("failed with 403", failed)
        self.assertNotIn(UPLOAD_HOST, failed + out)

    # pages

    def test_pages_dry_run_writes_nothing(self):
        out, failed = self.run_mode("pages", dry_run=True)
        self.assertIsNone(failed, out)
        self.assertEqual(self.api.writes(), [])
        for name in ("Planner", "Calculator", "Voice"):
            self.assertIn(f"page {name!r}: is made", out)
        self.assertIn("dry run: nothing was written", out)

    def test_pages_are_made_with_text_screenshots_and_keywords(self):
        out, failed = self.run_mode("pages")
        self.assertIsNone(failed, out)
        self.assertEqual(sorted(p["name"] for p in self.api.pages.values()), ["Calculator", "Planner", "Voice"])
        for page in self.page_files:
            [page_id] = [i for i, p in self.api.pages.items() if p["name"] == page["name"]]
            [version_id] = [i for i, v in self.api.versions.items() if v["page"] == page_id]
            texts = {t["locale"]: i for i, t in self.api.texts.items() if t["version"] == version_id}
            self.assertEqual(sorted(texts), sorted(page["keywords"]))
            for locale, text_id in texts.items():
                self.assertEqual(self.api.texts[text_id]["promotionalText"], page["promotionalText"])
                self.assertEqual(self.api.assigned[text_id], set(page["keywords"][locale]))
            sets = {d: s for s, (t, d) in self.api.sets.items() if t == texts["en-US"]}
            for display, files in page["screenshots"].items():
                self.assertEqual([shot["checksum"] for shot in self.api.shots[sets[display]]],
                                 [asc_listing.md5_of(os.path.join(pages.ASSETS, name)) for name in files])
        self.assertIn("read back as sent; nothing was sent for review", out)
        self.assertNotIn(UPLOAD_HOST, out)
        self.assertEqual(self.api.submissions, {})

    def test_pages_run_twice_write_nothing_the_second_time(self):
        self.run_mode("pages")
        before = len(self.api.writes())
        out, failed = self.run_mode("pages")
        self.assertIsNone(failed, out)
        self.assertEqual(len(self.api.writes()), before)
        self.assertEqual(len(self.api.pages), 3)

    def test_a_keyword_apple_does_not_offer_is_named_and_left_out(self):
        self.api.offered["vi"].remove("busy")
        out, failed = self.run_mode("pages")
        self.assertIsNone(failed, out)
        self.assertIn("not offered: busy", out)
        self.assertIn("not offered, so not assigned", out)

    def test_a_keyword_someone_else_ticked_is_taken_off(self):
        self.run_mode("pages")
        [planner] = [i for i, p in self.api.pages.items() if p["name"] == "Planner"]
        [text] = [i for i, t in self.api.texts.items() if t["locale"] == "en-US"
                  and self.api.versions[t["version"]]["page"] == planner]
        self.api.assigned[text].add(EXTRA_WORD)
        out, failed = self.run_mode("pages")
        self.assertIsNone(failed, out)
        self.assertNotIn(EXTRA_WORD, self.api.assigned[text])

    def test_a_page_in_review_is_left_alone(self):
        self.run_mode("pages")
        for version in self.api.versions.values():
            version["state"] = "IN_REVIEW"
        before = len(self.api.writes())
        out, failed = self.run_mode("pages")
        self.assertIsNone(failed, out)
        self.assertEqual(len(self.api.writes()), before)
        self.assertIn("IN_REVIEW with Apple; left as it is", out)

    def test_an_approved_page_is_made_visible(self):
        self.run_mode("pages")
        for version in self.api.versions.values():
            version["state"] = "APPROVED"
        out, failed = self.run_mode("pages")
        self.assertIsNone(failed, out)
        self.assertTrue(all(page["visible"] for page in self.api.pages.values()))
        self.assertIn("visible in search, read back", out)

    def test_pages_fail_when_a_keyword_does_not_read_back(self):
        original = self.api.route

        def forgetful(method, parts, query, body):
            code, answer = original(method, parts, query, body)
            if parts[-1] == "searchKeywords" and parts[0] == "v1" and parts[1] == "appCustomProductPageLocalizations" \
                    and method == "GET" and answer["data"]:
                answer = {"data": answer["data"][1:]}
            return code, answer

        self.api.route = forgetful
        _, failed = self.run_mode("pages")
        self.assertIn("its keywords are not the ones sent", failed)

    # submit

    def write_everything(self):
        self.run_mode("event")
        self.run_mode("pages")

    def test_submit_before_the_event_is_written_sends_nothing(self):
        _, failed = self.run_mode("submit")
        self.assertIn("run event first", failed)
        self.assertEqual(self.api.writes(), [])

    def test_submit_dry_run_sends_nothing(self):
        self.write_everything()
        before = len(self.api.writes())
        out, failed = self.run_mode("submit", dry_run=True)
        self.assertIsNone(failed, out)
        self.assertEqual(len(self.api.writes()), before)
        self.assertIn("sends event '1.37.0 Notebooks'", out)
        self.assertEqual(out.count("sends page"), 3)

    def test_submit_sends_the_event_and_the_three_pages_together(self):
        self.write_everything()
        out, failed = self.run_mode("submit")
        self.assertIsNone(failed, out)
        [submission] = self.api.submissions.values()
        self.assertEqual(submission["state"], "WAITING_FOR_REVIEW")
        self.assertEqual(sorted(kind for kind, _, _ in submission["items"]),
                         ["appCustomProductPageVersion"] * 3 + ["appEvent"])
        self.assertIn("WAITING_FOR_REVIEW", out)

    def test_submit_refuses_an_event_written_for_an_earlier_day(self):
        self.write_everything()
        self.patch(pages, "today", lambda: datetime.date(2026, 12, 30))
        before = len(self.api.writes())
        _, failed = self.run_mode("submit")
        self.assertIn("doesn't start at 00:00 on 2027-01-01", failed)
        self.assertEqual(len(self.api.writes()), before)

    def test_submit_refuses_an_open_submission_holding_something_else(self):
        self.write_everything()
        self.api.submissions["sub-x"] = {"state": "READY_FOR_REVIEW", "items": [("appStoreVersion", "v-1", "row-1")]}
        before = len(self.api.writes())
        _, failed = self.run_mode("submit")
        self.assertIn("holds something else", failed)
        self.assertEqual(len(self.api.writes()), before)

    def test_submit_counts_an_item_it_cannot_read_as_something_else(self):
        self.write_everything()
        self.api.submissions["sub-x"] = {"state": "READY_FOR_REVIEW", "items": [("other", "iap-1", "row-1")]}
        _, failed = self.run_mode("submit")
        self.assertIn("holds something else", failed)

    def test_a_rejected_event_and_page_are_sent_again_in_the_answered_submission(self):
        self.write_everything()
        self.run_mode("submit")
        [(submission_id, submission)] = self.api.submissions.items()
        submission["state"] = "UNRESOLVED_ISSUES"
        for event in self.api.events.values():
            event["eventState"] = "REJECTED"
        for version in self.api.versions.values():
            version["state"] = "REJECTED"
        out, failed = self.run_mode("submit")
        self.assertIsNone(failed, out)
        self.assertEqual(list(self.api.submissions), [submission_id])
        self.assertEqual(submission["state"], "WAITING_FOR_REVIEW")
        self.assertEqual(len(submission["items"]), 4)

    def test_submit_pages_only_leaves_the_event_and_fills_the_empty_unsent_submission(self):
        self.write_everything()
        [event] = self.api.events.values()
        before = dict(event)
        self.api.submissions["sub-left"] = {"state": "READY_FOR_REVIEW", "items": []}
        writes = len(self.api.writes())
        with contextlib.redirect_stdout(io.StringIO()) as out:
            pages.submit(False, pages_only=True)
        self.assertEqual(list(self.api.submissions), ["sub-left"])
        submission = self.api.submissions["sub-left"]
        self.assertEqual(submission["state"], "WAITING_FOR_REVIEW")
        self.assertEqual(sorted(kind for kind, _, _ in submission["items"]), ["appCustomProductPageVersion"] * 3)
        self.assertEqual(event, before)
        self.assertEqual([path for _, path in self.api.writes()[writes:] if "appEvent" in path], [])
        self.assertIn("left as it is (pages only)", out.getvalue())
        self.assertNotIn("sends event", out.getvalue())

    def test_an_item_apple_refuses_is_taken_out_with_the_ones_added_before_it(self):
        self.write_everything()
        self.api.refuse_events = True
        original = pages.submit_items

        def pages_first():
            items = original()
            return sorted(items, key=lambda item: item[0] == "appEvent")

        self.patch(pages, "submit_items", lambda pages_only=False: pages_first())
        out, failed = self.run_mode("submit")
        self.assertIn("409", failed)
        self.assertIn("taken out again", out)
        [submission] = self.api.submissions.values()
        self.assertEqual((submission["state"], submission["items"]), ("READY_FOR_REVIEW", []))
        self.assertTrue(all(v["state"] == "PREPARE_FOR_SUBMISSION" for v in self.api.versions.values()))

    def test_an_event_without_a_deep_link_is_refused_before_any_request(self):
        load = asc_listing.load

        def no_link(path):
            found = load(path)
            if path.startswith(pages.EVENTS) and "referenceName" in found:
                found["deepLink"] = ""
            return found

        self.patch(asc_listing, "load", no_link)
        out, failed = self.run_mode("check")
        self.assertIn("deepLink", failed)
        _, failed = self.run_mode("event")
        self.assertIn("Apple sends no event without one", failed)
        self.assertEqual(self.api.requests, [])

    def test_the_event_is_written_with_its_deep_link(self):
        self.run_mode("event")
        [event] = self.api.events.values()
        self.assertEqual(event["deepLink"], "kapynotes://notebooks")
        event["deepLink"] = None
        out, failed = self.run_mode("event")
        self.assertIsNone(failed, out)
        self.assertIn("changes: deepLink", out)
        self.assertEqual(event["deepLink"], "kapynotes://notebooks")

    # withdraw

    def two_submissions(self):
        """The pages in one review submission and the event in another, both waiting."""
        self.write_everything()
        with contextlib.redirect_stdout(io.StringIO()):
            pages.submit(False, pages_only=True)
        [page_sub] = self.api.submissions
        self.run_mode("submit")
        [event_sub] = [i for i in self.api.submissions if i != page_sub]
        self.assertEqual([k for k, _, _ in self.api.submissions[event_sub]["items"]], ["appEvent"])
        return page_sub, event_sub

    def test_withdraw_takes_back_the_pages_and_leaves_the_event(self):
        page_sub, event_sub = self.two_submissions()
        self.api.cancel_polls = 2
        out, failed = self.run_mode("withdraw")
        self.assertIsNone(failed, out)
        self.assertEqual(self.api.submissions[page_sub]["state"], "COMPLETE")
        self.assertEqual(self.api.submissions[event_sub]["state"], "WAITING_FOR_REVIEW")
        self.assertTrue(all(v["state"] == "PREPARE_FOR_SUBMISSION" for v in self.api.versions.values()))
        [event] = self.api.events.values()
        self.assertEqual(event["eventState"], "WAITING_FOR_REVIEW")
        self.assertIn("event '1.37.0 Notebooks': WAITING_FOR_REVIEW", out)
        self.assertIn(f"review submission {event_sub}: WAITING_FOR_REVIEW, holding appEvent", out)
        self.assertIn("page 'Planner': 1 PREPARE_FOR_SUBMISSION", out)
        self.assertEqual([w for w in self.api.writes()[-1:]], [("PATCH", f"/v1/reviewSubmissions/{page_sub}")])

    def test_withdrawn_pages_can_be_sent_again(self):
        self.two_submissions()
        self.run_mode("withdraw")
        with contextlib.redirect_stdout(io.StringIO()) as out:
            pages.submit(False, pages_only=True)
        self.assertEqual(out.getvalue().count("sends page"), 3)
        self.assertTrue(all(v["state"] == "WAITING_FOR_REVIEW" for v in self.api.versions.values()))

    def test_withdraw_dry_run_changes_nothing(self):
        self.two_submissions()
        before = len(self.api.writes())
        out, failed = self.run_mode("withdraw", dry_run=True)
        self.assertIsNone(failed, out)
        self.assertEqual(len(self.api.writes()), before)
        self.assertIn("would be taken back", out)

    def test_withdraw_leaves_pages_in_review(self):
        page_sub, _ = self.two_submissions()
        self.api.submissions[page_sub]["state"] = "IN_REVIEW"
        for version in self.api.versions.values():
            version["state"] = "IN_REVIEW"
        before = len(self.api.writes())
        out, failed = self.run_mode("withdraw")
        self.assertIn("is IN_REVIEW", failed)
        self.assertIn("Nothing was changed", failed)
        self.assertEqual(len(self.api.writes()), before)

    def test_withdraw_leaves_a_waiting_submission_with_one_page_already_in_review(self):
        page_sub, _ = self.two_submissions()
        next(iter(self.api.versions.values()))["state"] = "IN_REVIEW"
        before = len(self.api.writes())
        _, failed = self.run_mode("withdraw")
        self.assertIn("Nothing was changed", failed)
        self.assertEqual(len(self.api.writes()), before)

    def test_withdraw_changes_nothing_when_the_pages_are_through(self):
        page_sub, event_sub = self.two_submissions()
        self.api.submissions[page_sub]["state"] = "COMPLETE"
        for version in self.api.versions.values():
            version["state"] = "APPROVED"
        before = len(self.api.writes())
        out, failed = self.run_mode("withdraw")
        self.assertIsNone(failed, out)
        self.assertIn("nothing to take back", out)
        self.assertEqual(len(self.api.writes()), before)
        self.assertEqual(self.api.submissions[event_sub]["state"], "WAITING_FOR_REVIEW")

    def test_withdraw_refuses_a_submission_holding_anything_beside_the_pages(self):
        page_sub, _ = self.two_submissions()
        self.api.submissions[page_sub]["items"].append(("appStoreVersion", "v-141", "row-x"))
        before = len(self.api.writes())
        _, failed = self.run_mode("withdraw")
        self.assertIn("holds appStoreVersion beside the pages", failed)
        self.assertEqual(len(self.api.writes()), before)

    def test_status_reads_only(self):
        self.write_everything()
        self.run_mode("submit")
        before = len(self.api.writes())
        out, failed = self.run_mode("status")
        self.assertIsNone(failed, out)
        self.assertEqual(len(self.api.writes()), before)
        self.assertIn("event '1.37.0 Notebooks': WAITING_FOR_REVIEW", out)
        self.assertIn("review submission", out)

    def test_nothing_touches_an_app_store_version_or_a_product(self):
        self.write_everything()
        self.run_mode("submit")
        touched = [path for method, path in self.api.writes()
                   if any(word in path for word in ("appStoreVersion", "inAppPurchase", "subscription", "appInfo"))]
        self.assertEqual(touched, [])


if __name__ == "__main__":
    unittest.main()
