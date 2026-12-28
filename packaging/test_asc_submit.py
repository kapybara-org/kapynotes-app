import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
import unittest.mock
import urllib.error

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_submit


class FakeApi:
    """Answers urlopen by the first route whose fragment is in the URL."""

    def __init__(self, routes):
        self.routes = routes

    def __call__(self, request, timeout=None):
        for fragment, answer in self.routes:
            if fragment in request.full_url:
                if isinstance(answer, BaseException):
                    raise answer
                code, body = answer
                if code >= 400:
                    raise urllib.error.HTTPError(
                        request.full_url, code, "error", {}, io.BytesIO(json.dumps(body).encode()))
                return io.BytesIO(json.dumps(body).encode())
        raise AssertionError(f"unexpected request {request.full_url}")


class AscSubmitTest(unittest.TestCase):
    def setUp(self):
        self.patch(asc_submit, "token", lambda: "token")
        notes = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False, encoding="utf-8")
        notes.write("Faster search.\n")
        notes.close()
        self.addCleanup(os.unlink, notes.name)
        for name, value in (("VER", "1.35.1"), ("BUILD", "43"), ("NOTES_FILE", notes.name)):
            self.addCleanup(os.environ.pop, name, None)
            os.environ[name] = value

    def patch(self, owner, name, value):
        original = getattr(owner, name)
        setattr(owner, name, value)
        self.addCleanup(setattr, owner, name, original)

    def serve(self, *routes):
        self.patch(asc_submit.urllib.request, "urlopen", FakeApi(list(routes)))

    def test_404_means_absent(self):
        self.serve(("/phased", (404, {"errors": []})))
        self.assertIsNone(asc_submit.optional("/v1/x/phased"))

    def test_200_returns_the_data(self):
        self.serve(("/phased", (200, {"data": {"id": "p1"}})))
        self.assertEqual(asc_submit.optional("/v1/x/phased"), {"id": "p1"})

    def test_other_http_errors_stop_the_run(self):
        for code in (401, 403, 429, 500, 503):
            with self.subTest(code=code):
                self.serve(("/phased", (code, {"errors": []})))
                with self.assertRaises(SystemExit) as raised:
                    asc_submit.optional("/v1/x/phased")
                self.assertIn(str(code), str(raised.exception.code))

    def test_network_errors_stop_the_run(self):
        self.serve(("/phased", urllib.error.URLError("connection reset")))
        with self.assertRaises(urllib.error.URLError):
            asc_submit.optional("/v1/x/phased")

    def test_status_fails_when_the_phased_check_cannot_be_made(self):
        version = {"id": "v1", "attributes": {"appStoreState": "WAITING_FOR_REVIEW",
                                              "releaseType": "AFTER_APPROVAL"}}
        self.serve(
            ("/appStoreVersions?", (200, {"data": [version]})),
            ("/v1/appStoreVersions/v1/build", (200, {"data": {"attributes": {"version": "43"}}})),
            ("/appStoreVersionLocalizations", (200, {"data": [{"attributes": {"whatsNew": "Faster search."}}]})),
            ("/appStoreVersionPhasedRelease", (500, {"errors": []})),
        )
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed), self.assertRaises(SystemExit):
            asc_submit.status()
        self.assertNotIn("phased", printed.getvalue())

    def test_status_passes_when_there_is_no_phased_release(self):
        version = {"id": "v1", "attributes": {"appStoreState": "WAITING_FOR_REVIEW",
                                              "releaseType": "AFTER_APPROVAL"}}
        self.serve(
            ("/appStoreVersions?", (200, {"data": [version]})),
            ("/v1/appStoreVersions/v1/build", (200, {"data": {"attributes": {"version": "43"}}})),
            ("/appStoreVersionLocalizations", (200, {"data": [{"attributes": {"whatsNew": "Faster search."}}]})),
            ("/appStoreVersionPhasedRelease", (404, {"errors": []})),
        )
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            asc_submit.status()
        self.assertEqual(json.loads(printed.getvalue())["phased"], "none (100% on approval)")


APP = asc_submit.APP
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED"}
OPEN = {"READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES", "CANCELING", "COMPLETING"}


