import base64
import contextlib
import copy
import hashlib
import io
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import urllib.error
import urllib.parse
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_listing
import asc_submit

UPLOAD_HOST = "https://upload.example/part"
SIGNER = asc_submit.token


def png(width, height, colour_type=2, tag=b""):
    header = struct.pack(">II5B", width, height, 8, colour_type, 0, 0, 0)
    chunk = b"IHDR" + header
    return (b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + chunk
            + struct.pack(">I", zlib.crc32(chunk)) + tag)


class FakeAsc:
    """App Store Connect as far as asc_listing uses it, kept as plain state."""

    def __init__(self):
        self.versions = {
            "v-live": {"versionString": "1.35.23", "state": "READY_FOR_SALE"},
            "v-new": {"versionString": "1.35.24", "state": "PREPARE_FOR_SUBMISSION"},
        }
        self.localizations = {
            "l-live": {"version": "v-live", "locale": "en-US", "promotionalText": "Old promo",
                       "description": "Live text", "keywords": "live", "whatsNew": "Live notes"},
            "l-new": {"version": "v-new", "locale": "en-US", "promotionalText": "Old promo",
                      "description": "Old text", "keywords": "old", "whatsNew": "Release notes"},
        }
        self.app_infos = {"i-live": "READY_FOR_DISTRIBUTION", "i-new": "PREPARE_FOR_SUBMISSION"}
        self.info_localizations = {
            "il-live": {"info": "i-live", "locale": "en-US", "name": "Kapy Notes", "subtitle": "Old"},
            "il-new": {"info": "i-new", "locale": "en-US", "name": "Kapy Notes", "subtitle": "Old"},
        }
        self.sets = {"s-live": ("l-live", "APP_IPHONE_67"), "s-phone": ("l-new", "APP_IPHONE_67"),
                     "s-pad": ("l-new", "APP_IPAD_PRO_3GEN_129")}
        self.shots = {
            "s-live": [self.shot(f"live{i}", "old") for i in range(5)],
            "s-phone": [self.shot(f"old{i}", f"old{i}") for i in range(5)],
            "s-pad": [self.shot(f"pad{i}", f"pad{i}") for i in range(5)],
        }
        self.parts = {}
        self.requests = []
        self.ignore_reorder = False
        self.uploads_go_first = False
        self.ignore_patch = False
        self.delivery = "COMPLETE"
        self.next_id = 0
        # What Apple does to the version when the app info gains a locale:
        # nothing (None), make the version's page for it ("listed"), or make
        # it and list it only once a create for it was refused ("late").
        self.apple_makes_pages = None
        self.unlisted = set()

    @staticmethod
    def shot(shot_id, checksum, state="COMPLETE"):
        return {"id": shot_id, "checksum": checksum, "state": state}

    def new_id(self, prefix):
        self.next_id += 1
        return f"{prefix}{self.next_id}"

    def writes(self):
        return [(method, path) for method, path in self.requests if method != "GET"]

    def __call__(self, request, timeout=None):
        method = request.get_method()
        if request.full_url.startswith(UPLOAD_HOST):
            self.requests.append((method, "upload"))
            shot_id = request.full_url.rsplit("/", 1)[1]
            self.parts.setdefault(shot_id, b"")
            self.parts[shot_id] += request.data
            return io.BytesIO(b"")
        url = urllib.parse.urlsplit(request.full_url)
        path, query = url.path, dict(urllib.parse.parse_qsl(url.query))
        self.requests.append((method, path))
        body = json.loads(request.data) if request.data else None
        code, answer = self.route(method, path, query, body)
        if code >= 400:
            raise urllib.error.HTTPError(request.full_url, code, "error", {},
                                         io.BytesIO(json.dumps(answer).encode()))
        return io.BytesIO(json.dumps(answer).encode() if answer is not None else b"")

    def version(self, version_id):
        data = self.versions[version_id]
        attributes = {"versionString": data["versionString"], "appStoreState": data["state"],
                      "appVersionState": data.get("versionState", data["state"])}
        if data.get("no_store_state"):
            del attributes["appStoreState"]
        return {"id": version_id, "attributes": attributes}

    def localization(self, localization_id):
        attributes = {k: v for k, v in self.localizations[localization_id].items() if k != "version"}
        return {"id": localization_id, "attributes": attributes}

    def screenshot(self, shot):
        return {"id": shot["id"], "attributes": {"sourceFileChecksum": shot["checksum"],
                                                 "assetDeliveryState": {"state": shot["state"]}}}

    def route(self, method, path, query, body):
        parts = path.strip("/").split("/")[1:]
        if parts[:3] == ["apps", asc_submit.APP, "appStoreVersions"]:
            wanted = query.get("filter[versionString]")
            return 200, {"data": [self.version(v) for v, data in self.versions.items()
                                  if wanted in (None, data["versionString"])]}
        if parts[:3] == ["apps", asc_submit.APP, "appInfos"]:
            return 200, {"data": [{"id": i, "attributes": {"state": s}} for i, s in self.app_infos.items()]}
        if parts[0] == "appInfos" and parts[2] == "appInfoLocalizations":
            return 200, {"data": [{"id": l, "attributes": {k: v for k, v in data.items() if k != "info"}}
                                  for l, data in self.info_localizations.items() if data["info"] == parts[1]]}
        if parts[0] == "appStoreVersions" and parts[2:] == ["appStoreVersionLocalizations"]:
            return 200, {"data": [self.localization(l) for l, data in self.localizations.items()
                                  if data["version"] == parts[1] and l not in self.unlisted]}
        if parts[0] == "appStoreVersionLocalizations" and parts[2:] == ["appScreenshotSets"]:
            return 200, {"data": [{"id": s, "attributes": {"screenshotDisplayType": display}}
                                  for s, (l, display) in self.sets.items() if l == parts[1]]}
        if parts[0] in ("appStoreVersionLocalizations", "appInfoLocalizations") and len(parts) == 2:
            store = self.localizations if parts[0] == "appStoreVersionLocalizations" else self.info_localizations
            if method == "PATCH":
                if parts[0] == "appStoreVersionLocalizations":
                    version = self.versions[store[parts[1]]["version"]]
                    editable = version["state"] == "PREPARE_FOR_SUBMISSION" or (
                        set(body["data"]["attributes"]) == {"promotionalText"})
                    if not editable:
                        return 409, {"errors": [{"code": "STATE_ERROR"}]}
                if not self.ignore_patch:
                    store[parts[1]].update(body["data"]["attributes"])
                return 200, {}
            return 200, {"data": {"id": parts[1], "attributes": dict(store[parts[1]])}}
        if path in ("/v1/appStoreVersionLocalizations", "/v1/appInfoLocalizations") and method == "POST":
            versions = path == "/v1/appStoreVersionLocalizations"
            attributes = dict(body["data"]["attributes"])
            relation = body["data"]["relationships"]["appStoreVersion" if versions else "appInfo"]["data"]["id"]
            same = [found for found, data in (self.localizations if versions else self.info_localizations).items()
                    if data.get("version" if versions else "info") == relation
                    and data["locale"] == attributes["locale"]]
            if same:
                self.unlisted.difference_update(same)
                return 409, {"errors": [{"code": "ENTITY_ERROR.ATTRIBUTE.INVALID.DUPLICATE",
                                         "detail": f"Entity with locale: {attributes['locale']} already exists. "
                                                   "Try updating."}]}
            new_id = self.new_id("l" if versions else "il")
            if versions:
                self.localizations[new_id] = {"version": relation, **attributes}
            else:
                self.info_localizations[new_id] = {"info": relation, **attributes}
                if self.apple_makes_pages:
                    made = f"l-apple-{attributes['locale']}"
                    self.localizations[made] = {"version": "v-new", "locale": attributes["locale"]}
                    if self.apple_makes_pages == "late":
                        self.unlisted.add(made)
            return 201, {"data": {"id": new_id}}
        if path == "/v1/appScreenshotSets" and method == "POST":
            set_id = self.new_id("s")
            relation = body["data"]["relationships"]["appStoreVersionLocalization"]["data"]["id"]
            self.sets[set_id] = (relation, body["data"]["attributes"]["screenshotDisplayType"])
            self.shots[set_id] = []
            return 201, {"data": {"id": set_id}}
        if parts[0] == "appScreenshotSets" and parts[2:] == ["appScreenshots"]:
            return 200, {"data": [self.screenshot(s) for s in self.shots[parts[1]]]}
        if parts[0] == "appScreenshotSets" and parts[2:] == ["relationships", "appScreenshots"]:
            if sorted(item["id"] for item in body["data"]) != sorted(s["id"] for s in self.shots[parts[1]]):
                return 409, {"errors": [{"code": "ENTITY_ERROR.RELATIONSHIP.INVALID"}]}
            if not self.ignore_reorder:
                by_id = {s["id"]: s for s in self.shots[parts[1]]}
                self.shots[parts[1]] = [by_id[item["id"]] for item in body["data"]]
            return 204, None
        if path == "/v1/appScreenshots" and method == "POST":
            shot_id = self.new_id("shot")
            set_id = body["data"]["relationships"]["appScreenshotSet"]["data"]["id"]
            size = body["data"]["attributes"]["fileSize"]
            half = size // 2
            if len(self.shots[set_id]) >= asc_listing.SHOTS_PER_SET:
                return 409, {"errors": [{"code": "ENTITY_ERROR.ATTRIBUTE.INVALID.TOO_MANY"}]}
            self.shots[set_id].insert(0 if self.uploads_go_first else len(self.shots[set_id]),
                                      self.shot(shot_id, None, "AWAITING_UPLOAD"))
            operations = [{"method": "PUT", "url": f"{UPLOAD_HOST}/{shot_id}", "offset": 0, "length": half,
                           "requestHeaders": [{"name": "Content-Type", "value": "image/png"}]},
                          {"method": "PUT", "url": f"{UPLOAD_HOST}/{shot_id}", "offset": half,
                           "length": size - half, "requestHeaders": []}]
            return 201, {"data": {"id": shot_id, "attributes": {"uploadOperations": operations}}}
        if parts[0] == "appScreenshots" and len(parts) == 2:
            shot = next(s for shots in self.shots.values() for s in shots if s["id"] == parts[1])
            if method == "DELETE":
                for shots in self.shots.values():
                    if shot in shots:
                        shots.remove(shot)
                return 204, None
            if method == "PATCH":
                checksum = body["data"]["attributes"]["sourceFileChecksum"]
                assert hashlib.md5(self.parts[shot["id"]]).hexdigest() == checksum
                shot.update(checksum=checksum, state=self.delivery)
                return 200, {}
            return 200, {"data": self.screenshot(shot)}
        raise AssertionError(f"unexpected {method} {path}")


