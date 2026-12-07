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
                                  if data["version"] == parts[1]]}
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

    # the repository's art

    def test_art_of_the_wrong_size_or_with_alpha_is_refused(self):
        for size, colour_type, message in (((1290, 2796), 2, "is 1290x2796, not 1320x2868"),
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
        self.assertIn("8 screenshot(s) from iphone-6.9", out)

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