class FakeAsc:
    """A small in-memory App Store Connect that records every request.

    It starts where the store is today: 1.34.0 on sale, 1.35.0 (build 42)
    waiting for review in submission s1, and build 43 processed. Writes change
    its state, and a cancelled submission completes after cancel_polls reads
    (never, when None), leaving its version DEVELOPER_REJECTED.
    """

    def __init__(self):
        self.builds = {"b41": "41", "b42": "42", "b43": "43"}
        self.processing = "VALID"
        self.versions = {
            "v134": {"versionString": "1.34.0", "state": ("READY_FOR_SALE", "READY_FOR_DISTRIBUTION"),
                     "releaseType": "AFTER_APPROVAL", "build": "b41"},
            "v135": {"versionString": "1.35.0", "state": ("WAITING_FOR_REVIEW", "WAITING_FOR_REVIEW"),
                     "releaseType": "AFTER_APPROVAL", "build": "b42"},
        }
        self.localizations = {
            "v134": {"l134": ["en-US", "1.34.0 notes"]},
            "v135": {"loc1": ["en-US", "1.35.0 notes"], "loc2": ["en-GB", "1.35.0 notes, GB"]},
        }
        self.phased = {}
        self.review = {}
        self.details = {}
        self.release_polls = 1
        self.submissions = {"s1": {"state": "WAITING_FOR_REVIEW", "items": ["v135"], "polls": 0}}
        self.cancel_polls = 1
        self.cancel_ends_in = "COMPLETE"
        self.failures = {}
        self.calls = []

    def fail(self, method, path, code, skip=0, times=1):
        self.failures[(method, path)] = [None] * skip + [code] * times

    def set_state(self, version_id, state):
        self.versions[version_id]["state"] = (state, state)

    def version(self, version_id):
        version = self.versions[version_id]
        return {"id": version_id, "type": "appStoreVersions", "attributes": {
            "versionString": version["versionString"], "appStoreState": version["state"][0],
            "appVersionState": version["state"][1], "releaseType": version["releaseType"]}}

    def editable(self, version_id):
        if not set(self.versions[version_id]["state"]) <= EDITABLE:
            raise Reply(409, {"errors": [{"code": "ENTITY_ERROR.STATE"}]})

    def __call__(self, request, timeout=None):
        method, url = request.get_method(), request.full_url[len(asc_submit.API):]
        path, _, query = url.partition("?")
        body = json.loads(request.data) if request.data else None
        self.calls.append((method, path, body))
        pending = self.failures.get((method, path))
        try:
            if pending:
                code = pending.pop(0)
                if code:
                    raise Reply(code, {"errors": [{"code": "INJECTED"}]})
            raise Reply(*self.answer(method, path, query, body))
        except Reply as reply:
            raw = json.dumps(reply.body).encode() if reply.body is not None else b""
            if reply.code >= 400:
                raise urllib.error.HTTPError(request.full_url, reply.code, "error", {}, io.BytesIO(raw))
            return io.BytesIO(raw)

    def answer(self, method, path, query, body):
        parts = path.strip("/").split("/")[1:]
        if path == "/v1/builds":
            number = query.split("filter[version]=")[1].split("&")[0]
            return 200, {"data": [{"id": b, "attributes": {"processingState": self.processing, "version": n}}
                                  for b, n in self.builds.items() if n == number]}
        if path == f"/v1/apps/{APP}/appStoreVersions":
            wanted = query.split("filter[versionString]=")[1].split("&")[0] if "versionString" in query else None
            return 200, {"data": [self.version(v) for v, data in self.versions.items()
                                  if wanted in (None, data["versionString"])]}
        if path == "/v1/appStoreVersions" and method == "POST":
            self.versions["v-new"] = {"versionString": body["data"]["attributes"]["versionString"],
                                      "state": ("PREPARE_FOR_SUBMISSION",) * 2,
                                      "releaseType": "AFTER_APPROVAL", "build": None}
            self.localizations["v-new"] = {"l-new": ["en-US", ""]}
            return 201, {"data": self.version("v-new")}
        if parts[0] == "appStoreVersions":
            version_id = parts[1]
            tail = parts[2:]
            if not tail and method == "GET":
                version = self.versions[version_id]
                if version.get("releasing") is not None:
                    version["releasing"] -= 1
                    if version["releasing"] < 0:
                        version["state"] = ("READY_FOR_SALE", "READY_FOR_DISTRIBUTION")
                        version["releasing"] = None
                return 200, {"data": self.version(version_id)}
            if not tail and method == "PATCH":
                self.editable(version_id)
                self.versions[version_id].update(body["data"]["attributes"])
                return 200, {"data": self.version(version_id)}
            if tail == ["build"]:
                build = self.versions[version_id]["build"]
                if not build:
                    return 404, {"errors": []}
                return 200, {"data": {"id": build, "attributes": {"version": self.builds[build]}}}
            if tail == ["relationships", "build"]:
                self.editable(version_id)
                self.versions[version_id]["build"] = body["data"]["id"]
                return 204, None
            if tail == ["appStoreVersionLocalizations"]:
                return 200, {"data": [{"id": l, "attributes": {"locale": locale, "whatsNew": text}}
                                      for l, (locale, text) in self.localizations[version_id].items()]}
            if tail == ["appStoreVersionPhasedRelease"]:
                if version_id not in self.phased:
                    return 404, {"errors": []}
                return 200, {"data": {"id": self.phased[version_id], "attributes": {"phasedReleaseState": "INACTIVE"}}}
            if tail == ["appStoreReviewDetail"]:
                if version_id not in self.review:
                    return 404, {"errors": []}
                detail_id = self.review[version_id]
                return 200, {"data": {"id": detail_id, "attributes": dict(self.details[detail_id])}}
        if parts[0] == "appStoreReviewDetails":
            if method == "POST":
                detail_id = f"d{len(self.details) + 1}"
                self.details[detail_id] = dict(body["data"]["attributes"])
                self.review[body["data"]["relationships"]["appStoreVersion"]["data"]["id"]] = detail_id
                return 201, {"data": {"id": detail_id, "attributes": dict(self.details[detail_id])}}
            detail_id = parts[1]
            if method == "PATCH":
                attributes = body["data"]["attributes"]
                if not all(attributes.get(field) for field in asc_submit.CONTACT_FIELDS):
                    return 409, {"errors": [{"code": "ENTITY_ERROR.ATTRIBUTE.REQUIRED"}]}
                self.details[detail_id].update(attributes)
            return 200, {"data": {"id": detail_id, "attributes": dict(self.details[detail_id])}}
        if path == "/v1/appStoreVersionReleaseRequests":
            version_id = body["data"]["relationships"]["appStoreVersion"]["data"]["id"]
            if self.versions[version_id]["state"] != ("PENDING_DEVELOPER_RELEASE",) * 2:
                return 409, {"errors": [{"code": "ENTITY_ERROR.STATE"}]}
            self.versions[version_id]["state"] = ("PROCESSING_FOR_APP_STORE", "PROCESSING_FOR_DISTRIBUTION")
            self.versions[version_id]["releasing"] = self.release_polls
            return 201, {"data": {"id": "r1"}}
        if parts[0] == "appStoreVersionLocalizations":
            if parts[2:] == ["appScreenshotSets"]:
                return 200, {"data": []}
            for version_id, entries in self.localizations.items():
                if parts[1] in entries:
                    self.editable(version_id)
                    entries[parts[1]][1] = body["data"]["attributes"]["whatsNew"]
                    return 200, {}
        if parts[0] == "appStoreVersionPhasedReleases" and method == "DELETE":
            self.phased = {v: p for v, p in self.phased.items() if p != parts[1]}
            return 204, None
        if path == "/v1/reviewSubmissions" and method == "GET":
            return 200, {"data": [{"id": s, "attributes": {"state": data["state"]}}
                                  for s, data in self.submissions.items() if data["state"] in OPEN]}
        if path == "/v1/reviewSubmissions" and method == "POST":
            submission_id = f"s{len(self.submissions) + 1}"
            self.submissions[submission_id] = {"state": "READY_FOR_REVIEW", "items": [], "polls": 0}
            return 201, {"data": {"id": submission_id}}
        if path == "/v1/reviewSubmissionItems":
            submission_id = body["data"]["relationships"]["reviewSubmission"]["data"]["id"]
            version_id = body["data"]["relationships"]["appStoreVersion"]["data"]["id"]
            if any(version_id in s["items"] and s["state"] in OPEN for s in self.submissions.values()):
                return 409, {"errors": [{"code": "ITEM_PART_OF_ANOTHER_SUBMISSION"}]}
            self.submissions[submission_id]["items"].append(version_id)
            return 201, {"data": {"id": "item"}}
        if parts[0] == "reviewSubmissions":
            submission = self.submissions[parts[1]]
            if parts[2:] == ["items"]:
                return 200, {"data": [{"id": f"i{n}", "relationships": {"appStoreVersion": {
                    "data": {"type": "appStoreVersions", "id": v} if v else None}}}
                    for n, v in enumerate(submission["items"])]}
            if method == "PATCH":
                attributes = body["data"]["attributes"]
                if attributes.get("canceled"):
                    submission["state"] = "CANCELING"
                if attributes.get("submitted"):
                    submission["state"] = "WAITING_FOR_REVIEW"
                    for version_id in submission["items"]:
                        self.set_state(version_id, "WAITING_FOR_REVIEW")
                return 200, {"data": {"attributes": {"state": submission["state"]}}}
            if submission["state"] == "CANCELING":
                submission["polls"] += 1
                if self.cancel_polls is not None and submission["polls"] > self.cancel_polls:
                    submission["state"] = self.cancel_ends_in
                    for version_id in submission["items"]:
                        self.set_state(version_id, "DEVELOPER_REJECTED" if self.cancel_ends_in == "COMPLETE"
                                       else self.cancel_ends_in)
            return 200, {"data": {"attributes": {"state": submission["state"]}}}
        raise AssertionError(f"unexpected request {method} {path}")

    def writes(self):
        return [(method, path) for method, path, _ in self.calls if method != "GET"]

    def written(self, method, path, index=0):
        return [body for m, p, body in self.calls if (m, p) == (method, path)][index]["data"]

    def notes(self, version_id):
        return {l: text for l, (_, text) in self.localizations[version_id].items()}