class AscListingTest(unittest.TestCase):
    def setUp(self):
        self.api = FakeAsc()
        self.patch(asc_submit.urllib.request, "urlopen", self.api)
        self.patch(asc_submit, "token", lambda: "token")
        self.patch(asc_listing, "DELIVERY_POLL_SECONDS", 0)
        self.patch(asc_listing.time, "sleep", lambda seconds: None)
        self.root = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.root)
        self.patch(asc_listing, "ASSETS", self.root)
        self.phone = self.art("iphone-6.9", 8, (1320, 2868))
        self.addCleanup(os.environ.pop, "VER", None)
        os.environ["VER"] = "1.35.24"
        self.info = asc_listing.load(asc_listing.APP_INFO_JSON)
        self.copy = asc_listing.version_copy()

    def patch(self, owner, name, value):
        original = getattr(owner, name)
        setattr(owner, name, value)
        self.addCleanup(setattr, owner, name, original)

    def art(self, folder, count, size, colour_type=2):
        path = os.path.join(self.root, folder)
        os.makedirs(path, exist_ok=True)
        files = []
        for index in range(count, 0, -1):
            name = os.path.join(path, f"{index:02d}.png")
            with open(name, "wb") as handle:
                handle.write(png(*size, colour_type, tag=f"{folder} {index}".encode() * 50))
            files.append(name)
        return sorted(files)

    def run_mode(self, mode, dry_run=False):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            try:
                asc_listing.MODES[mode](dry_run)
            except SystemExit as stop:
                return out.getvalue(), str(stop.code)
        return out.getvalue(), None

    def checksums(self, set_id):
        return [shot["checksum"] for shot in self.api.shots[set_id]]

    # promo

    def test_promo_dry_run_writes_nothing(self):
        out, failed = self.run_mode("promo", dry_run=True)
        self.assertIsNone(failed)
        self.assertEqual(self.api.writes(), [])
        self.assertIn("live version 1.35.23", out)
        self.assertIn("promotionalText    121  changes", out)

    def test_promo_sets_the_live_version_only_and_reads_it_back(self):
        out, failed = self.run_mode("promo")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.localizations["l-live"]["promotionalText"], self.copy["promotionalText"])
        self.assertEqual(self.api.localizations["l-new"]["promotionalText"], "Old promo")
        self.assertEqual(self.api.localizations["l-live"]["description"], "Live text")
        self.assertEqual(self.api.writes(), [("PATCH", "/v1/appStoreVersionLocalizations/l-live")])
        self.assertIn("read back", out)

    def test_promo_picks_the_newest_release_when_apple_keeps_every_release_on_sale(self):
        for index, version in enumerate(("1.9.0", "1.35.22", "1.35.3")):
            self.api.versions[f"v-old{index}"] = {"versionString": version, "state": "READY_FOR_SALE",
                                                 "versionState": "READY_FOR_DISTRIBUTION"}
        self.api.localizations["l-old0"] = {"version": "v-old0", "locale": "en-US",
                                            "promotionalText": "Old promo"}
        self.api.versions["v-review"] = {"versionString": "1.35.30", "state": "WAITING_FOR_REVIEW"}
        out, failed = self.run_mode("promo")
        self.assertIsNone(failed, failed)
        self.assertIn("live version 1.35.23", out)
        self.assertIn("the newest of 4 released", out)
        self.assertEqual(self.api.writes(), [("PATCH", "/v1/appStoreVersionLocalizations/l-live")])

    def test_promo_reads_appversionstate_when_there_is_no_store_state(self):
        self.api.versions = {
            "v-live": {"versionString": "1.35.23", "state": "READY_FOR_DISTRIBUTION", "no_store_state": True},
            "v-old": {"versionString": "1.35.22", "state": "READY_FOR_DISTRIBUTION", "no_store_state": True},
        }
        out, failed = self.run_mode("promo")
        self.assertIsNone(failed, failed)
        self.assertIn("live version 1.35.23", out)

    def test_promo_refuses_two_releases_with_the_same_newest_version(self):
        self.api.versions["v-twin"] = {"versionString": "1.35.23", "state": "READY_FOR_SALE"}
        _, failed = self.run_mode("promo")
        self.assertIn("share the newest version string; nothing was changed", failed)
        self.assertEqual(self.api.writes(), [])

    def test_promo_that_already_matches_writes_nothing(self):
        self.api.localizations["l-live"]["promotionalText"] = self.copy["promotionalText"]
        out, failed = self.run_mode("promo")
        self.assertIsNone(failed)
        self.assertEqual(self.api.writes(), [])

    def test_promo_refuses_without_a_released_version(self):
        self.api.versions = {"v0": {"versionString": "1.0", "state": "PREPARE_FOR_SUBMISSION"},
                             "v1": {"versionString": "1.1", "state": "WAITING_FOR_REVIEW"}}
        _, failed = self.run_mode("promo")
        self.assertIn("found no released App Store version; nothing was changed", failed)
        self.assertEqual(self.api.writes(), [])

    def test_promo_fails_when_the_read_back_differs(self):
        self.api.ignore_patch = True
        _, failed = self.run_mode("promo")
        self.assertIn("read back appStoreVersionLocalizations: promotionalText", failed)

    # version

    def test_version_dry_run_writes_nothing(self):
        before = copy.deepcopy(self.api.__dict__)
        out, failed = self.run_mode("version", dry_run=True)
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.writes(), [])
        self.assertEqual(self.api.localizations, before["localizations"])
        self.assertIn("APP_IPHONE_67            5 there -> 8 from iphone-6.9", out)
        self.assertIn("no ipad-13 folder in the repository yet; the 5 there stay", out)
        self.assertIn("app info name", out)

    def test_version_writes_the_listing_and_replaces_the_shots_in_order(self):
        out, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        info = self.api.info_localizations
        self.assertEqual((info["il-new"]["name"], info["il-new"]["subtitle"]),
                         (self.info["name"], self.info["subtitle"]))
        self.assertEqual(info["il-live"]["subtitle"], "Old")
        new = self.api.localizations["l-new"]
        self.assertEqual((new["description"], new["keywords"]), (self.copy["description"], self.copy["keywords"]))
        self.assertEqual(new["whatsNew"], "Release notes")
        self.assertEqual(new["promotionalText"], "Old promo")
        self.assertEqual(self.api.localizations["l-live"]["description"], "Live text")
        self.assertEqual(self.checksums("s-phone"), [asc_listing.md5_of(p) for p in self.phone])
        self.assertEqual(self.checksums("s-pad"), [f"pad{i}" for i in range(5)])
        self.assertEqual(self.checksums("s-live"), ["old"] * 5)
        self.assertIn("read back APP_IPHONE_67            8 screenshot(s), in order", out)
        self.assertNotIn(UPLOAD_HOST, out)

    def test_version_clears_a_full_set_before_it_uploads(self):
        self.api.shots["s-phone"] = [self.api.shot(f"old{i}", f"old{i}") for i in range(10)]
        _, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.checksums("s-phone"), [asc_listing.md5_of(p) for p in self.phone])

    def test_version_puts_the_shots_in_filename_order_whatever_order_apple_keeps(self):
        self.api.uploads_go_first = True
        _, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.checksums("s-phone"), [asc_listing.md5_of(p) for p in self.phone])

    def test_version_uploads_the_ipad_set_once_its_folder_exists(self):
        pad = self.art("ipad-13", 3, (2064, 2752))
        del self.api.sets["s-pad"]
        _, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        [(set_id, _)] = [(s, d) for s, d in self.api.sets.items() if d == ("l-new", "APP_IPAD_PRO_3GEN_129")]
        self.assertEqual(self.checksums(set_id), [asc_listing.md5_of(p) for p in pad])

    def test_version_uploads_an_ipad_set_made_on_its_side(self):
        pad = self.art("ipad-13", 5, (2752, 2064))
        del self.api.sets["s-pad"]
        _, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        [(set_id, _)] = [(s, d) for s, d in self.api.sets.items() if d == ("l-new", "APP_IPAD_PRO_3GEN_129")]
        self.assertEqual(self.checksums(set_id), [asc_listing.md5_of(p) for p in pad])

    def test_version_leaves_a_set_that_already_matches(self):
        self.api.shots["s-phone"] = [self.api.shot(f"k{i}", asc_listing.md5_of(p)) for i, p in enumerate(self.phone)]
        _, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        self.assertFalse([w for w in self.api.writes() if "Screenshot" in w[1] or w[1] == "upload"])

    def test_version_refuses_anything_but_prepare_for_submission(self):
        for state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "READY_FOR_SALE"):
            with self.subTest(state=state):
                self.api.versions["v-new"]["state"] = state
                _, failed = self.run_mode("version")
                self.assertIn(f"is ['{state}']; only a version in Prepare for Submission", failed)
                self.assertEqual(self.api.writes(), [])

    def test_version_refuses_a_version_that_does_not_exist(self):
        os.environ["VER"] = "1.33.0"
        _, failed = self.run_mode("version")
        self.assertIn("no App Store version 1.33.0 yet", failed)
        self.assertEqual(self.api.writes(), [])

    def test_version_refuses_a_version_with_no_metadata(self):
        os.environ["VER"] = "1.35.23"
        _, failed = self.run_mode("version")
        self.assertIn("no metadata/version/1.35.23/en-US.json", failed)
        self.assertEqual(self.api.requests, [])

    def test_version_refuses_when_the_app_info_cannot_change(self):
        self.api.app_infos["i-new"] = "WAITING_FOR_REVIEW"
        _, failed = self.run_mode("version")
        self.assertIn("found 0 app infos in Prepare for Submission", failed)
        self.assertEqual(self.api.writes(), [])

    def test_version_stops_when_apple_cannot_process_a_shot(self):
        self.api.delivery = "FAILED"
        _, failed = self.run_mode("version")
        self.assertIn("Apple could not process a screenshot", failed)

    def test_version_fails_when_the_order_does_not_read_back(self):
        self.api.ignore_reorder = True
        self.api.next_id = 100
        original = self.api.route

        def reversed_uploads(method, path, query, body):
            code, answer = original(method, path, query, body)
            if method == "GET" and path == "/v1/appScreenshotSets/s-phone/appScreenshots":
                answer = {"data": list(reversed(answer["data"]))}
            return code, answer

        self.api.route = reversed_uploads
        _, failed = self.run_mode("version")
        self.assertIn("read back APP_IPHONE_67", failed)

    def test_a_failed_upload_never_prints_its_url(self):
        def refuse(request, timeout=None):
            if request.full_url.startswith(UPLOAD_HOST):
                raise urllib.error.HTTPError(request.full_url, 403, "forbidden", {}, io.BytesIO(b""))
            return self.api(request, timeout)

        self.patch(asc_submit.urllib.request, "urlopen", refuse)
        out, failed = self.run_mode("version")
        self.assertIn("uploading a screenshot part failed with 403", failed)
        self.assertNotIn(UPLOAD_HOST, failed + out)

    # other locales

    def locale_files(self, overrides=None, version="1.35.24"):
        """A copy of the repository's metadata with en-GB beside en-US, as ROOT."""
        root = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, root)
        files = {
            ("app-info", "en-US"): self.info,
            ("app-info", "en-GB"): {"name": "Kapy Notes: GB", "subtitle": "Diary, to-do list & AI notes",
                                    "privacyPolicyUrl": "https://kapynotes.com/privacy"},
            (f"version/{version}", "en-US"): self.copy,
            (f"version/{version}", "en-GB"): {"description": "GB text", "keywords": "organiser,diary",
                                              "promotionalText": "GB promo", "marketingUrl": "https://kapynotes.com/app",
                                              "supportUrl": "https://kapynotes.com/support", "whatsNew": ""},
        }
        files.update(overrides or {})
        for (folder, locale), content in files.items():
            if content is None:
                continue
            os.makedirs(os.path.join(root, "metadata", folder), exist_ok=True)
            with open(os.path.join(root, "metadata", folder, f"{locale}.json"), "w") as handle:
                json.dump(content, handle)
        self.patch(asc_listing, "ROOT", root)
        self.patch(asc_listing, "APP_INFO_JSON", os.path.join(root, "metadata", "app-info", "en-US.json"))
        return root

    def held(self, store, parent_key, parent, locale):
        [(found_id, data)] = [(i, d) for i, d in store.items() if d[parent_key] == parent and d["locale"] == locale]
        return found_id, data

    def test_version_adds_a_locale_the_version_and_app_info_lack(self):
        self.locale_files()
        self.api.localizations["l-fr"] = {"version": "v-new", "locale": "fr-CA", "description": "Texte",
                                          "keywords": "notes", "promotionalText": "Promo"}
        before_fr = dict(self.api.localizations["l-fr"])
        out, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        _, gb = self.held(self.api.localizations, "version", "v-new", "en-GB")
        self.assertEqual({k: gb[k] for k in ("description", "keywords", "promotionalText", "marketingUrl",
                                             "supportUrl")},
                         {"description": "GB text", "keywords": "organiser,diary", "promotionalText": "GB promo",
                          "marketingUrl": "https://kapynotes.com/app", "supportUrl": "https://kapynotes.com/support"})
        self.assertNotIn("whatsNew", gb)
        _, info = self.held(self.api.info_localizations, "info", "i-new", "en-GB")
        self.assertEqual((info["name"], info["subtitle"], info["privacyPolicyUrl"]),
                         ("Kapy Notes: GB", "Diary, to-do list & AI notes", "https://kapynotes.com/privacy"))
        self.assertEqual(self.api.localizations["l-fr"], before_fr)
        self.assertFalse(self.held(self.api.info_localizations, "info", "i-live", "en-US")[1].get("privacyPolicyUrl"))
        self.assertEqual(self.api.localizations["l-new"]["description"], self.copy["description"])
        self.assertEqual([display for set_id, (loc, display) in self.api.sets.items()
                          if loc not in ("l-live", "l-new")], [])
        self.assertIn("version  en-GB is added", out)
        self.assertIn("(en-US, en-GB)", out)

    def test_version_updates_every_field_of_a_locale_already_there(self):
        self.locale_files()
        self.api.localizations["l-gb"] = {"version": "v-new", "locale": "en-GB", "description": "Old GB",
                                          "keywords": "old", "promotionalText": "Old GB promo"}
        self.api.info_localizations["il-gb"] = {"info": "i-new", "locale": "en-GB", "name": "Kapy Notes",
                                                "subtitle": "Old"}
        out, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        gb = self.api.localizations["l-gb"]
        self.assertEqual((gb["description"], gb["keywords"], gb["promotionalText"], gb["marketingUrl"],
                          gb["supportUrl"]),
                         ("GB text", "organiser,diary", "GB promo", "https://kapynotes.com/app",
                          "https://kapynotes.com/support"))
        self.assertEqual(self.api.localizations["l-new"]["promotionalText"], "Old promo")
        self.assertEqual(self.api.info_localizations["il-gb"]["subtitle"], "Diary, to-do list & AI notes")
        self.assertIn("version  en-GB description", out)
        self.assertNotIn("POST", [method for method, path in self.api.writes() if "Localizations" in path])

    def test_version_dry_run_names_the_locales_it_would_add_and_writes_nothing(self):
        self.locale_files()
        out, failed = self.run_mode("version", dry_run=True)
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.writes(), [])
        self.assertIn("app info en-GB is added", out)
        self.assertIn("version  en-GB is added", out)

    def test_version_refuses_a_locale_with_no_app_info_before_any_request(self):
        self.locale_files({("app-info", "en-GB"): None})
        _, failed = self.run_mode("version")
        self.assertIn("no metadata/app-info/en-GB.json", failed)
        self.assertEqual(self.api.requests, [])

    def test_version_refuses_a_locale_over_apples_limits_before_any_request(self):
        self.locale_files({("version/1.35.24", "en-GB"): {"description": "GB", "keywords": "k" * 101,
                                                            "promotionalText": "GB promo"}})
        _, failed = self.run_mode("version")
        self.assertIn("keywords is 101 bytes in metadata/version/1.35.24/en-GB.json", failed)
        self.assertEqual(self.api.requests, [])

    def test_promo_sets_each_locale_on_the_live_version(self):
        self.locale_files()
        self.api.localizations["l-live-gb"] = {"version": "v-live", "locale": "en-GB", "promotionalText": "Old"}
        out, failed = self.run_mode("promo")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.localizations["l-live-gb"]["promotionalText"], "GB promo")
        self.assertEqual(self.api.localizations["l-live"]["promotionalText"], self.copy["promotionalText"])
        self.assertIn("promo en-GB promotionalText", out)

    def test_promo_refuses_when_the_live_version_lacks_a_locale(self):
        self.locale_files()
        _, failed = self.run_mode("promo")
        self.assertIn("the live version has no en-GB localization", failed)
        self.assertEqual(self.api.writes(), [])

    def test_check_reads_every_locale(self):
        self.locale_files({("version/1.35.24", "en-GB"): {"description": "GB", "keywords": "gb",
                                                            "promotionalText": ""}})
        _, failed = self.run_mode("check")
        self.assertIn("promotionalText is empty in metadata/version/1.35.24/en-GB.json", failed)

    def held_gb(self, matching=False):
        """en-GB on the version and its app info already, matching the file or not."""
        self.api.localizations["l-gb"] = (
            {"version": "v-new", "locale": "en-GB", "description": "GB text", "keywords": "organiser,diary",
             "promotionalText": "GB promo", "marketingUrl": "https://kapynotes.com/app",
             "supportUrl": "https://kapynotes.com/support"} if matching else
            {"version": "v-new", "locale": "en-GB", "description": "Old GB", "keywords": "old",
             "promotionalText": "Old GB promo"})
        self.api.info_localizations["il-gb"] = {
            "info": "i-new", "locale": "en-GB", "name": "Kapy Notes: GB" if matching else "Kapy Notes",
            "subtitle": "Diary, to-do list & AI notes" if matching else "Old"}

    def test_version_reads_back_every_locale_it_writes(self):
        self.locale_files()
        self.held_gb()
        self.api.localizations["l-new"].update(description=self.copy["description"],
                                               keywords=self.copy["keywords"])
        self.api.info_localizations["il-new"].update(name=self.info["name"], subtitle=self.info["subtitle"])
        self.api.ignore_patch = True
        _, failed = self.run_mode("version")
        self.assertIsNotNone(failed)
        self.assertIn("read back app", failed)
        self.assertIn("PATCH", [method for method, path in self.api.writes() if path.endswith("-gb")])

    def test_version_writes_only_the_locales_that_differ(self):
        self.locale_files()
        self.held_gb(matching=True)
        _, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        self.assertEqual([path for _, path in self.api.writes() if path.endswith("-gb")], [])
        self.assertIn(("PATCH", "/v1/appStoreVersionLocalizations/l-new"), self.api.writes())

    GB_PAGE = {"description": "GB text", "keywords": "organiser,diary", "promotionalText": "GB promo",
               "marketingUrl": "https://kapynotes.com/app", "supportUrl": "https://kapynotes.com/support"}

    def page(self, locale):
        _, held = self.held(self.api.localizations, "version", "v-new", locale)
        return {field: held.get(field) for field in asc_listing.VERSION_CREATE_FIELDS}

    def test_version_fills_the_page_apple_makes_when_the_app_info_gains_a_locale(self):
        self.locale_files()
        self.api.apple_makes_pages = "listed"
        out, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.page("en-GB"), self.GB_PAGE)
        self.assertIn(("PATCH", "/v1/appStoreVersionLocalizations/l-apple-en-GB"), self.api.writes())
        self.assertNotIn(("POST", "/v1/appStoreVersionLocalizations"), self.api.writes())
        self.assertIn("read back as sent", out)

    def test_version_fills_a_page_apple_lists_only_after_a_409(self):
        self.locale_files()
        self.api.apple_makes_pages = "late"
        out, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.page("en-GB"), self.GB_PAGE)
        writes = self.api.writes()
        self.assertEqual(writes.count(("POST", "/v1/appStoreVersionLocalizations")), 1)
        self.assertLess(writes.index(("POST", "/v1/appStoreVersionLocalizations")),
                        writes.index(("PATCH", "/v1/appStoreVersionLocalizations/l-apple-en-GB")))
        self.assertIn("version  en-GB was there already; it is updated", out)

    def test_a_409_other_than_a_duplicate_still_stops(self):
        self.locale_files()
        refused = self.api.route

        def route(method, path, query, body):
            if method == "POST" and path == "/v1/appStoreVersionLocalizations":
                return 409, {"errors": [{"code": "STATE_ERROR"}]}
            return refused(method, path, query, body)

        self.api.route = route
        _, failed = self.run_mode("version")
        self.assertIn("POST /v1/appStoreVersionLocalizations -> 409", failed)

    def test_a_rerun_finishes_from_where_a_stopped_run_left_off(self):
        es = {"description": "Texto", "keywords": "notas,agenda", "promotionalText": "Promo MX",
              "marketingUrl": "https://kapynotes.com/app", "supportUrl": "https://kapynotes.com/support"}
        self.locale_files({("app-info", "es-MX"): {"name": "Kapy Notes: MX", "subtitle": "Notas y agenda",
                                                   "privacyPolicyUrl": "https://kapynotes.com/privacy"},
                           ("version/1.35.24", "es-MX"): {**es, "whatsNew": ""}})
        self.api.localizations["l-new"].update(description=self.copy["description"],
                                               keywords=self.copy["keywords"])
        self.api.info_localizations["il-new"].update(name=self.info["name"], subtitle=self.info["subtitle"])
        # What the stop on 25 Dec left: the app info has en-GB, and Apple made
        # the version's en-GB page with nothing in it; es-MX isn't started.
        self.api.info_localizations["il-gb"] = {"info": "i-new", "locale": "en-GB", "name": "Kapy Notes: GB",
                                                "subtitle": "Diary, to-do list & AI notes",
                                                "privacyPolicyUrl": "https://kapynotes.com/privacy"}
        self.api.localizations["l-apple-en-GB"] = {"version": "v-new", "locale": "en-GB"}
        self.api.apple_makes_pages = "late"

        out, failed = self.run_mode("version", dry_run=True)
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.writes(), [])
        for field in asc_listing.VERSION_CREATE_FIELDS:
            self.assertRegex(out, rf"version  en-GB {field} +\d+  changes")
        self.assertIn("app info es-MX is added", out)
        self.assertIn("version  es-MX is added, or updated if Apple makes it with the app info's", out)

        out, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.page("en-GB"), self.GB_PAGE)
        self.assertEqual(self.page("es-MX"), es)
        self.assertNotIn(("PATCH", "/v1/appStoreVersionLocalizations/l-new"), self.api.writes())
        self.assertEqual(self.api.writes().count(("POST", "/v1/appInfoLocalizations")), 1)

    def test_promo_writes_only_the_locales_that_differ(self):
        self.locale_files()
        self.api.localizations["l-live-gb"] = {"version": "v-live", "locale": "en-GB",
                                               "promotionalText": "GB promo"}
        _, failed = self.run_mode("promo")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.writes(), [("PATCH", "/v1/appStoreVersionLocalizations/l-live")])
        self.api.requests.clear()
        out, failed = self.run_mode("promo")
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.writes(), [])
        self.assertIn("the promotional text already matches; nothing to change", out)
        self.assertNotIn("set and read back", out)

    def test_version_adds_a_locale_without_the_links_its_file_leaves_empty(self):
        gb = {"description": "GB text", "keywords": "organiser,diary", "promotionalText": "GB promo",
              "marketingUrl": "", "supportUrl": "", "whatsNew": ""}
        self.locale_files({("version/1.35.24", "en-GB"): gb})
        _, failed = self.run_mode("version")
        self.assertIsNone(failed, failed)
        _, held = self.held(self.api.localizations, "version", "v-new", "en-GB")
        self.assertNotIn("marketingUrl", held)
        self.assertNotIn("supportUrl", held)
        self.assertEqual(held["promotionalText"], "GB promo")

    def test_version_refuses_a_locale_whose_promo_is_too_long_before_any_request(self):
        gb = {"description": "GB text", "keywords": "organiser,diary",
              "promotionalText": "p" * (asc_listing.PROMO_LIMIT + 1)}
        self.locale_files({("version/1.35.24", "en-GB"): gb})
        _, failed = self.run_mode("version")
        self.assertIn("over Apple's limit", failed)
        self.assertEqual(self.api.requests, [])

    def test_a_file_that_is_not_json_beside_the_locales_is_no_locale(self):
        root = self.locale_files()
        with open(os.path.join(root, "metadata", "version", "1.35.24", ".DS_Store"), "w") as handle:
            handle.write("")
        _, failed = self.run_mode("check")
        self.assertIsNone(failed, failed)

    # pictures only

    def pictures(self, dry_run=False):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            try:
                asc_listing.version(dry_run, pictures_only=True)
            except SystemExit as stop:
                return out.getvalue(), str(stop.code)
        return out.getvalue(), None

    def test_pictures_only_replaces_the_shots_and_writes_nothing_else(self):
        os.environ["VER"] = "1.42.0"
        self.api.versions["v-new"]["versionString"] = "1.42.0"
        pad = self.art("ipad-13", 5, (2752, 2064))
        text = copy.deepcopy((self.api.localizations, self.api.info_localizations))
        out, failed = self.pictures()
        self.assertIsNone(failed, failed)
        self.assertEqual((self.api.localizations, self.api.info_localizations), text)
        self.assertEqual(self.checksums("s-phone"), [asc_listing.md5_of(p) for p in self.phone])
        self.assertEqual(self.checksums("s-pad"), [asc_listing.md5_of(p) for p in pad])
        self.assertEqual(self.checksums("s-live"), ["old"] * 5)
        self.assertFalse([path for _, path in self.api.writes() if "Localizations" in path
                          or path.startswith("/v1/appInfo")])
        self.assertIn("read back APP_IPAD_PRO_3GEN_129    5 screenshot(s), in order", out)

    def test_pictures_only_dry_run_names_what_it_leaves_and_writes_nothing(self):
        self.api.localizations["l-de"] = {"version": "v-new", "locale": "de-DE"}
        self.api.sets["s-de"] = ("l-de", "APP_IPHONE_67")
        self.api.shots["s-de"] = [self.api.shot("de0", "de0")]
        out, failed = self.pictures(dry_run=True)
        self.assertIsNone(failed, failed)
        self.assertEqual(self.api.writes(), [])
        self.assertIn("APP_IPHONE_67            5 there -> 8 from iphone-6.9", out)
        self.assertIn("de-DE APP_IPHONE_67: 1 screenshot(s) there, left as they are", out)
        self.assertIn("en-US APP_IPAD_PRO_3GEN_129: 5 screenshot(s) there, left as they are", out)

    def test_pictures_only_refuses_anything_but_prepare_for_submission(self):
        self.api.versions["v-new"]["state"] = "WAITING_FOR_REVIEW"
        _, failed = self.pictures()
        self.assertIn("only a version in Prepare for Submission", failed)
        self.assertEqual(self.api.writes(), [])

    def test_pictures_only_check_needs_no_version_or_metadata(self):
        del os.environ["VER"]
        with contextlib.redirect_stdout(io.StringIO()) as out:
            asc_listing.check(False, pictures_only=True)
        self.assertIn("8 screenshot(s) from iphone-6.9", out.getvalue())

    # the repository's art

    def test_art_of_the_wrong_size_or_with_alpha_is_refused(self):
        for size, colour_type, message in (((1290, 2796), 2, "is 1290x2796, not 1320x2868 or 2868x1320"),
                                           ((1320, 2868), 6, "has an alpha channel")):
            with self.subTest(message=message):
                shutil.rmtree(os.path.join(self.root, "iphone-6.9"))
                self.art("iphone-6.9", 2, size, colour_type)
                _, failed = self.run_mode("version")
                self.assertIn(message, failed)
                self.assertEqual(self.api.requests, [])

    def test_more_than_ten_shots_are_refused(self):
        self.art("iphone-6.9", 11, (1320, 2868))
        _, failed = self.run_mode("check")
        self.assertIn("has 11 screenshots; Apple takes 1 to 10", failed)

    def test_check_passes_on_the_repository(self):
        self.patch(asc_listing, "ASSETS", os.path.join(asc_listing.ROOT, "packaging", "store-assets", "app-store"))
        out, failed = self.run_mode("check")
        self.assertIsNone(failed, failed)
        self.assertIn("10 screenshot(s) from iphone-6.9", out)
        self.assertIn("5 screenshot(s) from ipad-13", out)

    def test_copy_over_apples_limits_is_refused(self):
        self.assertIn("keywords is 101 bytes", str(self.refused({"keywords": "k" * 101})))
        self.assertIn("description is empty", str(self.refused({"description": " "})))

    def refused(self, override):
        with self.assertRaises(SystemExit) as raised:
            asc_listing.checked({**self.copy, **override}, asc_listing.VERSION_LIMITS, "test")
        return raised.exception.code

    # the token

    def test_the_openssl_token_is_a_valid_es256_jwt(self):
        key = os.path.join(self.root, "AuthKey.p8")
        subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                        "-out", key], check=True, capture_output=True)
        public = os.path.join(self.root, "public.pem")
        subprocess.run(["openssl", "pkey", "-in", key, "-pubout", "-out", public], check=True, capture_output=True)
        for name, value in (("ASC_KEY_ID", "ABC123"), ("ASC_ISSUER_ID", "issuer"), ("ASC_KEY_PATH", key)):
            self.addCleanup(os.environ.pop, name, None)
            os.environ[name] = value
        self.patch(asc_listing, "_token", None)
        token = asc_listing.token()
        header, claims, signature = token.split(".")
        decode = lambda part: base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))
        self.assertEqual(json.loads(decode(header)), {"alg": "ES256", "kid": "ABC123", "typ": "JWT"})
        self.assertEqual(json.loads(decode(claims))["aud"], "appstoreconnect-v1")
        raw = decode(signature)
        self.assertEqual(len(raw), 64)

        def integer(value):
            value = value.lstrip(b"\0")
            if not value or value[0] & 0x80:
                value = b"\0" + value
            return b"\x02" + bytes([len(value)]) + value

        body = integer(raw[:32]) + integer(raw[32:])
        der = os.path.join(self.root, "signature.der")
        with open(der, "wb") as handle:
            handle.write(b"\x30" + bytes([len(body)]) + body)
        verified = subprocess.run(["openssl", "dgst", "-sha256", "-verify", public, "-signature", der],
                                  input=f"{header}.{claims}".encode(), capture_output=True)
        self.assertEqual(verified.returncode, 0, verified.stdout + verified.stderr)

    def test_asc_submit_calls_are_signed_with_this_token(self):
        self.assertIs(SIGNER, asc_listing.token)


if __name__ == "__main__":
    unittest.main()