class Reply(Exception):
    def __init__(self, code, body):
        self.code, self.body = code, body


CANCEL = ("PATCH", "/v1/reviewSubmissions/s1")
RENAME = ("PATCH", "/v1/appStoreVersions/v135")
BUILD = ("PATCH", "/v1/appStoreVersions/v135/relationships/build")
LOC1 = ("PATCH", "/v1/appStoreVersionLocalizations/loc1")
LOC2 = ("PATCH", "/v1/appStoreVersionLocalizations/loc2")
NEW_SUBMISSION = ("POST", "/v1/reviewSubmissions")
ITEM = ("POST", "/v1/reviewSubmissionItems")
OLD_NOTES = {"loc1": "1.35.0 notes", "loc2": "1.35.0 notes, GB"}


def sent(submission_id):
    return ("PATCH", f"/v1/reviewSubmissions/{submission_id}")


class SwapTest(unittest.TestCase):
    """prepare, submit and status against today's shape: 1.35.0 waiting, 1.35.1 new."""

    def setUp(self):
        AscSubmitTest.setUp(self)
        self.clock = [0.0]
        self.patch(asc_submit.time, "time", lambda: self.clock[0])
        self.patch(asc_submit.time, "sleep", lambda seconds: self.clock.__setitem__(0, self.clock[0] + seconds))
        self.asc = FakeAsc()
        self.patch(asc_submit.urllib.request, "urlopen", self.asc)

    patch = AscSubmitTest.patch

    def run_modes(self, *modes):
        with contextlib.redirect_stdout(io.StringIO()) as printed:
            try:
                for mode in modes:
                    asc_submit.MODES[mode]()
            except SystemExit as stop:
                return stop.code, printed.getvalue()
        return None, printed.getvalue()

    def assert_untouched(self):
        self.assertEqual(self.asc.versions["v135"]["versionString"], "1.35.0")
        self.assertEqual(self.asc.versions["v135"]["build"], "b42")
        self.assertEqual(self.asc.notes("v135"), OLD_NOTES)

    def assert_resubmitted_as_it_was(self, code):
        self.assertIsInstance(code, str)
        self.assertTrue(code.startswith("swap failed: "), code)
        self.assertTrue(code.endswith("; 1.35.0 resubmitted for review as it was"), code)
        self.assert_untouched()
        self.assertEqual(self.asc.versions["v135"]["state"], ("WAITING_FOR_REVIEW",) * 2)
        self.assertEqual(self.asc.versions["v135"]["releaseType"], "AFTER_APPROVAL")
        self.assertEqual(self.asc.phased, {})

    def test_swap_cancels_renames_prepares_and_submits(self):
        code, printed = self.run_modes("prepare", "submit", "status")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes(), [CANCEL, RENAME, BUILD, LOC1, LOC2, NEW_SUBMISSION, ITEM, sent("s2")])
        self.assertEqual(self.asc.written(*CANCEL)["attributes"], {"canceled": True})
        self.assertEqual(self.asc.written(*RENAME)["attributes"],
                         {"versionString": "1.35.1", "releaseType": "AFTER_APPROVAL"})
        self.assertEqual(self.asc.written(*BUILD)["id"], "b43")
        self.assertEqual(self.asc.notes("v135"), {"loc1": "Faster search.", "loc2": "Faster search."})
        self.assertEqual(self.asc.versions["v135"]["state"], ("WAITING_FOR_REVIEW",) * 2)
        self.assertIn("already waiting for review", printed)
        report = json.loads(printed.strip().splitlines()[-1])
        self.assertEqual(report["state"], ["WAITING_FOR_REVIEW"])
        self.assertEqual(report["build"], "43")
        self.assertTrue(report["whatsNew_matches"])
        self.assertEqual(report["phased"], "none (100% on approval)")

    def test_existing_version_is_prepared_without_a_swap(self):
        self.asc.versions["v135"].update(versionString="1.35.1", state=("PREPARE_FOR_SUBMISSION",) * 2)
        self.asc.phased["v135"] = "p1"
        code, printed = self.run_modes("prepare")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes(), [BUILD, LOC1, LOC2, ("DELETE", "/v1/appStoreVersionPhasedReleases/p1")])
        self.assertFalse(any(path.startswith("/v1/reviewSubmissions") for _, path, _ in self.asc.calls))
        self.assertEqual(sum(path == f"/v1/apps/{APP}/appStoreVersions" for _, path, _ in self.asc.calls), 1)

    def test_no_earlier_version_creates_the_new_one(self):
        del self.asc.versions["v135"]
        self.asc.submissions.clear()
        code, printed = self.run_modes("prepare", "submit")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes(), [
            ("POST", "/v1/appStoreVersions"), ("PATCH", "/v1/appStoreVersions/v-new/relationships/build"),
            ("PATCH", "/v1/appStoreVersionLocalizations/l-new"), NEW_SUBMISSION, ITEM, sent("s1")])

    def test_in_review_defers_with_no_writes(self):
        for state in ("IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE"):
            with self.subTest(state=state):
                self.asc = FakeAsc()
                self.patch(asc_submit.urllib.request, "urlopen", self.asc)
                self.asc.set_state("v135", state)
                code, printed = self.run_modes("prepare")
                self.assertEqual(code, asc_submit.DEFERRED_EXIT)
                self.assertEqual(self.asc.writes(), [])
                self.assertIn("Nothing was changed", printed)

    def test_build_not_valid_reads_no_versions_and_writes_nothing(self):
        self.asc.processing = "PROCESSING"
        code, _ = self.run_modes("prepare")
        self.assertIn("not VALID", str(code))
        self.assertEqual(self.asc.writes(), [])
        self.assertFalse(any("appStoreVersions" in path for _, path, _ in self.asc.calls))

    def assert_fails_closed(self, message):
        code, printed = self.run_modes("prepare")
        self.assertIsInstance(code, str, printed)
        self.assertIn(message, code)
        self.assertEqual(self.asc.writes(), [])
        self.assert_untouched()

    def test_two_candidate_versions_fail_closed(self):
        self.asc.versions["v1341"] = {"versionString": "1.34.1", "state": ("PREPARE_FOR_SUBMISSION",) * 2,
                                      "releaseType": "AFTER_APPROVAL", "build": None}
        self.assert_fails_closed("more than one unreleased version")

    def test_submission_with_extra_items_fails_closed(self):
        self.asc.submissions["s1"]["items"].append(None)
        self.assert_fails_closed("holds 2 items")

    def test_other_unexpected_shapes_fail_closed(self):
        def two_open(asc):
            asc.submissions["s0"] = {"state": "READY_FOR_REVIEW", "items": [], "polls": 0}

        def other_version(asc):
            asc.submissions["s1"]["items"] = ["v134"]

        def unknown(asc):
            asc.set_state("v135", "SOMETHING_NEW")

        def disagree(asc):
            asc.versions["v135"]["state"] = ("WAITING_FOR_REVIEW", "IN_REVIEW")

        def editable(asc):
            asc.set_state("v135", "DEVELOPER_REJECTED")

        def not_lower(asc):
            asc.versions["v135"]["versionString"] = "1.36.0"

        def phased(asc):
            asc.phased["v135"] = "p9"

        def no_build(asc):
            asc.versions["v135"]["build"] = None

        cases = [(two_open, "2 open review submissions"), (other_version, "not only version 1.35.0"),
                 (unknown, "does not handle"), (disagree, "does not handle"),
                 (editable, "not WAITING_FOR_REVIEW"), (not_lower, "not lower"),
                 (phased, "has a phased release"), (no_build, "has no build")]
        for shape, message in cases:
            with self.subTest(shape.__name__):
                self.asc = FakeAsc()
                self.patch(asc_submit.urllib.request, "urlopen", self.asc)
                shape(self.asc)
                code, printed = self.run_modes("prepare")
                self.assertIsInstance(code, str, printed)
                self.assertIn(message, code)
                self.assertEqual(self.asc.writes(), [])

    def test_listing_with_a_second_page_fails_closed(self):
        original = self.asc.answer

        def paged(method, path, query, body):
            code, payload = original(method, path, query, body)
            if path == f"/v1/apps/{APP}/appStoreVersions" and "versionString" not in query:
                payload["links"] = {"next": "page-2"}
            return code, payload

        self.asc.answer = paged
        self.assert_fails_closed("more than one page")

    def test_failure_after_the_rename_restores_name_build_and_notes(self):
        self.asc.fail(*LOC2, 409)
        code, printed = self.run_modes("prepare")
        self.assertEqual(self.asc.writes(), [
            CANCEL, RENAME, BUILD, LOC1, LOC2,
            RENAME, BUILD, LOC1,
            NEW_SUBMISSION, ITEM, sent("s2"),
        ])
        self.assertEqual(self.asc.written(*RENAME, index=1)["attributes"],
                         {"versionString": "1.35.0", "releaseType": "AFTER_APPROVAL"})
        self.assertEqual(self.asc.written(*BUILD, index=1)["id"], "b42")
        self.assertEqual(self.asc.written(*LOC1, index=1)["attributes"], {"whatsNew": "1.35.0 notes"})
        self.assertIn("409", code)
        self.assert_resubmitted_as_it_was(code)
        self.assertEqual(self.asc.submissions["s2"]["items"], ["v135"])

    def test_build_attach_409_restores_only_what_changed(self):
        self.asc.fail(*BUILD, 409)
        code, printed = self.run_modes("prepare")
        self.assertEqual(self.asc.writes(), [CANCEL, RENAME, BUILD, RENAME, NEW_SUBMISSION, ITEM, sent("s2")])
        self.assert_resubmitted_as_it_was(code)

    def test_failure_on_the_new_submission_rolls_back_fully(self):
        cases = {
            "adding the item": (ITEM, [CANCEL, RENAME, BUILD, LOC1, LOC2, NEW_SUBMISSION, ITEM,
                                       RENAME, BUILD, LOC1, LOC2, ITEM, sent("s2")]),
            "sending it": (sent("s2"), [CANCEL, RENAME, BUILD, LOC1, LOC2, NEW_SUBMISSION, ITEM, sent("s2"),
                                        RENAME, BUILD, LOC1, LOC2, sent("s2")]),
            "creating it": (NEW_SUBMISSION, [CANCEL, RENAME, BUILD, LOC1, LOC2, NEW_SUBMISSION,
                                             RENAME, BUILD, LOC1, LOC2, NEW_SUBMISSION, ITEM, sent("s2")]),
        }
        for name, (failing, writes) in cases.items():
            with self.subTest(name):
                self.asc = FakeAsc()
                self.patch(asc_submit.urllib.request, "urlopen", self.asc)
                self.asc.fail(*failing, 500)
                code, printed = self.run_modes("prepare")
                self.assertEqual(self.asc.writes(), writes)
                self.assertIn("500", code)
                self.assert_resubmitted_as_it_was(code)

    def test_failed_read_back_withdraws_the_new_submission_and_rolls_back(self):
        self.asc.fail("GET", "/v1/appStoreVersions/v135/build", 500, skip=1)
        code, printed = self.run_modes("prepare")
        self.assertEqual(self.asc.writes(), [
            CANCEL, RENAME, BUILD, LOC1, LOC2, NEW_SUBMISSION, ITEM, sent("s2"),
            sent("s2"), RENAME, BUILD, LOC1, LOC2, NEW_SUBMISSION, ITEM, sent("s3"),
        ])
        self.assertEqual(self.asc.written(*sent("s2"), index=1)["attributes"], {"canceled": True})
        self.assertEqual(self.asc.submissions["s2"]["state"], "COMPLETE")
        self.assert_resubmitted_as_it_was(code)

    def test_cancel_that_never_completes_fails_loudly_without_restoring(self):
        self.asc.cancel_polls = None
        code, printed = self.run_modes("prepare")
        self.assertEqual(code, asc_submit.ROLLBACK_FAILED_EXIT)
        self.assertEqual(self.asc.writes(), [CANCEL])
        self.assertIn("did not finish within 10 minutes", printed)
        self.assertIn("cannot be edited, so nothing was restored", printed)
        self.assertIn("Done: nothing. Not done: rename back to 1.35.0, re-attach build 42", printed)
        self.assertGreater(self.clock[0], asc_submit.CANCEL_WAIT_SECONDS)
        self.assertLess(self.clock[0], asc_submit.CANCEL_WAIT_SECONDS + 2 * asc_submit.CANCEL_POLL_SECONDS)
        self.assert_untouched()

    def test_review_starting_during_the_cancel_fails_loudly(self):
        self.asc.cancel_ends_in = "IN_REVIEW"
        code, printed = self.run_modes("prepare")
        self.assertEqual(code, asc_submit.ROLLBACK_FAILED_EXIT)
        self.assertEqual(self.asc.writes(), [CANCEL])
        self.assertIn("went to IN_REVIEW", printed)

    def test_rename_error_resubmits_the_old_version(self):
        for status_code in (409, 500):
            with self.subTest(code=status_code):
                self.asc = FakeAsc()
                self.patch(asc_submit.urllib.request, "urlopen", self.asc)
                self.asc.fail(*RENAME, status_code)
                code, printed = self.run_modes("prepare")
                self.assertEqual(self.asc.writes(), [CANCEL, RENAME, NEW_SUBMISSION, ITEM, sent("s2")])
                self.assertIn(str(status_code), code)
                self.assert_resubmitted_as_it_was(code)

    def test_http_error_on_the_cancel_fails_loudly_without_further_writes(self):
        self.asc.fail(*CANCEL, 500)
        code, printed = self.run_modes("prepare")
        self.assertEqual(code, asc_submit.ROLLBACK_FAILED_EXIT)
        self.assertEqual(self.asc.writes(), [CANCEL])
        self.assert_untouched()

    def test_rollback_that_fails_partway_has_its_own_exit_and_names_the_steps(self):
        self.asc.fail(*LOC2, 409)
        self.asc.fail(*BUILD, 409, skip=1)
        code, printed = self.run_modes("prepare")
        self.assertEqual(code, asc_submit.ROLLBACK_FAILED_EXIT)
        self.assertEqual(self.asc.writes(), [CANCEL, RENAME, BUILD, LOC1, LOC2, RENAME, BUILD])
        self.assertIn("App Store rollback incomplete", printed)
        self.assertIn("failed at 're-attach build 42'", printed)
        self.assertIn("Done: check 1.35.0 can be edited, rename back to 1.35.0. Not done: restore What's New, "
                      "remove any phased release, resubmit 1.35.0, read back.", printed)
        self.assertNotIn("Bearer", printed)
        self.assertEqual(self.asc.versions["v135"]["versionString"], "1.35.0")
        self.assertEqual(self.asc.versions["v135"]["build"], "b43")

    def test_status_fails_unless_waiting_for_review(self):
        self.asc.versions["v135"].update(versionString="1.35.1", build="b43",
                                         state=("PREPARE_FOR_SUBMISSION",) * 2)
        self.asc.localizations["v135"]["loc1"][1] = "Faster search."
        code, _ = self.run_modes("status")
        self.assertIn("does not match", str(code))
        self.assertEqual(self.asc.writes(), [])


class HoldTest(unittest.TestCase):
    """HOLD=true: prepare the version, leave it in Prepare for Submission, and
    never touch an earlier version's review."""

    patch = AscSubmitTest.patch
    run_modes = SwapTest.run_modes
    assert_untouched = SwapTest.assert_untouched

    def setUp(self):
        SwapTest.setUp(self)
        self.addCleanup(os.environ.pop, "HOLD", None)
        os.environ["HOLD"] = "true"

    def release_the_earlier_version(self):
        self.asc.set_state("v135", "READY_FOR_SALE")
        self.asc.submissions["s1"]["state"] = "COMPLETE"

    def test_hold_prepares_the_version_and_sends_nothing_for_review(self):
        self.release_the_earlier_version()
        code, printed = self.run_modes("prepare", "status")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes(), [
            ("POST", "/v1/appStoreVersions"), ("PATCH", "/v1/appStoreVersions/v-new/relationships/build"),
            ("PATCH", "/v1/appStoreVersionLocalizations/l-new")])
        self.assertIn("held: 1.35.1 stays in Prepare for Submission", printed)
        report = json.loads(printed.strip().splitlines()[-1])
        self.assertEqual(report["state"], ["PREPARE_FOR_SUBMISSION"])
        self.assertEqual(report["build"], "43")
        self.assertTrue(report["whatsNew_matches"])

    def test_hold_never_swaps_a_version_waiting_for_review(self):
        code, printed = self.run_modes("prepare")
        self.assertEqual(code, asc_submit.DEFERRED_EXIT)
        self.assertEqual(self.asc.writes(), [])
        self.assertIn("a held run never swaps it out", printed)
        self.assert_untouched()
        self.assertEqual(self.asc.submissions["s1"]["state"], "WAITING_FOR_REVIEW")

    def test_hold_still_defers_when_the_earlier_version_is_in_review(self):
        self.asc.set_state("v135", "IN_REVIEW")
        code, _ = self.run_modes("prepare")
        self.assertEqual(code, asc_submit.DEFERRED_EXIT)
        self.assertEqual(self.asc.writes(), [])

    def test_submit_refuses_while_held(self):
        self.release_the_earlier_version()
        self.run_modes("prepare")
        before = self.asc.writes()
        code, _ = self.run_modes("submit")
        self.assertIn("HOLD is set", str(code))
        self.assertEqual(self.asc.writes(), before)

    def test_held_status_fails_once_the_version_is_waiting_for_review(self):
        self.asc.versions["v135"].update(versionString="1.35.1", build="b43")
        self.asc.localizations["v135"]["loc1"][1] = "Faster search."
        code, _ = self.run_modes("status")
        self.assertIn("does not match", str(code))

    def test_a_later_run_without_hold_submits_the_held_version_and_keeps_its_listing(self):
        self.release_the_earlier_version()
        self.run_modes("prepare")
        os.environ.pop("HOLD")
        held_writes = len(self.asc.writes())
        code, printed = self.run_modes("prepare", "submit", "status")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes()[held_writes:], [
            ("PATCH", "/v1/appStoreVersions/v-new/relationships/build"),
            ("PATCH", "/v1/appStoreVersionLocalizations/l-new"), NEW_SUBMISSION, ITEM, sent("s2")])
        self.assertEqual(json.loads(printed.strip().splitlines()[-1])["state"], ["WAITING_FOR_REVIEW"])

    def retry_after(self, items):
        self.release_the_earlier_version()
        self.run_modes("prepare")
        os.environ.pop("HOLD")
        self.asc.submissions["s9"] = {"state": "READY_FOR_REVIEW", "items": items, "polls": 0}
        before = len(self.asc.writes())
        code, printed = self.run_modes("prepare", "submit", "status")
        return code, printed, self.asc.writes()[before:]

    def test_a_retry_reuses_the_empty_submission_a_failed_submit_left(self):
        code, printed, writes = self.retry_after([])
        self.assertIsNone(code, printed)
        self.assertEqual(writes, [
            ("PATCH", "/v1/appStoreVersions/v-new/relationships/build"),
            ("PATCH", "/v1/appStoreVersionLocalizations/l-new"), ITEM, sent("s9")])
        self.assertIn("reusing unsent review submission s9, holding 0 item(s)", printed)
        self.assertEqual(json.loads(printed.strip().splitlines()[-1])["state"], ["WAITING_FOR_REVIEW"])

    def test_a_retry_sends_a_leftover_submission_that_already_holds_the_version(self):
        code, printed, writes = self.retry_after(["v-new"])
        self.assertIsNone(code, printed)
        self.assertEqual(writes[2:], [sent("s9")])
        self.assertEqual(json.loads(printed.strip().splitlines()[-1])["state"], ["WAITING_FOR_REVIEW"])

    def test_a_leftover_submission_holding_another_version_stops_the_submit(self):
        code, _, writes = self.retry_after(["v134"])
        self.assertIn("unsent review submission s9 holds something other than 1.35.1", str(code))
        self.assertEqual(writes[2:], [])

    def test_two_unsent_submissions_stop_the_submit(self):
        self.asc.submissions["s8"] = {"state": "READY_FOR_REVIEW", "items": [], "polls": 0}
        code, _, writes = self.retry_after([])
        self.assertIn("2 unsent review submissions", str(code))
        self.assertEqual(writes[2:], [])



PASSWORD = "pw-Secret-123"
PASSPHRASE = "five words for the vault"
CONTACTS = {"contactFirstName": "Ada", "contactLastName": "Lovelace", "contactPhone": "+44 20 0000 0000",
            "contactEmail": "contact@example.com"}
REVIEW_TEXT = "SIGNING IN\nEnter review@kapynotes.com and [password], then [passphrase].\n"


class ManualTest(unittest.TestCase):
    """MANUAL=true: every path leaves the version as MANUAL, checked before
    and after sending."""

    patch = AscSubmitTest.patch
    run_modes = SwapTest.run_modes
    assert_untouched = SwapTest.assert_untouched

    def setUp(self):
        SwapTest.setUp(self)
        self.addCleanup(os.environ.pop, "MANUAL", None)
        os.environ["MANUAL"] = "true"

    def test_a_swap_renames_as_manual_and_reads_it_back(self):
        code, printed = self.run_modes("prepare", "submit", "status")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.written(*RENAME)["attributes"],
                         {"versionString": "1.35.1", "releaseType": "MANUAL"})
        self.assertEqual(self.asc.versions["v135"]["releaseType"], "MANUAL")
        self.assertIn('"releaseType": "MANUAL"', printed)
        self.assertEqual(json.loads(printed.strip().splitlines()[-1])["releaseType"], "MANUAL")

    def test_a_failed_swap_puts_the_earlier_version_back_as_after_approval(self):
        self.asc.fail(*LOC2, 409)
        code, printed = self.run_modes("prepare")
        SwapTest.assert_resubmitted_as_it_was(self, code)
        self.assertEqual(self.asc.written(*RENAME, index=1)["attributes"],
                         {"versionString": "1.35.0", "releaseType": "AFTER_APPROVAL"})

    def test_a_new_version_is_created_as_manual(self):
        del self.asc.versions["v135"]
        self.asc.submissions.clear()
        code, printed = self.run_modes("prepare", "submit", "status")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.written("POST", "/v1/appStoreVersions")["attributes"]["releaseType"], "MANUAL")
        self.assertEqual(json.loads(printed.strip().splitlines()[-1])["releaseType"], "MANUAL")

    def test_a_found_version_is_set_to_manual_and_read_back(self):
        self.asc.versions["v135"].update(versionString="1.35.1", state=("PREPARE_FOR_SUBMISSION",) * 2)
        code, printed = self.run_modes("prepare")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes()[0], RENAME)
        self.assertEqual(self.asc.written(*RENAME)["attributes"], {"releaseType": "MANUAL"})
        self.assertIn("releaseType MANUAL", printed)

    def test_a_found_version_that_will_not_take_manual_stops_before_anything_else(self):
        self.asc.versions["v135"].update(versionString="1.35.1", state=("PREPARE_FOR_SUBMISSION",) * 2)
        original = self.asc.answer

        def ignores_release_type(method, path, query, body):
            if method == "PATCH" and path == "/v1/appStoreVersions/v135":
                return 200, {"data": self.asc.version("v135")}
            return original(method, path, query, body)

        self.asc.answer = ignores_release_type
        code, _ = self.run_modes("prepare")
        self.assertIn("releaseType reads AFTER_APPROVAL, not MANUAL", str(code))
        self.assertEqual(self.asc.writes(), [RENAME])

    def test_submit_refuses_a_version_that_reverted_to_after_approval(self):
        self.asc.versions["v135"].update(versionString="1.35.1", build="b43", releaseType="AFTER_APPROVAL",
                                         state=("PREPARE_FOR_SUBMISSION",) * 2)
        code, _ = self.run_modes("submit")
        self.assertIn("not MANUAL, so nothing is sent", str(code))
        self.assertEqual(self.asc.writes(), [])

    def test_status_fails_when_it_reverted_after_sending(self):
        self.asc.versions["v135"].update(versionString="1.35.1", build="b43", releaseType="AFTER_APPROVAL")
        self.asc.localizations["v135"]["loc1"][1] = "Faster search."
        code, _ = self.run_modes("status")
        self.assertIn("does not match", str(code))

    def test_without_manual_status_takes_either(self):
        os.environ.pop("MANUAL")
        self.asc.versions["v135"].update(versionString="1.35.1", build="b43", releaseType="MANUAL")
        self.asc.localizations["v135"]["loc1"][1] = "Faster search."
        code, printed = self.run_modes("status")
        self.assertIsNone(code, printed)


class ReleaseTest(unittest.TestCase):
    """approved and release: only a version in Pending Developer Release, with
    this build, is released."""

    patch = AscSubmitTest.patch
    run_modes = SwapTest.run_modes

    def setUp(self):
        SwapTest.setUp(self)
        os.environ["VER"] = "1.35.0"
        os.environ["BUILD"] = "42"
        self.asc.set_state("v135", "PENDING_DEVELOPER_RELEASE")
        self.asc.submissions["s1"]["state"] = "COMPLETE"

    def test_approved_passes_only_for_pending_developer_release(self):
        code, printed = self.run_modes("approved")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes(), [])
        for state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "READY_FOR_SALE", "REJECTED", "PENDING_APPLE_RELEASE"):
            with self.subTest(state=state):
                self.asc.set_state("v135", state)
                code, printed = self.run_modes("approved")
                self.assertEqual(code, asc_submit.NOT_PENDING_EXIT)
                self.assertIn(f"is ['{state}'], not PENDING_DEVELOPER_RELEASE, so nothing was changed", printed)
                self.assertEqual(self.asc.writes(), [])

    def test_release_asks_apple_and_waits_until_it_is_out(self):
        self.asc.release_polls = 3
        code, printed = self.run_modes("release")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.writes(), [("POST", "/v1/appStoreVersionReleaseRequests")])
        self.assertEqual(self.asc.written("POST", "/v1/appStoreVersionReleaseRequests")["relationships"],
                         {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": "v135"}}})
        self.assertIn("1.35.0 is out", printed)
        self.assertEqual(self.clock[0], 3 * asc_submit.POLL_SECONDS)

    def test_release_waits_through_the_states_apple_passes_on_the_way_out(self):
        sequence = [("PENDING_APPLE_RELEASE", "PENDING_APPLE_RELEASE"),
                    ("READY_FOR_SALE", "PROCESSING_FOR_DISTRIBUTION"),
                    ("READY_FOR_SALE", "READY_FOR_DISTRIBUTION")]
        self.asc.release_polls = 10 ** 6
        answer = self.asc.answer

        def stepping(method, path, query, body):
            version = self.asc.versions["v135"]
            if method == "GET" and path == "/v1/appStoreVersions/v135" and version.get("releasing") is not None:
                version["state"] = sequence.pop(0)
                version["releasing"] = None if not sequence else version["releasing"] + 1
            return answer(method, path, query, body)

        self.patch(self.asc, "answer", stepping)
        code, printed = self.run_modes("release")
        self.assertIsNone(code, printed)
        self.assertEqual(sequence, [])
        self.assertIn("1.35.0 is out", printed)
        self.assertEqual(self.asc.writes(), [("POST", "/v1/appStoreVersionReleaseRequests")])

    def test_release_changes_nothing_in_any_other_state(self):
        self.asc.set_state("v135", "WAITING_FOR_REVIEW")
        code, _ = self.run_modes("release")
        self.assertEqual(code, asc_submit.NOT_PENDING_EXIT)
        self.assertEqual(self.asc.writes(), [])

    def test_release_refuses_another_build(self):
        os.environ["BUILD"] = "43"
        code, _ = self.run_modes("release")
        self.assertIn("has build 42, not 43; nothing was changed", str(code))
        self.assertEqual(self.asc.writes(), [])

    def test_release_that_never_lands_fails_saying_so(self):
        self.asc.release_polls = 10 ** 6
        code, _ = self.run_modes("release")
        self.assertIn("the release was requested, but App Store Connect did not say 1.35.0 is out", str(code))


class ReviewNotesTest(unittest.TestCase):
    """REVIEW_NOTES_FILE: checked before any change, written with the contact
    fields as they are, read back, and never printed."""

    patch = AscSubmitTest.patch
    run_modes = SwapTest.run_modes
    assert_untouched = SwapTest.assert_untouched

    def setUp(self):
        SwapTest.setUp(self)
        handle = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False, encoding="utf-8")
        handle.write(REVIEW_TEXT)
        handle.close()
        self.addCleanup(os.unlink, handle.name)
        self.file = handle.name
        for name, value in (("REVIEW_NOTES_FILE", handle.name), ("STORE_REVIEW_PASSWORD", PASSWORD),
                            ("STORE_REVIEW_PASSPHRASE", PASSPHRASE)):
            self.addCleanup(os.environ.pop, name, None)
            os.environ[name] = value
        self.asc.details["d135"] = {**CONTACTS, "notes": "1.35.0 review notes", "demoAccountName": "old",
                                    "demoAccountPassword": "old-pw", "demoAccountRequired": True}
        self.asc.review["v135"] = "d135"

    def write(self, text):
        with open(self.file, "w", encoding="utf-8") as handle:
            handle.write(text)

    def assert_nothing_secret(self, printed, code=None):
        for secret in (PASSWORD, PASSPHRASE, "SIGNING IN", *CONTACTS.values()):
            self.assertNotIn(secret, printed)
            self.assertNotIn(secret, str(code))

    def expected(self):
        return {**CONTACTS, "notes": REVIEW_TEXT.strip().replace("[password]", PASSWORD)
                .replace("[passphrase]", PASSPHRASE), "demoAccountName": "review@kapynotes.com",
                "demoAccountPassword": PASSWORD, "demoAccountRequired": True}

    def test_a_swap_writes_the_notes_before_sending_and_reads_them_back(self):
        code, printed = self.run_modes("prepare", "submit", "status")
        self.assertIsNone(code, printed)
        writes = self.asc.writes()
        self.assertLess(writes.index(("PATCH", "/v1/appStoreReviewDetails/d135")), writes.index(NEW_SUBMISSION))
        self.assertEqual(self.asc.details["d135"], self.expected())
        self.assertIn('{"notes_match": true, "sign_in_matches": true, "contacts_unchanged": true}', printed)
        self.assert_nothing_secret(printed)

    def test_a_found_version_gets_the_notes(self):
        self.asc.versions["v135"].update(versionString="1.35.1", state=("PREPARE_FOR_SUBMISSION",) * 2)
        code, printed = self.run_modes("prepare")
        self.assertIsNone(code, printed)
        self.assertEqual(self.asc.details["d135"], self.expected())
        self.assert_nothing_secret(printed)

    def test_a_new_version_carries_the_contacts_over_from_the_newest_earlier_one(self):
        self.asc.versions["v135"].update(state=("READY_FOR_SALE", "READY_FOR_DISTRIBUTION"))
        self.asc.submissions.clear()
        self.asc.details["d134"] = {**CONTACTS, "contactPhone": "+1 old"}
        self.asc.review["v134"] = "d134"
        code, printed = self.run_modes("prepare")
        self.assertIsNone(code, printed)
        created = self.asc.written("POST", "/v1/appStoreReviewDetails")
        self.assertEqual(created["relationships"]["appStoreVersion"]["data"]["id"], "v-new")
        self.assertEqual(self.asc.details[self.asc.review["v-new"]], self.expected())
        self.assertIn("carrying App Review's contact fields over from 1.35.0", printed)
        self.assert_nothing_secret(printed)

    def test_bad_input_stops_before_any_request(self):
        cases = [
            ("STORE_REVIEW_PASSWORD", "", None, "STORE_REVIEW_PASSWORD is empty"),
            ("STORE_REVIEW_PASSPHRASE", "  ", None, "STORE_REVIEW_PASSPHRASE is empty"),
            (None, None, "Enter [password] only.", "has no [passphrase]"),
            (None, None, "[password] [passphrase] " + "x" * 4000, "over the limit of 4000"),
            ("STORE_REVIEW_PASSWORD", "[passphrase]", None, "a placeholder is left"),
            (None, None, "", "REVIEW_NOTES_FILE is empty"),
        ]
        for name, value, text, message in cases:
            with self.subTest(message):
                self.asc.calls.clear()
                os.environ["STORE_REVIEW_PASSWORD"], os.environ["STORE_REVIEW_PASSPHRASE"] = PASSWORD, PASSPHRASE
                self.write(REVIEW_TEXT)
                if name:
                    os.environ[name] = value
                if text is not None:
                    self.write(text)
                code, printed = self.run_modes("prepare")
                self.assertIn(message, str(code))
                self.assertEqual(self.asc.calls, [])
                self.assert_nothing_secret(printed, code)

    def test_missing_contact_fields_stop_without_writing_the_notes(self):
        self.asc.versions["v135"].update(versionString="1.35.1", state=("PREPARE_FOR_SUBMISSION",) * 2)
        self.asc.details["d135"]["contactPhone"] = ""
        code, printed = self.run_modes("prepare")
        self.assertIn("contact fields are not all filled in", str(code))
        self.assertNotIn(("PATCH", "/v1/appStoreReviewDetails/d135"), self.asc.writes())

    def test_a_read_back_that_differs_fails_and_prints_only_what_differs(self):
        self.asc.versions["v135"].update(versionString="1.35.1", state=("PREPARE_FOR_SUBMISSION",) * 2)
        original = self.asc.answer

        def drops_the_password(method, path, query, body):
            code, payload = original(method, path, query, body)
            if method == "GET" and path == "/v1/appStoreReviewDetails/d135":
                payload["data"]["attributes"]["demoAccountPassword"] = None
            return code, payload

        self.asc.answer = drops_the_password
        code, printed = self.run_modes("prepare")
        self.assertIn("do not read back as written", str(code))
        self.assertIn('"sign_in_matches": false', printed)
        self.assert_nothing_secret(printed, code)

    def test_an_error_from_apple_prints_no_body(self):
        self.asc.versions["v135"].update(versionString="1.35.1", state=("PREPARE_FOR_SUBMISSION",) * 2)
        original = self.asc.answer

        def echoes(method, path, query, body):
            if method == "PATCH" and path == "/v1/appStoreReviewDetails/d135":
                return 409, {"errors": [{"code": "ENTITY_ERROR", "detail": json.dumps(body)}]}
            return original(method, path, query, body)

        self.asc.answer = echoes
        code, printed = self.run_modes("prepare")
        self.assertIn("409 ['ENTITY_ERROR']", str(code))
        self.assert_nothing_secret(printed, code)

    def test_a_failed_swap_restores_the_earlier_notes_and_sign_in(self):
        self.asc.fail("POST", "/v1/reviewSubmissions", 500)
        code, printed = self.run_modes("prepare")
        SwapTest.assert_resubmitted_as_it_was(self, code)
        self.assertEqual(self.asc.details["d135"]["notes"], "1.35.0 review notes")
        self.assertEqual(self.asc.details["d135"]["demoAccountPassword"], "old-pw")
        self.assertIn("restore App Review notes and sign-in: done", printed)
        self.assert_nothing_secret(printed, code)
        self.assertNotIn("old-pw", printed)


class Recorder(FakeApi):
    """FakeApi that also keeps every request's method, path and body."""

    def __init__(self, routes):
        super().__init__(routes)
        self.requests = []

    def __call__(self, request, timeout=None):
        body = json.loads(request.data) if request.data else None
        self.requests.append((request.get_method(), request.full_url.split("?")[0], body))
        return super().__call__(request, timeout)


class TestFlightTest(unittest.TestCase):
    BUILD = {"id": "b100", "attributes": {"version": "100", "processingState": "VALID"}}
    GROUP = {"id": "g1", "attributes": {"name": "Kapybara team", "isInternalGroup": True,
                                        "hasAccessToAllBuilds": False}}

    def setUp(self):
        self.patch(asc_submit, "token", lambda: "token")
        for name, value in (("VER", "1.36.0"), ("BUILD", "100")):
            self.addCleanup(os.environ.pop, name, None)
            os.environ[name] = value
        self.addCleanup(os.environ.pop, "WHAT_TO_TEST", None)
        os.environ.pop("WHAT_TO_TEST", None)

    def patch(self, owner, name, value):
        original = getattr(owner, name)
        setattr(owner, name, value)
        self.addCleanup(setattr, owner, name, original)

    def serve(self, *routes, build=None, group=None, localizations=(), groups_after=("g1",)):
        build = build or self.BUILD
        group = group or self.GROUP
        api = Recorder([
            *routes,
            ("/betaGroups?", (200, {"data": [group]})),
            ("/betaBuildLocalizations/", (200, {"data": {}})),
            (f"/builds/{build['id']}/betaBuildLocalizations", (200, {"data": list(localizations)})),
            ("/v1/betaBuildLocalizations", (201, {"data": {}})),
            ("/relationships/builds", (204, {})),
            (f"/builds/{build['id']}/betaGroups", (200, {"data": [{"id": g} for g in groups_after]})),
            ("/v1/builds?", (200, {"data": [build]})),
        ])
        self.patch(asc_submit.urllib.request, "urlopen", api)
        return api

    def what_to_test(self, text):
        handle = tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False, encoding="utf-8")
        handle.write(text)
        handle.close()
        self.addCleanup(os.unlink, handle.name)
        os.environ["WHAT_TO_TEST"] = handle.name

    def run_testflight(self):
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            asc_submit.testflight()
        return printed.getvalue()

    def writes(self, api):
        return [(method, path, body) for method, path, body in api.requests if method != "GET"]

    def assert_no_app_store_version(self, api):
        for _, path, _ in api.requests:
            self.assertNotIn("appStoreVersions", path)
            self.assertNotIn("reviewSubmissions", path)

    def test_adds_the_build_to_the_internal_group_and_touches_no_version(self):
        api = self.serve()
        printed = self.run_testflight()
        self.assertEqual(self.writes(api), [
            ("POST", asc_submit.API + "/v1/betaGroups/g1/relationships/builds",
             {"data": [{"type": "builds", "id": "b100"}]}),
        ])
        self.assert_no_app_store_version(api)
        self.assertIn("is on TestFlight for Kapybara team", printed)

    def test_what_to_test_is_created_or_updated_in_english(self):
        self.what_to_test("Calendars: connect Google and Outlook.\n")
        api = self.serve()
        self.run_testflight()
        self.assertEqual(self.writes(api)[0], ("POST", asc_submit.API + "/v1/betaBuildLocalizations", {"data": {
            "type": "betaBuildLocalizations",
            "attributes": {"locale": "en-US", "whatsNew": "Calendars: connect Google and Outlook."},
            "relationships": {"build": {"data": {"type": "builds", "id": "b100"}}},
        }}))

        api = self.serve(localizations=[{"id": "loc9", "attributes": {"locale": "en-US"}}])
        self.run_testflight()
        self.assertEqual(self.writes(api)[0], ("PATCH", asc_submit.API + "/v1/betaBuildLocalizations/loc9", {
            "data": {"type": "betaBuildLocalizations", "id": "loc9",
                     "attributes": {"whatsNew": "Calendars: connect Google and Outlook."}}}))
        self.assert_no_app_store_version(api)

    def test_a_group_that_gets_every_build_is_left_alone(self):
        group = {"id": "g1", "attributes": {**self.GROUP["attributes"], "hasAccessToAllBuilds": True}}
        api = self.serve(group=group)
        printed = self.run_testflight()
        self.assertEqual(self.writes(api), [])
        self.assertIn("gets every build already", printed)

    def test_a_build_not_yet_valid_writes_nothing(self):
        for state in ("PROCESSING", "INVALID"):
            with self.subTest(state=state):
                api = self.serve(build={"id": "b100", "attributes": {"version": "100", "processingState": state}})
                with self.assertRaises(SystemExit):
                    self.run_testflight()
                self.assertEqual(self.writes(api), [])

    def test_an_external_or_missing_group_writes_nothing(self):
        external = {"id": "g2", "attributes": {"name": "Kapybara team", "isInternalGroup": False}}
        api = self.serve(group=external)
        with self.assertRaises(SystemExit) as raised:
            self.run_testflight()
        self.assertIn("not an internal group", str(raised.exception.code))
        self.assertEqual(self.writes(api), [])

        other = {"id": "g3", "attributes": {"name": "Friends", "isInternalGroup": True}}
        api = self.serve(group=other)
        with self.assertRaises(SystemExit) as raised:
            self.run_testflight()
        self.assertIn("found 0", str(raised.exception.code))
        self.assertEqual(self.writes(api), [])

    def test_a_build_missing_from_the_group_after_adding_fails(self):
        self.serve(groups_after=())
        with self.assertRaises(SystemExit) as raised:
            self.run_testflight()
        self.assertIn("is not in Kapybara team", str(raised.exception.code))

    def test_an_empty_or_long_what_to_test_stops_before_any_request(self):
        for text in ("  \n", "x" * (asc_submit.WHATS_NEW_LIMIT + 1)):
            with self.subTest(length=len(text)):
                self.what_to_test(text)
                api = self.serve()
                with self.assertRaises(SystemExit):
                    self.run_testflight()
                self.assertEqual(api.requests, [])


class Platform(unittest.TestCase):
    """The Mac App Store's copy shares the listing, with versions of its own."""

    def load(self, value):
        import importlib
        env = {} if value is None else {"ASC_PLATFORM": value}
        with unittest.mock.patch.dict(os.environ, env):
            if value is None:
                os.environ.pop("ASC_PLATFORM", None)
            return importlib.reload(asc_submit)

    def tearDown(self):
        import importlib
        with unittest.mock.patch.dict(os.environ, {}):
            os.environ.pop("ASC_PLATFORM", None)
            importlib.reload(asc_submit)

    def test_the_iphone_by_default(self):
        self.assertEqual(self.load(None).PLATFORM, "IOS")

    def test_the_mac_asks_for_its_own_versions_and_builds(self):
        module = self.load("MAC_OS")
        self.assertEqual(module.PLATFORM, "MAC_OS")
        seen = []
        module.call = lambda method, path, body=None, **_: seen.append(path) or {"data": []}
        with unittest.mock.patch.dict(os.environ, {"VER": "1.40.0", "BUILD": "12"}):
            module.find_version()
            module.find_build()
        self.assertIn("filter[platform]=MAC_OS", seen[0])
        self.assertIn("filter[preReleaseVersion.platform]=MAC_OS", seen[1])

    def test_anything_else_is_refused(self):
        with self.assertRaises(SystemExit):
            self.load("TV_OS")

if __name__ == "__main__":
    unittest.main()
