import contextlib
import copy
import hashlib
import io
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import urllib.error
import urllib.parse
import urllib.request
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_listing
import talk_products
import upload_play

KEY_ID = "FAKEKEY7Q2"
ISSUER = "fake-issuer-4c1d-9e2a"
CLIENT_EMAIL = "talk-robot@fake-project.iam.gserviceaccount.com"
PRIVATE_KEY_ID = "fakeprivatekeyid0123456789"
GOOGLE_TOKEN = "ya29.fake-google-access-token"
APPLE_HOST = "api.appstoreconnect.apple.com"
PLAY_HOST = "androidpublisher.googleapis.com"
TOKEN_HOST = "oauth2.googleapis.com"
PLAY_PREFIX = f"/androidpublisher/v3/applications/{talk_products.BUNDLE}"

# $10 for 5 hours, a cent under, and the rupee price is the same figure: ₹100 for a dollar.
PRICES = {
    "talk_300": (999, 999), "talk_600": (1999, 1999), "talk_900": (2999, 2999), "talk_1200": (3999, 3999),
    "talk_1500": (4999, 4999), "talk_1800": (5999, 5999), "talk_2100": (6999, 6999), "talk_2400": (7999, 7999),
    "talk_2700": (8999, 8999), "talk_3000": (9999, 9999),
}
# The 18 half-hour lengths that are no longer sold: talk_30 to talk_570, less talk_300.
RETIRED = [minutes for minutes in range(30, 571, 30) if minutes != 300]
# talk_300 and talk_600 were first made at the half-hour prices: $14.99 / ₹1,499 and $29.99 / ₹2,999.
OLD_PRICES = {"talk_300": (1499, 1499), "talk_600": (2999, 2999)}
OLD_REVIEW_NOTE = ("Talk time with Kapy AI for Kapy Notes Pro. Sign in with the review account, which owns Pro. "
                   "It is added to the account and used after the month's included talk time.")
OLD_GOOGLE_DESCRIPTION = ("Talk time with Kapy AI in Kapy Notes Pro. Used after your monthly talk time, "
                          "and kept until you use it.")


class Reply:
    def __init__(self, body):
        self.body = json.dumps(body).encode() if body is not None else b""

    def read(self):
        return self.body

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


def http_error(url, code, body):
    return urllib.error.HTTPError(url, code, "error", {}, io.BytesIO(json.dumps(body).encode()))


class FakeApple:
    """App Store Connect as far as talk_products uses it, kept as plain state."""

    TERRITORIES = ["DEU", "GBR", "IND", "JPN", "USA"]
    CURRENCIES = {"DEU": "EUR", "GBR": "GBP", "IND": "INR", "JPN": "JPY", "USA": "USD"}

    def __init__(self):
        self.iaps = {"100": {"productId": f"{talk_products.BUNDLE}.storage_5gb", "name": "Storage 5 GB",
                             "inAppPurchaseType": "NON_CONSUMABLE", "reviewNote": "", "familySharable": False}}
        # The review state of each product; one that is not here is MISSING_METADATA, None has no state.
        self.states = {}
        self.deleted = []
        self.versions = {}
        self.localizations = {}
        self.schedules = {}
        self.availability = {}
        # Apple's own price in a territory for a USA point, where a test wants it different.
        self.own = {}
        self.missing = set()
        self.next_id = 500
        # App Review screenshots, iOS versions and review submissions. Existing
        # paths never touch these; an unexpected call still raises.
        self.screenshots = {}
        self.shot_of = {}
        self.app_versions = {}
        self.submissions = {}
        self.uploads = []
        self.bad_operations = False
        self.polls_before_complete = 0
        self.fail_poll = False

    def new_id(self):
        self.next_id += 1
        return str(self.next_id)

    def listed(self, key, value):
        state = self.states.get(key, "MISSING_METADATA")
        return {**value, **({"state": state} if state else {})}

    @staticmethod
    def point_id(iap_id, territory, amount):
        return f"pp-{iap_id}-{territory}-{amount}"

    def grid(self, territory):
        """Each territory's points as whole minor units: cents in the USA, rupees in India."""
        if territory == "USA":
            amounts = {item.cents for item in talk_products.PRODUCTS} | {99, 199, 999}
        else:
            amounts = {item.rupees for item in talk_products.PRODUCTS} | {99, 999, 1999}
        return sorted(amount for amount in amounts if (territory, amount) not in self.missing)

    @staticmethod
    def customer_price(territory, amount):
        return f"{amount / 100:.2f}" if territory == "USA" else f"{amount}.0"

    def own_price(self, territory, cents):
        """Apple's equalization of a USA point: here simply a fixed rate, or a test's override."""
        if (territory, cents) in self.own:
            return self.own[(territory, cents)]
        if territory == "IND":
            dollars, rest = divmod(cents, 100)
            return dollars * 100 + 49 if rest == 49 else (dollars + 1) * 100 - 1
        return {"DEU": cents, "GBR": cents * 8 // 10, "JPN": cents * 150 // 100}[territory]

    def handle(self, method, path, query, body):
        if method == "GET" and path == f"/v1/apps/{talk_products.APP}/inAppPurchasesV2":
            return {"data": [{"type": "inAppPurchases", "id": key, "attributes": self.listed(key, value)}
                             for key, value in self.iaps.items()], "links": {}}
        if method == "GET" and path == "/v1/territories":
            return {"data": [{"type": "territories", "id": code, "attributes": {"currency": self.CURRENCIES[code]}}
                             for code in self.TERRITORIES], "links": {}}
        found = re.fullmatch(r"/v2/inAppPurchases/(\w+)/pricePoints", path)
        if method == "GET" and found:
            [territory] = query.get("filter[territory]")
            assert territory in ("USA", "IND"), query
            return {"data": [{"type": "inAppPurchasePricePoints", "id": self.point_id(found[1], territory, amount),
                              "attributes": {"customerPrice": self.customer_price(territory, amount),
                                             "proceeds": "1.0"}}
                             for amount in self.grid(territory)], "links": {}}
        found = re.fullmatch(r"/v1/inAppPurchasePricePoints/pp-(\w+)-USA-(\d+)/equalizations", path)
        if method == "GET" and found:
            assert query.get("include") == ["territory"], query
            cents = int(found[2])
            return {"data": [{"type": "inAppPurchasePricePoints",
                              "id": f"pp-{found[1]}-{code}-{self.own_price(code, cents)}",
                              "attributes": {"customerPrice": str(self.own_price(code, cents))},
                              "relationships": {"territory": {"data": {"type": "territories", "id": code}}}}
                             for code in self.TERRITORIES if code != "USA"], "links": {}}
        if method == "POST" and path == "/v2/inAppPurchases":
            data = body["data"]
            assert data["relationships"]["app"]["data"] == {"type": "apps", "id": talk_products.APP}
            iap_id = self.new_id()
            self.iaps[iap_id] = dict(data["attributes"])
            return {"data": {"type": "inAppPurchases", "id": iap_id, "attributes": dict(data["attributes"])}}
        found = re.fullmatch(r"/v2/inAppPurchases/(\w+)", path)
        if method == "DELETE" and found:
            if found[1] not in self.iaps:
                return 404
            self.deleted.append(self.iaps.pop(found[1])["productId"])
            return None
        if method == "PATCH" and found:
            self.iaps[found[1]].update(body["data"]["attributes"])
            return {"data": {"type": "inAppPurchases", "id": found[1], "attributes": self.iaps[found[1]]}}
        found = re.fullmatch(r"/v2/inAppPurchases/(\w+)/versions", path)
        if method == "GET" and found:
            return {"data": [{"type": "inAppPurchaseVersions", "id": key,
                              "attributes": {"version": value["version"], "state": value["state"]}}
                             for key, value in self.versions.items() if value["iap"] == found[1]], "links": {}}
        if method == "POST" and path == "/v1/inAppPurchaseVersions":
            iap_id = body["data"]["relationships"]["inAppPurchase"]["data"]["id"]
            number = 1 + max([v["version"] for v in self.versions.values() if v["iap"] == iap_id], default=0)
            version_id = f"v{self.new_id()}"
            self.versions[version_id] = {"iap": iap_id, "version": number, "state": "PREPARE_FOR_SUBMISSION"}
            return {"data": {"type": "inAppPurchaseVersions", "id": version_id,
                             "attributes": {"version": number, "state": "PREPARE_FOR_SUBMISSION"}}}
        found = re.fullmatch(r"/v1/inAppPurchaseVersions/(\w+)/localizations", path)
        if method == "GET" and found:
            return {"data": [{"type": "inAppPurchaseLocalizations", "id": key,
                              "attributes": {k: v for k, v in value.items() if k != "version"}}
                             for key, value in self.localizations.items() if value["version"] == found[1]],
                    "links": {}}
        if method == "POST" and path == "/v2/inAppPurchaseLocalizations":
            version_id = body["data"]["relationships"]["version"]["data"]["id"]
            assert self.versions[version_id]["state"] == "PREPARE_FOR_SUBMISSION"
            localization_id = f"l{self.new_id()}"
            self.localizations[localization_id] = {"version": version_id, **body["data"]["attributes"]}
            return {"data": {"type": "inAppPurchaseLocalizations", "id": localization_id}}
        found = re.fullmatch(r"/v2/inAppPurchaseLocalizations/(\w+)", path)
        if method == "PATCH" and found:
            self.localizations[found[1]].update(body["data"]["attributes"])
            return {"data": {"type": "inAppPurchaseLocalizations", "id": found[1]}}
        found = re.fullmatch(r"/v2/inAppPurchases/(\w+)/iapPriceSchedule", path)
        if method == "GET" and found:
            if found[1] not in self.schedules:
                return 404
            return {"data": {"type": "inAppPurchasePriceSchedules", "id": found[1]}}
        found = re.fullmatch(r"/v1/inAppPurchasePriceSchedules/(\w+)/baseTerritory", path)
        if method == "GET" and found:
            return {"data": {"type": "territories", "id": self.schedules[found[1]]["base"]}}
        found = re.fullmatch(r"/v1/inAppPurchasePriceSchedules/(\w+)/manualPrices", path)
        if method == "GET" and found:
            [territory] = query.get("filter[territory]")
            assert query.get("include") == ["inAppPurchasePricePoint"], query
            point = self.schedules[found[1]]["points"].get(territory)
            if point is None:
                return {"data": [], "included": []}
            amount = int(point.rsplit("-", 1)[1])
            return {"data": [{"type": "inAppPurchasePrices", "id": f"price-{territory}", "attributes": {"startDate": None},
                              "relationships": {"inAppPurchasePricePoint": {
                                  "data": {"type": "inAppPurchasePricePoints", "id": point}}}}],
                    "included": [{"type": "inAppPurchasePricePoints", "id": point,
                                  "attributes": {"customerPrice": self.customer_price(territory, amount)}}]}
        if method == "POST" and path == "/v1/inAppPurchasePriceSchedules":
            relationships = body["data"]["relationships"]
            iap_id = relationships["inAppPurchase"]["data"]["id"]
            prices = body["included"]
            assert relationships["manualPrices"]["data"] == [{"type": "inAppPurchasePrices", "id": price["id"]}
                                                             for price in prices]
            points = {}
            for price in prices:
                assert price["relationships"]["inAppPurchaseV2"]["data"]["id"] == iap_id
                point = price["relationships"]["inAppPurchasePricePoint"]["data"]["id"]
                assert point.startswith(f"pp-{iap_id}-"), "a price point from another product's grid"
                points[point.split("-")[2]] = point
            self.schedules[iap_id] = {"base": relationships["baseTerritory"]["data"]["id"], "points": points}
            return {"data": {"type": "inAppPurchasePriceSchedules", "id": iap_id}}
        found = re.fullmatch(r"/v2/inAppPurchases/(\w+)/inAppPurchaseAvailability", path)
        if method == "GET" and found:
            if found[1] not in self.availability:
                return 404
            return {"data": {"type": "inAppPurchaseAvailabilities", "id": found[1],
                             "attributes": {"availableInNewTerritories": self.availability[found[1]]["new"]}}}
        found = re.fullmatch(r"/v1/inAppPurchaseAvailabilities/(\w+)/availableTerritories", path)
        if method == "GET" and found:
            return {"data": [{"type": "territories", "id": code}
                             for code in self.availability[found[1]]["territories"]], "links": {}}
        if method == "POST" and path == "/v1/inAppPurchaseAvailabilities":
            data = body["data"]
            iap_id = data["relationships"]["inAppPurchase"]["data"]["id"]
            self.availability[iap_id] = {
                "new": data["attributes"]["availableInNewTerritories"],
                "territories": [t["id"] for t in data["relationships"]["availableTerritories"]["data"]],
            }
            return {"data": {"type": "inAppPurchaseAvailabilities", "id": iap_id}}
        extra = self.extra(method, path, query, body)
        if extra is not self._UNHANDLED:
            return extra
        raise AssertionError(f"unexpected App Store Connect call {method} {path}")

    _UNHANDLED = object()

    def shot_resource(self, shot_id):
        shot = self.screenshots[shot_id]
        return {"type": "inAppPurchaseAppStoreReviewScreenshots", "id": shot_id, "attributes": {
            "fileName": shot["fileName"], "fileSize": shot["fileSize"],
            "sourceFileChecksum": shot.get("checksum"),
            "assetDeliveryState": {"state": shot["state"]},
            "uploadOperations": shot.get("operations") or [],
        }}

    def operations_for(self, shot_id, size):
        token = "upload-secret-token"
        if self.bad_operations or size < 2:
            length = 1 if self.bad_operations else size
            return [{"method": "PUT", "offset": 0, "length": length,
                     "url": f"https://upload.example.test/{shot_id}?offset=0&sig={token}",
                     "requestHeaders": [{"name": "Authorization", "value": "Bearer should-be-stripped"}]}]
        mid = size // 2
        return [{"method": "PUT", "offset": offset, "length": length,
                 "url": f"https://upload.example.test/{shot_id}?offset={offset}&sig={token}",
                 "requestHeaders": [{"name": "Authorization", "value": "Bearer should-be-stripped"},
                                    {"name": "Content-Type", "value": "application/octet-stream"}]}
                for offset, length in ((0, mid), (mid, size - mid))]

    def note_upload(self, shot_id, offset, data):
        self.uploads.append((shot_id, offset, data))
        self.screenshots[shot_id]["parts"][offset] = data

    def advance(self, shot):
        """A poll sees UPLOAD_COMPLETE, then COMPLETE, unless the test wants a wait or a failure."""
        if shot["state"] not in ("UPLOAD_COMPLETE", "PROCESSING"):
            return
        if shot.get("seen", 0) < self.polls_before_complete:
            shot["seen"] = shot.get("seen", 0) + 1
            return
        shot["state"] = "FAILED" if self.fail_poll else "COMPLETE"

    def extra(self, method, path, query, body):
        found = re.fullmatch(r"/v2/inAppPurchases/(\w+)/appStoreReviewScreenshot", path)
        if method == "GET" and found:
            shot_id = self.shot_of.get(found[1])
            # A missing to-one relationship is {"data": null}, not a 404.
            return {"data": None} if shot_id is None else {"data": self.shot_resource(shot_id)}
        found = re.fullmatch(r"/v1/inAppPurchaseAppStoreReviewScreenshots/(\w+)", path)
        if method == "GET" and found:
            self.advance(self.screenshots[found[1]])
            return {"data": self.shot_resource(found[1])}
        if method == "DELETE" and found:
            shot = self.screenshots.pop(found[1])
            if self.shot_of.get(shot["iap"]) == found[1]:
                del self.shot_of[shot["iap"]]
            return None
        if method == "PATCH" and found:
            assert body["data"]["attributes"]["uploaded"] is True
            checksum = body["data"]["attributes"]["sourceFileChecksum"]
            shot = self.screenshots[found[1]]
            joined = b"".join(shot["parts"][offset] for offset in sorted(shot["parts"]))
            assert hashlib.md5(joined).hexdigest() == checksum
            assert len(joined) == shot["fileSize"]
            shot["checksum"] = checksum
            shot["state"] = "UPLOAD_COMPLETE"
            shot["seen"] = 0
            shot["operations"] = []
            return {"data": self.shot_resource(found[1])}
        if method == "POST" and path == "/v1/inAppPurchaseAppStoreReviewScreenshots":
            data = body["data"]
            assert data["type"] == "inAppPurchaseAppStoreReviewScreenshots"
            related = data["relationships"]["inAppPurchaseV2"]["data"]
            assert related["type"] == "inAppPurchases"
            shot_id = f"shot{self.new_id()}"
            size = data["attributes"]["fileSize"]
            self.screenshots[shot_id] = {
                "iap": related["id"], "fileName": data["attributes"]["fileName"], "fileSize": size,
                "state": "AWAITING_UPLOAD", "checksum": None, "parts": {},
                "operations": self.operations_for(shot_id, size),
            }
            self.shot_of[related["id"]] = shot_id
            return {"data": self.shot_resource(shot_id)}
        if method == "GET" and path == f"/v1/apps/{talk_products.APP}/appStoreVersions":
            assert query.get("filter[platform]") == ["IOS"], query
            return {"data": [{"type": "appStoreVersions", "id": key, "attributes": {
                "versionString": value["versionString"], "platform": "IOS",
                "appStoreState": value["state"], "appVersionState": value["state"],
            }} for key, value in self.app_versions.items()], "links": {}}
        found = re.fullmatch(r"/v1/appStoreVersions/(\w+)/build", path)
        if method == "GET" and found:
            build = self.app_versions[found[1]].get("build")
            return {"data": None} if not build else {"data": {"type": "builds", "id": build}}
        if method == "GET" and path == "/v1/reviewSubmissions":
            assert query.get("filter[platform]") == ["IOS"] and query.get("filter[app]") == [talk_products.APP]
            states = set(query.get("filter[state]", [""])[0].split(","))
            return {"data": [{"type": "reviewSubmissions", "id": key,
                              "attributes": {"state": value["state"], "platform": "IOS"}}
                             for key, value in self.submissions.items() if value["state"] in states], "links": {}}
        found = re.fullmatch(r"/v1/reviewSubmissions/(\w+)/items", path)
        if method == "GET" and found:
            assert query.get("include") == ["appStoreVersion"], query
            data = []
            for number, item in enumerate(self.submissions[found[1]]["items"]):
                relationships = {}
                if item.get("appStoreVersion"):
                    relationships["appStoreVersion"] = {"data": {"type": "appStoreVersions",
                                                                 "id": item["appStoreVersion"]}}
                elif item.get("inAppPurchaseVersion"):
                    relationships["inAppPurchaseVersion"] = {"data": {"type": "inAppPurchaseVersions",
                                                                      "id": item["inAppPurchaseVersion"]}}
                data.append({"type": "reviewSubmissionItems", "id": f"item-{found[1]}-{number}",
                             "relationships": relationships})
            return {"data": data, "links": {}}
        if method == "POST" and path == "/v1/reviewSubmissions":
            assert body["data"]["attributes"] == {"platform": "IOS"}
            assert body["data"]["relationships"]["app"]["data"] == {"type": "apps", "id": talk_products.APP}
            submission_id = f"sub{self.new_id()}"
            self.submissions[submission_id] = {"state": "READY_FOR_REVIEW", "items": []}
            return {"data": {"type": "reviewSubmissions", "id": submission_id,
                             "attributes": {"state": "READY_FOR_REVIEW", "platform": "IOS"}}}
        if method == "POST" and path == "/v1/reviewSubmissionItems":
            relationships = body["data"]["relationships"]
            submission_id = relationships["reviewSubmission"]["data"]["id"]
            assert relationships["reviewSubmission"]["data"]["type"] == "reviewSubmissions"
            item = {}
            if "appStoreVersion" in relationships:
                assert relationships["appStoreVersion"]["data"]["type"] == "appStoreVersions"
                item["appStoreVersion"] = relationships["appStoreVersion"]["data"]["id"]
            else:
                assert relationships["inAppPurchaseVersion"]["data"]["type"] == "inAppPurchaseVersions"
                item["inAppPurchaseVersion"] = relationships["inAppPurchaseVersion"]["data"]["id"]
            self.submissions[submission_id]["items"].append(item)
            return {"data": {"type": "reviewSubmissionItems", "id": f"item{self.new_id()}"}}
        found = re.fullmatch(r"/v1/reviewSubmissions/(\w+)", path)
        if method == "PATCH" and found:
            assert body["data"]["attributes"] == {"submitted": True}
            assert body["data"]["id"] == found[1]
            self.submissions[found[1]]["state"] = "WAITING_FOR_REVIEW"
            return {"data": {"type": "reviewSubmissions", "id": found[1],
                             "attributes": {"state": "WAITING_FOR_REVIEW"}}}
        return self._UNHANDLED


class FakePlay:
    """The Android Publisher one-time products API as far as talk_products uses it."""

    def __init__(self):
        self.products = {}
        self.deleted = []

    def handle(self, method, path, query, body):
        assert path.startswith(PLAY_PREFIX), path
        path = path[len(PLAY_PREFIX):]
        found = re.fullmatch(r"/oneTimeProducts/([\w.]+)", path)
        if method == "GET" and found:
            return copy.deepcopy(self.products[found[1]]) if found[1] in self.products else 404
        if method == "DELETE" and found:
            if found[1] not in self.products:
                return 404
            del self.products[found[1]]
            self.deleted.append(found[1])
            return {}
        if method == "POST" and path == "/pricing:convertRegionPrices":
            assert body["price"]["currencyCode"] == "USD"
            return {
                "convertedRegionPrices": {
                    "US": {"regionCode": "US", "price": body["price"]},
                    "IN": {"regionCode": "IN", "price": {"currencyCode": "INR", "units": "130", "nanos": 0}},
                    "GB": {"regionCode": "GB", "price": {"currencyCode": "GBP", "units": "1", "nanos": 290000000}},
                    "JP": {"regionCode": "JP", "price": {"currencyCode": "JPY", "units": "230", "nanos": 0}},
                },
                "convertedOtherRegionsPrice": {"usdPrice": body["price"],
                                               "eurPrice": {"currencyCode": "EUR", "units": "1", "nanos": 390000000}},
                "regionVersion": {"version": "2025/03"},
            }
        found = re.fullmatch(r"/onetimeproducts/([\w.]+)", path)
        if method == "PATCH" and found:
            assert query["regionsVersion.version"] == ["2025/03"], query
            assert query["allowMissing"] == ["true"] and query["updateMask"] == ["listings,purchaseOptions"]
            assert body["productId"] == found[1] and body["packageName"] == talk_products.BUNDLE
            stored = copy.deepcopy(body)
            states = {o["purchaseOptionId"]: o.get("state") for o in
                      self.products.get(found[1], {}).get("purchaseOptions", [])}
            for option in stored["purchaseOptions"]:
                option["state"] = states.get(option["purchaseOptionId"]) or "DRAFT"
            stored["regionsVersion"] = {"version": "2025/03"}
            self.products[found[1]] = stored
            return copy.deepcopy(stored)
        found = re.fullmatch(r"/oneTimeProducts/([\w.]+)/purchaseOptions:batchUpdateStates", path)
        if method == "POST" and found:
            [request] = body["requests"]
            activate = request["activatePurchaseOptionRequest"]
            assert activate == {"packageName": talk_products.BUNDLE, "productId": found[1],
                                "purchaseOptionId": "buy"}, activate
            for option in self.products[found[1]]["purchaseOptions"]:
                if option["purchaseOptionId"] == "buy":
                    option["state"] = "ACTIVE"
            return {"oneTimeProducts": [copy.deepcopy(self.products[found[1]])]}
        raise AssertionError(f"unexpected Play call {method} {path}")


class Case(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.mkdtemp()
        cls.p8 = os.path.join(cls.folder, "AuthKey.p8")
        subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                        "-out", cls.p8], check=True, capture_output=True)
        rsa = os.path.join(cls.folder, "rsa.pem")
        subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048",
                        "-out", rsa], check=True, capture_output=True)
        with open(rsa) as handle:
            cls.private_key = handle.read()
        cls.account = os.path.join(cls.folder, "play-service-account.json")
        with open(cls.account, "w") as handle:
            json.dump({"type": "service_account", "client_email": CLIENT_EMAIL, "private_key": cls.private_key,
                       "private_key_id": PRIVATE_KEY_ID, "token_uri": upload_play.TOKEN_URL}, handle)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.folder)

    def setUp(self):
        self.apple = FakeApple()
        self.play = FakePlay()
        self.calls = []
        self.apple_tokens = set()
        self.refuse = {}
        self.token_refused = False
        for name, value in (("ASC_KEY_ID", KEY_ID), ("ASC_ISSUER_ID", ISSUER), ("ASC_KEY_PATH", self.p8)):
            self.addCleanup(os.environ.pop, name, None)
            os.environ[name] = value
        self.patch(urllib.request, "urlopen", self.urlopen)
        self.patch(upload_play, "CREDENTIALS", self.account)
        self.patch(asc_listing, "_token", None)
        self.patch(talk_products, "_play_token", None)

    def patch(self, owner, name, value):
        old = getattr(owner, name)
        setattr(owner, name, value)
        self.addCleanup(setattr, owner, name, old)

    def urlopen(self, request, timeout=None):
        url = request.full_url
        parts = urllib.parse.urlsplit(url)
        method = request.get_method()
        if parts.netloc == "upload.example.test":
            # The upload URL can carry a signature, and it is not an API call.
            self.assertIsNone(request.get_header("Authorization"))
            query = urllib.parse.parse_qs(parts.query)
            self.apple.note_upload(parts.path.strip("/"), int(query["offset"][0]), request.data or b"")
            return Reply(None)
        if parts.netloc == TOKEN_HOST:
            if self.token_refused:
                raise http_error(url, 400, {"error": "invalid_grant", "error_description":
                                            f"account {CLIENT_EMAIL} key {PRIVATE_KEY_ID} is disabled"})
            return Reply({"access_token": GOOGLE_TOKEN, "expires_in": 3599})
        query = urllib.parse.parse_qs(parts.query)
        body = json.loads(request.data) if request.data else None
        self.calls.append((parts.netloc, method, parts.path))
        authorization = request.get_header("Authorization")
        if parts.netloc == APPLE_HOST:
            self.assertRegex(authorization, r"^Bearer [\w-]+\.[\w-]+\.[\w-]+$")
            self.apple_tokens.add(authorization.split()[1])
            store = self.apple
        else:
            self.assertEqual(parts.netloc, PLAY_HOST)
            self.assertEqual(authorization, f"Bearer {GOOGLE_TOKEN}")
            store = self.play
        if (method, parts.path) in self.refuse:
            code, error = self.refuse[(method, parts.path)]
            raise http_error(url, code, error)
        answer = store.handle(method, parts.path, query, body)
        if answer == 404:
            raise http_error(url, 404, {"errors": [{"status": "404", "code": "NOT_FOUND", "title": "Not found"}]})
        return Reply(answer)

    def run_script(self, *args):
        out, err = io.StringIO(), io.StringIO()
        code = 0
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                talk_products.main(list(args))
            except SystemExit as stop:
                code = stop.code
                if isinstance(code, str):
                    err.write(code + "\n")
                    code = 1
        return code, out.getvalue() + err.getvalue()

    def writes(self, host):
        return [(method, path) for netloc, method, path in self.calls if netloc == host and method != "GET"]

    def apple_id(self, sku):
        [key] = [key for key, value in self.apple.iaps.items() if value["productId"].endswith("." + sku)]
        return key

    def seed_apple(self, minutes, state="MISSING_METADATA"):
        key = self.apple.new_id()
        self.apple.iaps[key] = {"productId": f"{talk_products.BUNDLE}.talk_{minutes}", "name": f"Talk time {minutes}",
                                "inAppPurchaseType": "CONSUMABLE", "reviewNote": "", "familySharable": False}
        self.apple.states[key] = state
        return key

    def seed_apple_retired(self, state="MISSING_METADATA"):
        return {minutes: self.seed_apple(minutes, state) for minutes in RETIRED}

    def seed_play(self, minutes, state="DRAFT"):
        product_id = f"{talk_products.BUNDLE}.talk_{minutes}"
        self.play.products[product_id] = {
            "packageName": talk_products.BUNDLE, "productId": product_id,
            "listings": [{"languageCode": "en-US", "title": f"Talk time {minutes}", "description": "Old."}],
            "purchaseOptions": [{"purchaseOptionId": "buy", "state": state}]}
        return product_id

    def seed_play_retired(self, state="DRAFT"):
        return {minutes: self.seed_play(minutes, state) for minutes in RETIRED}


class ProductsTest(Case):
    def test_ten_lengths_in_five_hour_steps(self):
        self.assertEqual(talk_products.MINUTES, tuple(range(300, 3001, 300)))
        self.assertEqual([item.sku for item in talk_products.PRODUCTS],
                         [f"talk_{minutes}" for minutes in range(300, 3001, 300)])
        self.assertEqual(len(talk_products.PRODUCTS), 10)
        self.assertEqual(talk_products.PRODUCTS[0].id, "com.kapybara.kapynotes.talk_300")
        self.assertEqual(talk_products.PRODUCTS[-1].id, "com.kapybara.kapynotes.talk_3000")
        names = {item.sku: item.name for item in talk_products.PRODUCTS}
        self.assertEqual(names["talk_300"], "5 h of talk time")
        self.assertEqual(names["talk_600"], "10 h of talk time")
        self.assertEqual(names["talk_1500"], "25 h of talk time")
        self.assertEqual(names["talk_3000"], "50 h of talk time")
        self.assertEqual(talk_products.select("talk_900")[0].reference, "Talk time 15 h")

    def test_ten_dollars_for_five_hours_less_a_cent(self):
        self.assertEqual(talk_products.HOUR_CENTS, 200)
        prices = {item.sku: (item.cents, item.rupees) for item in talk_products.PRODUCTS}
        self.assertEqual(prices["talk_300"], (999, 999))
        self.assertEqual(prices["talk_1200"], (3999, 3999))
        self.assertEqual(prices["talk_3000"], (9999, 9999))
        self.assertEqual(prices, PRICES)

    def test_india_is_two_hundred_rupees_an_hour_less_one(self):
        self.assertEqual(talk_products.HOUR_RUPEES, 200)
        self.assertEqual(talk_products.india_rupees(300), 999)
        self.assertEqual(talk_products.india_rupees(600), 1999)
        self.assertEqual(talk_products.india_rupees(1500), 4999)
        self.assertEqual(talk_products.india_rupees(3000), 9999)
        rupees = [item.rupees for item in talk_products.PRODUCTS]
        self.assertEqual(rupees, sorted(set(rupees)), "two lengths at one price")
        self.assertEqual(talk_products.rupees_text(9999), "₹9,999")
        self.assertEqual(talk_products.rupees_text(999), "₹999")

    def test_copy_fits_the_stores(self):
        talk_products.check_copy()
        self.assertLessEqual(max(len(item.name) for item in talk_products.PRODUCTS), 30)
        self.assertLessEqual(max(len(item.reference) for item in talk_products.PRODUCTS), 64)
        self.assertLessEqual(max(len(item.name) for item in talk_products.PRODUCTS), talk_products.LIMITS["google title"])
        self.assertLessEqual(len(talk_products.APPLE_DESCRIPTION), 45)
        self.assertLessEqual(len(talk_products.REVIEW_NOTE), 4000)
        self.assertLessEqual(len(talk_products.GOOGLE_DESCRIPTION), 200)

    def test_no_word_says_month(self):
        texts = [talk_products.APPLE_DESCRIPTION, talk_products.GOOGLE_DESCRIPTION, talk_products.REVIEW_NOTE]
        for item in talk_products.PRODUCTS:
            texts += [item.name, item.reference]
        for text in texts:
            self.assertNotRegex(text.lower(), r"month", text)
        self.assertEqual(talk_products.GOOGLE_DESCRIPTION,
                         "Talk time with Kapy AI in Kapy Notes Pro. Added to the talk time you have, "
                         "and kept until you use it.")
        self.assertTrue(talk_products.REVIEW_NOTE.endswith(
            "It is added to the account's talk time, which is kept until it is used."))
        self.assertEqual(talk_products.APPLE_DESCRIPTION, "Talk with Kapy. Kept until you use it.")
        here = os.path.dirname(os.path.abspath(__file__))
        for path in (os.path.join(here, "talk_products.py"),
                     os.path.join(here, "..", ".github", "workflows", "store-products.yml")):
            with open(path, encoding="utf-8") as handle:
                self.assertNotRegex(handle.read().lower(), r"\bmonth|a month", path)

    def test_plan_prints_every_length_offline(self):
        code, log = self.run_script("plan")
        self.assertEqual(code, 0)
        self.assertEqual(self.calls, [])
        rows = [line for line in log.splitlines() if line.startswith("talk_")]
        self.assertEqual(rows, [
            "talk_300  com.kapybara.kapynotes.talk_300  5 h of talk time           $9.99  ₹999",
            "talk_600  com.kapybara.kapynotes.talk_600  10 h of talk time         $19.99  ₹1,999",
            "talk_900  com.kapybara.kapynotes.talk_900  15 h of talk time         $29.99  ₹2,999",
            "talk_1200 com.kapybara.kapynotes.talk_1200 20 h of talk time         $39.99  ₹3,999",
            "talk_1500 com.kapybara.kapynotes.talk_1500 25 h of talk time         $49.99  ₹4,999",
            "talk_1800 com.kapybara.kapynotes.talk_1800 30 h of talk time         $59.99  ₹5,999",
            "talk_2100 com.kapybara.kapynotes.talk_2100 35 h of talk time         $69.99  ₹6,999",
            "talk_2400 com.kapybara.kapynotes.talk_2400 40 h of talk time         $79.99  ₹7,999",
            "talk_2700 com.kapybara.kapynotes.talk_2700 45 h of talk time         $89.99  ₹8,999",
            "talk_3000 com.kapybara.kapynotes.talk_3000 50 h of talk time         $99.99  ₹9,999",
        ])

    def test_only_picks_one_length(self):
        self.assertEqual([item.sku for item in talk_products.select("talk_300")], ["talk_300"])
        self.assertEqual(len(talk_products.select(None)), 10)
        code, log = self.run_script("plan", "--only", "talk_3000")
        self.assertEqual(code, 0)
        self.assertEqual([line.split()[0] for line in log.splitlines() if line.startswith("talk_")], ["talk_3000"])

    def test_only_refuses_anything_else(self):
        for bad in ("talk_30", "talk_150", "talk_450", "talk_0", "talk_3300", "talk_0300", "300", "TALK_300",
                    "talk_300 "):
            code, log = self.run_script("plan", "--only", bad)
            self.assertEqual(code, 1, bad)
            self.assertIn("--only takes one of talk_300, talk_600, ... talk_3000 (5-hour steps)", log)

    def test_the_workflow_takes_the_same_lengths(self):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".github", "workflows",
                            "store-products.yml")
        with open(path, encoding="utf-8") as handle:
            workflow = handle.read()
        check = re.search(r'if ! \[\[ "\$ONLY" =~ (\S+) \]\] \|\| \(\( (.+?) \)\); then', workflow)
        self.assertTrue(check, "the only input check")
        pattern, arithmetic = check[1], check[2]
        for minutes in range(0, 3601, 30):
            wanted = minutes in talk_products.MINUTES
            bounds = re.fullmatch(r"minutes < (\d+) \|\| minutes > (\d+) \|\| minutes % (\d+) != 0", arithmetic)
            low, high, step = (int(part) for part in bounds.groups())
            refused = not re.fullmatch(pattern.replace("[[:digit:]]", r"\d"), f"talk_{minutes}") or \
                minutes < low or minutes > high or minutes % step != 0
            self.assertEqual(not refused, wanted, minutes)
        self.assertIn("only must be talk_300 to talk_3000 in 5-hour steps, or empty for all ten", workflow)
        self.assertIn("(talk_300 to talk_3000 in 5-hour steps); empty for all ten", workflow)
        self.assertNotIn("all 20", workflow)
        self.assertNotIn("talk_600 in half-hour", workflow)

    def test_the_workflow_screenshots_and_sends_only_when_asked(self):
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".github", "workflows",
                            "store-products.yml")
        with open(path, encoding="utf-8") as handle:
            workflow = handle.read()
        self.assertIn("refs/heads/release/*", workflow)
        self.assertIn("environment: store-release", workflow)
        self.assertRegex(workflow, r"dry_run:\n        description:.*\n        type: boolean\n        default: true")
        for store in ("screenshot", "review"):
            self.assertIn(f"          - {store}\n", workflow)
        self.assertIn("send must be empty or exactly yes", workflow)
        self.assertIn("send is for review only", workflow)
        self.assertIn("version is for review only", workflow)
        self.assertIn("review takes neither only nor activate", workflow)
        self.assertIn("screenshot takes neither activate nor send", workflow)
        self.assertIn("file is for screenshot only", workflow)
        self.assertIn("file must be a PNG or JPEG under packaging/store-assets/, with no ..", workflow)
        self.assertIn("default: packaging/store-assets/talk-time-review.png", workflow)
        self.assertIn('python3 packaging/talk_products.py screenshot "$FILE"', workflow)
        self.assertIn("python3 packaging/talk_products.py review", workflow)
        self.assertIn("This is the submit. Do not also run store-release's iOS", workflow)
        self.assertIn("submit, which would send the version on its own.", workflow)
        self.assertIn("inputs.store == 'screenshot'", workflow)
        self.assertIn("inputs.store == 'review'", workflow)


class AppleTest(Case):
    def test_dry_run_reads_and_writes_nothing(self):
        code, log = self.run_script("apple", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertIn('would create the consumable "Talk time 5 h"', log)
        self.assertIn("would set the price to US$9.99 and ₹999 in India, base territory USA", log)
        self.assertIn("would make it available in all 5 territories and in new ones", log)
        self.assertIn("  talk_300    US$9.99    ₹999  (Apple's own ₹999)", log)
        self.assertIn("  talk_900   US$29.99  ₹2,999  (Apple's own ₹2,999)", log)
        self.assertIn("  talk_3000  US$99.99  ₹9,999  (Apple's own ₹9,999)", log)
        self.assertIn("in 0 of 4 territories (India is set by hand and left out)", log)
        self.assertIn("Dry run: nothing was written.", log)

    def test_apply_creates_in_order_then_changes_nothing(self):
        code, log = self.run_script("apple", "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [
            ("POST", "/v2/inAppPurchases"),
            ("POST", "/v1/inAppPurchaseVersions"),
            ("POST", "/v2/inAppPurchaseLocalizations"),
            ("POST", "/v1/inAppPurchasePriceSchedules"),
            ("POST", "/v1/inAppPurchaseAvailabilities"),
        ])
        iap_id = self.apple_id("talk_300")
        self.assertEqual(self.apple.iaps[iap_id], {
            "name": "Talk time 5 h", "productId": "com.kapybara.kapynotes.talk_300",
            "inAppPurchaseType": "CONSUMABLE", "familySharable": False, "reviewNote": talk_products.REVIEW_NOTE})
        [localization] = self.apple.localizations.values()
        self.assertEqual((localization["locale"], localization["name"], localization["description"]),
                         ("en-US", "5 h of talk time", "Talk with Kapy. Kept until you use it."))
        self.assertEqual(self.apple.schedules[iap_id], {"base": "USA", "points": {
            "USA": f"pp-{iap_id}-USA-999", "IND": f"pp-{iap_id}-IND-999"}})
        self.assertEqual(self.apple.availability[iap_id], {"new": True, "territories": FakeApple.TERRITORIES})
        self.assertIn("App Review screenshot", log)
        self.assertNotIn("reprice", log.lower())

        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertIn("  already there", log)
        self.assertIn("1 of 1 already there", log)

    def test_all_ten_then_a_second_run_writes_nothing(self):
        code, log = self.run_script("apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(len(self.writes(APPLE_HOST)), 50)
        self.calls.clear()
        code, log = self.run_script("apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertEqual(log.count("  already there"), 10)

    def make_old_priced(self):
        """talk_300 and talk_600 as they are in the store: the half-hour prices, the old review note."""
        self.run_script("apple", "--only", "talk_300")
        self.run_script("apple", "--only", "talk_600")
        for sku, (cents, rupees) in OLD_PRICES.items():
            iap_id = self.apple_id(sku)
            self.apple.iaps[iap_id]["reviewNote"] = OLD_REVIEW_NOTE
            self.apple.schedules[iap_id]["points"] = {"USA": f"pp-{iap_id}-USA-{cents}",
                                                      "IND": f"pp-{iap_id}-IND-{rupees}"}
        self.calls.clear()

    def test_an_existing_product_at_the_old_price_is_repriced_and_reported(self):
        self.make_old_priced()
        code, log = self.run_script("apple", "--only", "talk_300", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertIn("would reprice from US$14.99 and ₹1,499 to US$9.99 and ₹999", log)
        self.assertIn("Would reprice 1: talk_300", log)
        self.assertIn("0 of 1 already there", log)

        self.calls.clear()
        code, log = self.run_script("apple")
        self.assertEqual(code, 0, log)
        ids = {sku: self.apple_id(sku) for sku in OLD_PRICES}
        self.assertEqual(sorted(self.writes(APPLE_HOST)[:4]), sorted([
            ("PATCH", f"/v2/inAppPurchases/{ids['talk_300']}"),
            ("PATCH", f"/v2/inAppPurchases/{ids['talk_600']}"),
            ("POST", "/v1/inAppPurchasePriceSchedules"),
            ("POST", "/v1/inAppPurchasePriceSchedules"),
        ]))
        self.assertIn("reprice from US$14.99 and ₹1,499 to US$9.99 and ₹999", log)
        self.assertIn("reprice from US$29.99 and ₹2,999 to US$19.99 and ₹1,999", log)
        self.assertIn("Repriced 2: talk_300, talk_600", log)
        self.assertEqual(self.apple.schedules[ids["talk_300"]], {"base": "USA", "points": {
            "USA": f"pp-{ids['talk_300']}-USA-999", "IND": f"pp-{ids['talk_300']}-IND-999"}})
        self.assertEqual(self.apple.schedules[ids["talk_600"]], {"base": "USA", "points": {
            "USA": f"pp-{ids['talk_600']}-USA-1999", "IND": f"pp-{ids['talk_600']}-IND-1999"}})
        self.assertEqual(self.apple.iaps[ids["talk_300"]]["reviewNote"], talk_products.REVIEW_NOTE)
        self.assertIn("0 of 10 already there", log)

        self.calls.clear()
        code, log = self.run_script("apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertIn("  already there", log)
        self.assertIn("10 of 10 already there", log)
        self.assertNotIn("Repriced", log)

    def test_only_what_differs_is_written(self):
        self.run_script("apple", "--only", "talk_1200")
        [localization_id] = self.apple.localizations
        self.apple.localizations[localization_id]["name"] = "2 hours"
        iap_id = self.apple_id("talk_1200")
        self.apple.iaps[iap_id]["reviewNote"] = "old note"
        self.apple.schedules[iap_id]["points"]["USA"] = f"pp-{iap_id}-USA-999"
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_1200")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [
            ("PATCH", f"/v2/inAppPurchases/{iap_id}"),
            ("PATCH", f"/v2/inAppPurchaseLocalizations/{localization_id}"),
            ("POST", "/v1/inAppPurchasePriceSchedules"),
        ])
        self.assertEqual(self.apple.localizations[localization_id]["name"], "20 h of talk time")
        self.assertEqual(self.apple.schedules[iap_id]["points"], {"USA": f"pp-{iap_id}-USA-3999",
                                                                  "IND": f"pp-{iap_id}-IND-3999"})

    def test_a_wrong_or_missing_india_price_is_put_right(self):
        for spoil in ("wrong", "missing"):
            with self.subTest(spoil=spoil):
                self.apple = FakeApple()
                self.run_script("apple", "--only", "talk_1200")
                iap_id = self.apple_id("talk_1200")
                if spoil == "wrong":
                    self.apple.schedules[iap_id]["points"]["IND"] = f"pp-{iap_id}-IND-999"
                else:
                    del self.apple.schedules[iap_id]["points"]["IND"]
                self.calls.clear()
                code, log = self.run_script("apple", "--only", "talk_1200")
                self.assertEqual(code, 0, log)
                self.assertEqual(self.writes(APPLE_HOST), [("POST", "/v1/inAppPurchasePriceSchedules")])
                self.assertEqual(self.apple.schedules[iap_id]["points"]["IND"], f"pp-{iap_id}-IND-3999")
                self.calls.clear()
                self.assertEqual(self.run_script("apple", "--only", "talk_1200")[0], 0)
                self.assertEqual(self.writes(APPLE_HOST), [])

    def test_a_wrong_base_territory_or_closed_new_territories_is_put_right(self):
        self.run_script("apple", "--only", "talk_1200")
        iap_id = self.apple_id("talk_1200")
        self.apple.schedules[iap_id]["base"] = "IND"
        self.apple.availability[iap_id]["new"] = False
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_1200")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [("POST", "/v1/inAppPurchasePriceSchedules"),
                                                   ("POST", "/v1/inAppPurchaseAvailabilities")])
        self.assertEqual(self.apple.schedules[iap_id]["base"], "USA")
        self.assertIs(self.apple.availability[iap_id]["new"], True)

    def test_an_approved_version_gets_a_new_one(self):
        self.run_script("apple", "--only", "talk_300")
        [version] = self.apple.versions.values()
        version["state"] = "APPROVED"
        [localization] = self.apple.localizations.values()
        localization["description"] = "Old words."
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [("POST", "/v1/inAppPurchaseVersions"),
                                                    ("POST", "/v2/inAppPurchaseLocalizations")])

    def test_a_version_in_review_stops_the_run(self):
        self.run_script("apple", "--only", "talk_300")
        [version] = self.apple.versions.values()
        version["state"] = "WAITING_FOR_REVIEW"
        [localization] = self.apple.localizations.values()
        localization["name"] = "Old name"
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_300")
        self.assertEqual(code, 1)
        self.assertIn("WAITING_FOR_REVIEW", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_no_rupee_point_stops_the_run_before_anything_is_written(self):
        self.apple.missing.add(("IND", 4999))
        for args in (("apple",), ("apple", "--dry-run")):
            self.calls.clear()
            code, log = self.run_script(*args)
            self.assertEqual(code, 1, args)
            self.assertIn("Apple has no IND price point at ₹4,999; stopping", log)
            self.assertEqual(self.writes(APPLE_HOST), [])
            self.assertNotIn("would create", log)

    def test_apples_own_india_price_is_shown_beside_ours(self):
        self.apple.own[("IND", 4999)] = 4499
        code, log = self.run_script("apple", "--only", "talk_1500", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("  talk_1500  US$49.99  ₹4,999  (Apple's own ₹4,499)", log)
        self.assertNotIn("costs the same as or less", log)

    def test_territories_where_a_longer_length_costs_no_more_are_listed(self):
        self.apple.own[("GBR", 1999)] = self.apple.own_price("GBR", 999)
        self.apple.own[("JPN", 2999)] = self.apple.own_price("JPN", 1999) - 1
        self.apple.own[("IND", 2999)] = 1999
        self.apple.own[("IND", 1999)] = 1999
        code, log = self.run_script("apple", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("costs the same as or less than a shorter one in 2 of 4 territories: GBR, JPN "
                      "(India is set by hand and left out)", log)
        self.assertIn("  1 where a longer length costs the same as a shorter one, and no less; 1 where one "
                      "costs less (= same as the length before it, < less)", log)
        lines = log.splitlines()
        header = next(line for line in lines if line.strip().startswith("5 h"))
        self.assertEqual(" ".join(header.split()), " ".join(f"{hours} h" for hours in range(5, 55, 5)))
        gbr = next(line for line in lines if line.startswith("  GBP "))
        self.assertEqual(gbr.split("  same: ")[0].split()[1:4], ["799", "=799", "2399"])
        self.assertTrue(gbr.endswith("  same: GBR"), gbr)
        jpn = next(line for line in lines if line.startswith("  JPY "))
        self.assertEqual(jpn.split("  less: ")[0].split()[1:5], ["1498", "2998", "<2997", "5998"])
        self.assertTrue(jpn.endswith("  less: JPN"), jpn)
        self.assertNotIn("  INR ", log)
        self.assertNotIn("  EUR ", log)

    def test_territories_with_the_same_currency_and_prices_share_a_line(self):
        self.apple.TERRITORIES = ["AUT", "DEU", "FRA", "IND", "MNE", "USA"]
        self.apple.CURRENCIES = {**FakeApple.CURRENCIES, "AUT": "EUR", "FRA": "EUR", "MNE": "EUR"}
        rates = {"AUT": 100, "FRA": 100, "MNE": 100}
        base = self.apple.own_price
        self.apple.own_price = lambda territory, cents: (
            self.apple.own[(territory, cents)] if (territory, cents) in self.apple.own
            else cents * rates[territory] // 100 if territory in rates else base(territory, cents))
        for territory in ("AUT", "FRA", "MNE"):
            self.apple.own[(territory, 9999)] = 8999
        self.apple.own[("MNE", 1999)] = 899
        code, log = self.run_script("apple", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("in 3 of 5 territories: AUT, FRA, MNE", log)
        self.assertIn("  2 where a longer length costs the same as a shorter one, and no less; 1 where one "
                      "costs less", log)
        eur = [line for line in log.splitlines() if line.startswith("  EUR ")]
        self.assertEqual(len(eur), 2, eur)
        self.assertTrue(any(line.endswith("  same: AUT, FRA") and "=8999" in line for line in eur), eur)
        self.assertTrue(any(line.endswith("  less and same: MNE") and " <899 " in line and "=8999" in line
                            for line in eur), eur)

    def test_a_product_of_another_type_stops_the_run(self):
        self.apple.iaps["200"] = {"productId": "com.kapybara.kapynotes.talk_300", "name": "Talk time 5 h",
                                  "inAppPurchaseType": "NON_CONSUMABLE", "reviewNote": "", "familySharable": False}
        code, log = self.run_script("apple", "--only", "talk_300")
        self.assertEqual(code, 1)
        self.assertIn("not CONSUMABLE", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_403_names_the_role_and_stops_at_once(self):
        self.refuse[("POST", "/v2/inAppPurchases")] = (403, {"errors": [{
            "status": "403", "code": "FORBIDDEN_ERROR", "title": "This request is forbidden for security reasons",
            "detail": f"The API key {KEY_ID} of issuer {ISSUER} does not allow this request"}]})
        code, log = self.run_script("apple")
        self.assertEqual(code, 1)
        self.assertIn("POST /v2/inAppPurchases -> 403 FORBIDDEN_ERROR: This request is forbidden", log)
        self.assertNotIn(KEY_ID, log)
        self.assertIn("needs the Admin or App Manager role to create in-app purchases", log)
        self.assertNotIn("does not allow", log)
        self.assertEqual(self.writes(APPLE_HOST), [("POST", "/v2/inAppPurchases")])

    def test_401_names_the_role(self):
        self.refuse[("GET", f"/v1/apps/{talk_products.APP}/inAppPurchasesV2")] = (401, {"errors": [{
            "status": "401", "code": "NOT_AUTHORIZED", "title": "Authentication credentials are missing or invalid."}]})
        code, log = self.run_script("apple", "--dry-run")
        self.assertEqual(code, 1)
        self.assertIn("Admin or App Manager role", log)


class GoogleTest(Case):
    PRODUCT = "com.kapybara.kapynotes.talk_300"

    def test_dry_run_reads_and_writes_nothing(self):
        code, log = self.run_script("google", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertEqual(len(self.calls), 10)
        self.assertIn("would create it: US and IN at our prices", log)
        self.assertNotIn("would activate", log)
        self.assertIn('"buy" stays inactive until a run with activate', log)
        self.assertIn("Dry run: nothing was written.", log)

    def test_a_dry_run_with_activate_says_it_would_activate(self):
        code, log = self.run_script("google", "--only", "talk_300", "--dry-run", "--activate")
        self.assertEqual(code, 0, log)
        self.assertIn('would activate the purchase option "buy"', log)
        self.assertEqual(self.writes(PLAY_HOST), [])

    def test_activate_is_for_google_only(self):
        code, log = self.run_script("apple", "--activate")
        self.assertEqual(code, 1)
        self.assertIn("--activate is for google only", log)
        self.assertEqual(self.calls, [])

    def test_apply_creates_in_order_then_changes_nothing(self):
        code, log = self.run_script("google", "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.calls, [
            (PLAY_HOST, "GET", f"{PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT}"),
            (PLAY_HOST, "POST", f"{PLAY_PREFIX}/pricing:convertRegionPrices"),
            (PLAY_HOST, "PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}"),
        ])
        stored = self.play.products[self.PRODUCT]
        self.assertEqual(stored["listings"], [{"languageCode": "en-US", "title": "5 h of talk time",
                                               "description": talk_products.GOOGLE_DESCRIPTION}])
        [option] = stored["purchaseOptions"]
        self.assertEqual(option["purchaseOptionId"], "buy")
        self.assertEqual(option["state"], "DRAFT")
        self.assertEqual(option["buyOption"], {"legacyCompatible": True, "multiQuantityEnabled": False})
        prices = {config["regionCode"]: config["price"] for config in option["regionalPricingAndAvailabilityConfigs"]}
        self.assertEqual(prices["US"], {"currencyCode": "USD", "units": "9", "nanos": 990000000})
        self.assertEqual(prices["IN"], {"currencyCode": "INR", "units": "999", "nanos": 0})
        self.assertEqual(prices["GB"], {"currencyCode": "GBP", "units": "1", "nanos": 290000000})
        self.assertEqual(sorted(prices), ["GB", "IN", "JP", "US"])
        self.assertTrue(all(config["availability"] == "AVAILABLE"
                            for config in option["regionalPricingAndAvailabilityConfigs"]))
        self.assertEqual(option["newRegionsConfig"]["availability"], "AVAILABLE")

        self.calls.clear()
        code, log = self.run_script("google", "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.calls, [(PLAY_HOST, "GET", f"{PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT}")])
        self.assertIn("  already there", log)

        self.calls.clear()
        code, log = self.run_script("google", "--only", "talk_300", "--activate")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [
            ("POST", f"{PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT}/purchaseOptions:batchUpdateStates")])
        self.assertEqual(self.play.products[self.PRODUCT]["purchaseOptions"][0]["state"], "ACTIVE")

        for args in (("--activate",), ()):
            self.calls.clear()
            code, log = self.run_script("google", "--only", "talk_300", *args)
            self.assertEqual(code, 0, log)
            self.assertEqual(self.writes(PLAY_HOST), [])
            self.assertIn("1 of 1 already there", log)
            self.assertEqual(self.play.products[self.PRODUCT]["purchaseOptions"][0]["state"], "ACTIVE")

    def test_all_ten_then_a_second_run_writes_nothing(self):
        code, log = self.run_script("google")
        self.assertEqual(code, 0, log)
        self.assertEqual(len(self.writes(PLAY_HOST)), 20)
        self.calls.clear()
        code, log = self.run_script("google")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertIn("10 of 10 already there", log)

    def make_old_priced(self, state=None):
        """talk_300 and talk_600 as they are in the store: the half-hour prices, the old description."""
        for sku, (cents, rupees) in OLD_PRICES.items():
            self.run_script("google", "--only", sku, *(("--activate",) if state == "ACTIVE" else ()))
            product = self.play.products[f"{talk_products.BUNDLE}.{sku}"]
            product["listings"][0]["description"] = OLD_GOOGLE_DESCRIPTION
            [option] = product["purchaseOptions"]
            for config in option["regionalPricingAndAvailabilityConfigs"]:
                if config["regionCode"] == "US":
                    config["price"] = {"currencyCode": "USD", "units": str(cents // 100),
                                       "nanos": cents % 100 * 10_000_000}
                if config["regionCode"] == "IN":
                    config["price"] = {"currencyCode": "INR", "units": str(rupees), "nanos": 0}
        self.calls.clear()

    def test_an_existing_product_at_the_old_price_is_repriced_and_reported(self):
        self.make_old_priced("ACTIVE")
        code, log = self.run_script("google", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertIn("(reprice from US$14.99 and ₹1,499)", log)
        self.assertIn("Would reprice 2: talk_300, talk_600", log)

        self.calls.clear()
        code, log = self.run_script("google", "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [("POST", f"{PLAY_PREFIX}/pricing:convertRegionPrices"),
                                                  ("PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}")])
        self.assertIn("update the en-US listing, US price, IN price (reprice from US$14.99 and ₹1,499)", log)
        self.assertIn("Repriced 1: talk_300", log)
        self.assertIn("0 of 1 already there", log)
        [option] = self.play.products[self.PRODUCT]["purchaseOptions"]
        prices = {config["regionCode"]: config["price"] for config in option["regionalPricingAndAvailabilityConfigs"]}
        self.assertEqual(prices["US"], {"currencyCode": "USD", "units": "9", "nanos": 990000000})
        self.assertEqual(prices["IN"], {"currencyCode": "INR", "units": "999", "nanos": 0})
        self.assertEqual(prices["GB"], {"currencyCode": "GBP", "units": "1", "nanos": 290000000})
        self.assertEqual(option["state"], "ACTIVE")

        self.calls.clear()
        code, log = self.run_script("google")
        self.assertEqual(code, 0, log)
        self.assertIn("(reprice from US$29.99 and ₹2,999)", log)
        self.assertIn("Repriced 1: talk_600", log)
        talk_600 = self.play.products[f"{talk_products.BUNDLE}.talk_600"]["purchaseOptions"][0]
        prices = {config["regionCode"]: config["price"] for config in talk_600["regionalPricingAndAvailabilityConfigs"]}
        self.assertEqual(prices["US"], {"currencyCode": "USD", "units": "19", "nanos": 990000000})
        self.assertEqual(prices["IN"], {"currencyCode": "INR", "units": "1999", "nanos": 0})

        self.calls.clear()
        code, log = self.run_script("google")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertIn("10 of 10 already there", log)
        self.assertNotIn("Repriced", log)

    def test_a_wrong_price_is_rewritten_and_an_active_option_left_active(self):
        self.run_script("google", "--only", "talk_300", "--activate")
        [option] = self.play.products[self.PRODUCT]["purchaseOptions"]
        for config in option["regionalPricingAndAvailabilityConfigs"]:
            if config["regionCode"] == "IN":
                config["price"] = {"currencyCode": "INR", "units": "130", "nanos": 0}
        self.calls.clear()
        code, log = self.run_script("google", "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [("POST", f"{PLAY_PREFIX}/pricing:convertRegionPrices"),
                                                  ("PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}")])
        self.assertIn("update the IN price", log)
        self.assertEqual(self.play.products[self.PRODUCT]["purchaseOptions"][0]["state"], "ACTIVE")

    def test_a_closed_region_or_a_buy_option_not_legacy_compatible_is_put_right(self):
        for spoil in ("region", "legacy"):
            with self.subTest(spoil=spoil):
                self.play = FakePlay()
                self.run_script("google", "--only", "talk_300")
                [option] = self.play.products[self.PRODUCT]["purchaseOptions"]
                if spoil == "region":
                    for config in option["regionalPricingAndAvailabilityConfigs"]:
                        if config["regionCode"] == "GB":
                            config["availability"] = "NO_LONGER_AVAILABLE"
                else:
                    option["buyOption"]["legacyCompatible"] = False
                self.calls.clear()
                code, log = self.run_script("google", "--only", "talk_300")
                self.assertEqual(code, 0, log)
                self.assertEqual(self.writes(PLAY_HOST), [("POST", f"{PLAY_PREFIX}/pricing:convertRegionPrices"),
                                                          ("PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}")])
                self.calls.clear()
                self.assertEqual(self.run_script("google", "--only", "talk_300")[0], 0)
                self.assertEqual(self.writes(PLAY_HOST), [])

    def test_403_names_the_permission(self):
        self.refuse[("GET", f"{PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT}")] = (403, {"error": {
            "code": 403, "status": "PERMISSION_DENIED",
            "message": f"The caller {CLIENT_EMAIL} does not have permission"}})
        code, log = self.run_script("google")
        self.assertEqual(code, 1)
        self.assertIn(f"GET {PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT} -> 403 PERMISSION_DENIED", log)
        self.assertIn('needs "Manage store presence" for the app', log)
        self.assertEqual(len(self.calls), 1)

    def test_a_refused_field_is_named_without_googles_message(self):
        self.refuse[("PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}")] = (400, {"error": {
            "code": 400, "status": "INVALID_ARGUMENT", "message": f"Request from {CLIENT_EMAIL} was odd",
            "errors": [{"reason": "badRequest", "message": "odd"}],
            "details": [{"@type": "type.googleapis.com/google.rpc.BadRequest", "fieldViolations": [
                {"field": "purchase_options[0].regional_pricing_and_availability_configs[1].price",
                 "description": "Price too low"}]}]}})
        code, log = self.run_script("google")
        self.assertEqual(code, 1)
        self.assertIn(f"PATCH {PLAY_PREFIX}/onetimeproducts/{self.PRODUCT} -> 400 INVALID_ARGUMENT badRequest; "
                      "fields purchase_options[0].regional_pricing_and_availability_configs[1].price", log)
        self.assertNotIn("odd", log)
        self.assertNotIn("Price too low", log)
        self.assertNotIn("Manage store presence", log)
        self.assertEqual(self.writes(PLAY_HOST)[-1], ("PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}"))

    def test_a_refused_key_says_so_without_googles_words(self):
        self.token_refused = True
        code, log = self.run_script("google", "--dry-run")
        self.assertEqual(code, 1)
        self.assertIn("refused the service account key", log)
        self.assertNotIn("disabled", log)


class RetireTest(Case):
    def test_the_list_is_the_eighteen_half_hour_lengths_and_never_a_length_still_sold(self):
        self.assertEqual(len(RETIRED), 18)
        self.assertEqual(list(talk_products.RETIRED), RETIRED)
        self.assertEqual(RETIRED[0], 30)
        self.assertEqual(RETIRED[-1], 570)
        self.assertNotIn(300, talk_products.RETIRED)
        self.assertNotIn(600, talk_products.RETIRED)
        self.assertFalse(set(talk_products.RETIRED) & set(talk_products.MINUTES))
        self.assertEqual([sku for sku, _ in talk_products.retired_ids()], [f"talk_{m}" for m in RETIRED])

    def test_a_list_that_reaches_a_length_still_sold_is_refused(self):
        self.patch(talk_products, "RETIRED", (*talk_products.RETIRED, 600))
        self.seed_apple(600)
        code, log = self.run_script("retire", "apple")
        self.assertEqual(code, 1)
        self.assertIn("still sold", log)
        self.assertEqual(self.calls, [])

    def test_it_needs_a_store_and_takes_no_only_or_activate(self):
        for args in (("retire",), ("retire", "apple", "--only", "talk_30"), ("retire", "google", "--activate"),
                     ("plan", "apple"), ("apple", "google")):
            self.calls.clear()
            code, log = self.run_script(*args)
            self.assertEqual(code, 1, args)
            self.assertEqual(self.calls, [], args)

    def seed_store_apple(self):
        """The retired lengths, talk_300 and talk_600 with their prices, a length not on the list, and the app's other product."""
        retired = self.seed_apple_retired()
        still_sold = {minutes: self.seed_apple(minutes) for minutes in (300, 600, 900, 630)}
        return retired, still_sold

    def test_apple_dry_run_deletes_nothing(self):
        retired, still_sold = self.seed_store_apple()
        before = copy.deepcopy(self.apple.iaps)
        code, log = self.run_script("retire", "apple", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual([call for call in self.calls if call[1] != "GET"], [])
        self.assertEqual(self.apple.iaps, before)
        self.assertEqual(log.count("would delete talk_"), 18)
        self.assertIn("would delete talk_30\n", log)
        self.assertIn("would delete talk_570\n", log)
        self.assertNotIn("talk_300", log.replace("talk_30\n", ""))
        self.assertIn("Would delete 18", log)
        self.assertIn("Dry run: nothing was written.", log)

    def test_apple_deletes_exactly_the_eighteen_then_says_already_gone(self):
        retired, still_sold = self.seed_store_apple()
        code, log = self.run_script("retire", "apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [("DELETE", f"/v2/inAppPurchases/{retired[minutes]}")
                                                   for minutes in RETIRED])
        self.assertEqual(self.apple.deleted, [f"{talk_products.BUNDLE}.talk_{minutes}" for minutes in RETIRED])
        self.assertEqual(sorted(value["productId"] for value in self.apple.iaps.values()),
                         sorted([f"{talk_products.BUNDLE}.storage_5gb",
                                 *(f"{talk_products.BUNDLE}.talk_{minutes}" for minutes in still_sold)]))
        self.assertIn("Deleted 18", log)
        self.assertIn("0 of 18 already gone", log)

        self.calls.clear()
        code, log = self.run_script("retire", "apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertEqual(log.count(": already gone"), 18)
        self.assertIn("18 of 18 already gone", log)
        self.assertIn("Deleted 0", log)

    def test_apple_ready_to_submit_may_be_deleted(self):
        retired = self.seed_apple_retired("READY_TO_SUBMIT")
        code, log = self.run_script("retire", "apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(len(self.apple.deleted), 18)

    def test_apple_a_product_that_was_ever_submitted_stops_the_run_with_nothing_deleted(self):
        states = ("WAITING_FOR_REVIEW", "IN_REVIEW", "APPROVED", "REJECTED", "DEVELOPER_ACTION_NEEDED",
                  "PENDING_BINARY_APPROVAL", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE",
                  "PROCESSING_CONTENT", "WAITING_FOR_UPLOAD", "SOMETHING_NEW", None)
        for state in states:
            for last in (False, True):
                with self.subTest(state=state, last=last):
                    self.apple = FakeApple()
                    retired = self.seed_apple_retired()
                    self.apple.states[retired[570 if last else 30]] = state
                    for args in (("retire", "apple"), ("retire", "apple", "--dry-run")):
                        self.calls.clear()
                        code, log = self.run_script(*args)
                        self.assertEqual(code, 1, log)
                        self.assertIn("Nothing was deleted", log)
                        self.assertIn(f"talk_{570 if last else 30} is {state}", log)
                        self.assertEqual([call for call in self.calls if call[1] != "GET"], [])
                        self.assertEqual(self.apple.deleted, [])
                        self.assertEqual(len(self.apple.iaps), 19)

    def test_apple_a_missing_product_is_already_gone_and_the_rest_go(self):
        retired = self.seed_apple_retired()
        del self.apple.iaps[retired[90]]
        code, log = self.run_script("retire", "apple")
        self.assertEqual(code, 0, log)
        self.assertIn("  talk_90: already gone", log)
        self.assertIn("1 of 18 already gone", log)
        self.assertEqual(len(self.apple.deleted), 17)

    def test_apple_a_product_gone_between_the_read_and_the_delete_is_not_an_error(self):
        retired = self.seed_apple_retired()
        self.refuse[("DELETE", f"/v2/inAppPurchases/{retired[60]}")] = (404, {"errors": [{
            "status": "404", "code": "NOT_FOUND", "title": "Not found"}]})
        code, log = self.run_script("retire", "apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(len(self.apple.deleted), 17)

    def test_apple_a_refused_delete_names_the_role_and_no_body(self):
        retired = self.seed_apple_retired()
        self.refuse[("DELETE", f"/v2/inAppPurchases/{retired[30]}")] = (403, {"errors": [{
            "status": "403", "code": "FORBIDDEN_ERROR", "title": "Forbidden", "detail": f"key {KEY_ID} issuer {ISSUER}"}]})
        code, log = self.run_script("retire", "apple")
        self.assertEqual(code, 1)
        self.assertIn(f"DELETE /v2/inAppPurchases/{retired[30]} -> 403 FORBIDDEN_ERROR: Forbidden", log)
        self.assertNotIn(KEY_ID, log)
        self.assertNotIn(ISSUER, log)
        self.assertEqual(self.apple.deleted, [])

    def seed_store_google(self, state="DRAFT"):
        retired = self.seed_play_retired(state)
        still_sold = {minutes: self.seed_play(minutes, "ACTIVE") for minutes in (300, 600, 900, 630)}
        return retired, still_sold

    def test_google_dry_run_deletes_nothing(self):
        retired, still_sold = self.seed_store_google()
        before = copy.deepcopy(self.play.products)
        code, log = self.run_script("retire", "google", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertEqual(self.play.products, before)
        self.assertEqual(len(self.calls), 18)
        self.assertEqual(log.count("would delete talk_"), 18)
        self.assertIn("Would delete 18", log)
        self.assertIn("Dry run: nothing was written.", log)

    def test_google_deletes_exactly_the_eighteen_then_says_already_gone(self):
        retired, still_sold = self.seed_store_google()
        code, log = self.run_script("retire", "google")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [("DELETE", f"{PLAY_PREFIX}/oneTimeProducts/{retired[minutes]}")
                                                  for minutes in RETIRED])
        self.assertEqual(self.play.deleted, list(retired.values()))
        self.assertEqual(sorted(self.play.products), sorted(still_sold.values()))
        self.assertIn("Deleted 18", log)

        self.calls.clear()
        code, log = self.run_script("retire", "google")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertEqual(log.count(": already gone"), 18)
        self.assertIn("18 of 18 already gone", log)
        self.assertEqual(sorted(self.play.products), sorted(still_sold.values()))

    def test_google_an_option_that_is_not_active_may_be_deleted(self):
        for state in ("DRAFT", "INACTIVE", "INACTIVE_PUBLISHED"):
            with self.subTest(state=state):
                self.play = FakePlay()
                self.seed_play_retired(state)
                code, log = self.run_script("retire", "google")
                self.assertEqual(code, 0, log)
                self.assertEqual(len(self.play.deleted), 18)

    def test_google_an_active_option_stops_the_run_with_nothing_deleted(self):
        for minutes in (30, 270, 570):
            with self.subTest(minutes=minutes):
                self.play = FakePlay()
                retired = self.seed_play_retired()
                self.play.products[retired[minutes]]["purchaseOptions"].append(
                    {"purchaseOptionId": "other", "state": "ACTIVE"})
                for args in (("retire", "google"), ("retire", "google", "--dry-run")):
                    self.calls.clear()
                    code, log = self.run_script(*args)
                    self.assertEqual(code, 1, log)
                    self.assertIn("Nothing was deleted", log)
                    self.assertIn(f"talk_{minutes} has an active purchase option", log)
                    self.assertEqual(self.writes(PLAY_HOST), [])
                    self.assertEqual(self.play.deleted, [])
                    self.assertEqual(len(self.play.products), 18)

    def test_google_a_missing_product_is_already_gone_and_the_rest_go(self):
        retired = self.seed_play_retired()
        del self.play.products[retired[90]]
        code, log = self.run_script("retire", "google")
        self.assertEqual(code, 0, log)
        self.assertIn("  talk_90: already gone", log)
        self.assertEqual(len(self.play.deleted), 17)

    def test_google_a_refused_delete_names_the_permission_and_no_message(self):
        retired = self.seed_play_retired()
        self.refuse[("DELETE", f"{PLAY_PREFIX}/oneTimeProducts/{retired[30]}")] = (403, {"error": {
            "status": "PERMISSION_DENIED", "message": f"{CLIENT_EMAIL} lacks access; token {GOOGLE_TOKEN}"}})
        code, log = self.run_script("retire", "google")
        self.assertEqual(code, 1)
        self.assertIn(f"DELETE {PLAY_PREFIX}/oneTimeProducts/{retired[30]} -> 403 PERMISSION_DENIED", log)
        self.assertNotIn(CLIENT_EMAIL, log)
        self.assertNotIn(GOOGLE_TOKEN, log)
        self.assertEqual(self.play.deleted, [])


class SecretsTest(Case):
    def test_no_secret_reaches_the_log(self):
        logs = []
        for args in (("apple", "--dry-run"), ("apple",), ("apple",), ("google", "--dry-run"), ("google",)):
            code, log = self.run_script(*args)
            self.assertEqual(code, 0, log)
            logs.append(log)
        self.seed_apple_retired("WAITING_FOR_REVIEW")
        self.seed_play_retired("ACTIVE")
        for args in (("retire", "apple"), ("retire", "google"), ("retire", "apple", "--dry-run")):
            code, log = self.run_script(*args)
            self.assertEqual(code, 1, log)
            logs.append(log)
        self.apple, self.play = FakeApple(), FakePlay()
        self.seed_apple_retired()
        self.seed_play_retired()
        for args in (("retire", "apple", "--dry-run"), ("retire", "google"), ("retire", "apple"), ("retire", "google")):
            code, log = self.run_script(*args)
            self.assertEqual(code, 0, log)
            logs.append(log)
        self.refuse[("POST", "/v2/inAppPurchases")] = (403, {"errors": [{
            "code": "FORBIDDEN_ERROR", "title": "Forbidden", "detail": f"key {KEY_ID} issuer {ISSUER}"}]})
        self.apple = FakeApple()
        logs.append(self.run_script("apple")[1])
        self.refuse[("GET", f"{PLAY_PREFIX}/oneTimeProducts/{GoogleTest.PRODUCT}")] = (403, {"error": {
            "status": "PERMISSION_DENIED", "message": f"{CLIENT_EMAIL} lacks access; token {GOOGLE_TOKEN}"}})
        self.play = FakePlay()
        logs.append(self.run_script("google")[1])
        self.token_refused = True
        self.patch(talk_products, "_play_token", None)
        logs.append(self.run_script("google")[1])
        everything = "\n".join(logs)
        self.assertTrue(self.apple_tokens)
        key_lines = [line for line in self.private_key.splitlines() if "-----" not in line]
        for secret in [KEY_ID, ISSUER, CLIENT_EMAIL, PRIVATE_KEY_ID, GOOGLE_TOKEN, *self.apple_tokens, *key_lines]:
            self.assertNotIn(secret, everything)
        for token in self.apple_tokens:
            for part in token.split("."):
                self.assertNotIn(part, everything)


    def test_an_address_or_a_long_token_in_an_error_title_is_left_out(self):
        long_token = "ya29." + "a0B1c2D3e4" * 8
        self.refuse[("POST", "/v2/inAppPurchases")] = (409, {"errors": [{
            "code": "ENTITY_ERROR", "title": f"{CLIENT_EMAIL} sent {long_token}"}]})
        code, log = self.run_script("apple")
        self.assertEqual(code, 1)
        self.assertIn("ENTITY_ERROR: <email> sent <redacted>", log)
        self.assertNotIn(CLIENT_EMAIL, log)
        self.assertNotIn(long_token, log)


class AmountTextTest(unittest.TestCase):
    def test_a_whole_price_keeps_its_zeros_however_apple_writes_it(self):
        # Apple's customerPrice for a whole amount may come with or without
        # a point; either way the report shows the amount itself.
        Decimal = talk_products.Decimal
        for given, shown in [("9900", "9900"), ("1500", "1500"), ("120", "120"),
                             ("10", "10"), ("9900.0", "9900"), ("100.00", "100"),
                             ("0.99", "0.99"), ("9.9", "9.90")]:
            self.assertEqual(talk_products.amount_text(Decimal(given)), shown, given)

    def test_the_report_shows_whole_prices_whole(self):
        Decimal = talk_products.Decimal
        prices = ["1500", "1500", "3000", "4500", "6000", "7500", "9000", "10500", "12000", "13500"]
        own = [{"JPN": Decimal(price)} for price in prices]
        lines = talk_products.not_rising_report(own, ["JPN"], {"JPN": "JPY"})
        jpn = next(line for line in lines if line.startswith("  JPY "))
        self.assertEqual(jpn.split("  same: ")[0].split()[1:4], ["1500", "=1500", "3000"])


ACCEPTED = (1206, 2622)


def png_bytes(width, height, color_type=2, transparency=False):
    """A PNG the script can measure. It never decodes the pixels."""

    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))

    body = [b"\x89PNG\r\n\x1a\n", chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0))]
    if transparency:
        body.append(chunk(b"tRNS", b"\x00" * 6))
    body += [chunk(b"IDAT", zlib.compress(b"\x00")), chunk(b"IEND", b"")]
    return b"".join(body)


def jpeg_bytes(width, height):
    return b"\xff\xd8" + bytes([
        0xFF, 0xC0, 0x00, 0x0B, 0x08,
        (height >> 8) & 0xFF, height & 0xFF, (width >> 8) & 0xFF, width & 0xFF,
        0x01, 0x01, 0x11, 0x00,
    ]) + b"\xff\xd9"


class ReviewTest(Case):
    def write_shot(self, name, data):
        path = os.path.join(self.folder, name)
        with open(path, "wb") as handle:
            handle.write(data)
        self.addCleanup(os.remove, path)
        return path

    def shot(self, name="talk-time-review.png", size=ACCEPTED, **kwargs):
        return self.write_shot(name, png_bytes(*size, **kwargs))

    def ready(self, minutes=300, description=None, cents=None, shot="COMPLETE", version_state="PREPARE_FOR_SUBMISSION"):
        key = self.seed_apple(minutes)
        item = next(product for product in talk_products.PRODUCTS if product.sku == f"talk_{minutes}")
        if shot is not None:
            shot_id = f"shot{key}"
            self.apple.screenshots[shot_id] = {
                "iap": key, "fileName": "talk-time-review.png", "fileSize": 1, "state": shot,
                "checksum": "abc", "parts": {}, "operations": [],
            }
            self.apple.shot_of[key] = shot_id
        amount = item.cents if cents is None else cents
        self.apple.schedules[key] = {"base": "USA", "points": {"USA": f"pp-{key}-USA-{amount}"}}
        version_id = f"v{key}"
        self.apple.versions[version_id] = {"iap": key, "version": 1, "state": version_state}
        self.apple.localizations[f"l{key}"] = {
            "version": version_id, "locale": "en-US", "name": item.name,
            "description": talk_products.APPLE_DESCRIPTION if description is None else description,
        }
        return key, version_id

    def ready_ten(self, **kwargs):
        return [self.ready(minutes, **kwargs) for minutes in talk_products.MINUTES]

    def ios(self, version_string="1.44.0", state="PREPARE_FOR_SUBMISSION", build="build1"):
        version_id = f"av{self.apple.new_id()}"
        self.apple.app_versions[version_id] = {"versionString": version_string, "state": state, "build": build}
        return version_id

    def submission(self, state="READY_FOR_REVIEW", items=None):
        submission_id = f"sub{self.apple.new_id()}"
        self.apple.submissions[submission_id] = {"state": state, "items": items or []}
        return submission_id

    def test_a_bad_file_is_refused_before_any_call(self):
        cases = (
            ("alpha.png", png_bytes(*ACCEPTED, color_type=6), "alpha channel"),
            ("transparent.png", png_bytes(*ACCEPTED, transparency=True), "alpha channel"),
            ("small.png", png_bytes(100, 100), "100×100"),
            ("notes.png", b"not a png", "not a PNG or JPEG"),
            ("notes.jpg", b"not a jpeg", "not a PNG or JPEG"),
        )
        for name, data, needle in cases:
            path = self.write_shot(name, data)
            self.calls.clear()
            code, log = self.run_script("screenshot", path, "--only", "talk_300")
            self.assertEqual(code, 1, name)
            self.assertIn(needle, log)
            self.assertIn("Nothing was written.", log)
            self.assertEqual(self.calls, [], name)
        code, log = self.run_script("screenshot", os.path.join(self.folder, "missing.png"))
        self.assertEqual(code, 1)
        self.assertIn("screenshot takes a PNG or JPEG that exists", log)
        self.assertEqual(self.calls, [])

    def test_a_missing_product_stops_with_nothing_written(self):
        code, log = self.run_script("screenshot", self.shot(), "--only", "talk_300")
        self.assertEqual(code, 1, log)
        self.assertIn("talk_300 is not in App Store Connect. Nothing was written.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertEqual(self.apple.uploads, [])

    def test_upload_then_the_same_file_writes_nothing(self):
        path = self.shot()
        key, _ = self.ready(shot=None)
        code, log = self.run_script("screenshot", path, "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertIn("screenshot talk-time-review.png  1206×2622", log)
        self.assertIn("upload the App Review screenshot", log)
        self.assertNotIn("upload.example.test", log)
        self.assertNotIn("upload-secret-token", log)
        self.assertNotIn("should-be-stripped", log)
        self.assertEqual([item[0] for item in self.writes(APPLE_HOST)], [
            "POST", "PATCH",
        ])
        self.assertEqual(len(self.apple.uploads), 2)
        shot = self.apple.screenshots[self.apple.shot_of[key]]
        self.assertEqual(shot["state"], "COMPLETE")
        self.assertEqual(shot["checksum"], hashlib.md5(png_bytes(*ACCEPTED)).hexdigest())
        self.calls.clear()
        self.apple.uploads.clear()
        code, log = self.run_script("screenshot", path, "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertIn("  already there", log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertEqual(self.apple.uploads, [])
        self.assertNotIn("upload.example.test", log)

    def test_a_dry_run_uploads_nothing(self):
        self.ready(shot=None)
        code, log = self.run_script("screenshot", self.shot(), "--only", "talk_300", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("would upload the App Review screenshot", log)
        self.assertIn("Dry run: nothing was written.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertEqual(self.apple.uploads, [])

    def test_a_different_file_or_an_unfinished_one_is_replaced(self):
        path = self.shot()
        key, _ = self.ready()
        self.apple.screenshots[self.apple.shot_of[key]]["state"] = "AWAITING_UPLOAD"
        self.apple.screenshots[self.apple.shot_of[key]]["checksum"] = hashlib.md5(png_bytes(*ACCEPTED)).hexdigest()
        code, log = self.run_script("screenshot", path, "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertIn("replace the App Review screenshot", log)
        self.assertEqual(self.writes(APPLE_HOST)[0], ("DELETE", f"/v1/inAppPurchaseAppStoreReviewScreenshots/shot{key}"))
        self.assertNotIn("upload.example.test", log)

        self.calls.clear()
        self.apple.screenshots[self.apple.shot_of[key]]["checksum"] = "different"
        self.apple.screenshots[self.apple.shot_of[key]]["state"] = "COMPLETE"
        code, log = self.run_script("screenshot", path, "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertIn("replace the App Review screenshot", log)
        self.assertEqual(self.writes(APPLE_HOST)[0][0], "DELETE")

    def test_bad_upload_parts_stop_before_any_put(self):
        self.ready(shot=None)
        self.apple.bad_operations = True
        code, log = self.run_script("screenshot", self.shot(), "--only", "talk_300")
        self.assertEqual(code, 1, log)
        self.assertIn("did not give a complete upload", log)
        self.assertEqual(self.apple.uploads, [])
        self.assertNotIn("upload.example.test", log)
        self.assertEqual([method for method, _ in self.writes(APPLE_HOST)], ["POST"])

    def test_a_screenshot_still_uploading_is_waited_on_and_not_replaced(self):
        path = self.shot()
        key, _ = self.ready(shot="PROCESSING")
        self.apple.screenshots[self.apple.shot_of[key]]["checksum"] = hashlib.md5(png_bytes(*ACCEPTED)).hexdigest()
        self.apple.polls_before_complete = 1
        slept = []
        self.patch(talk_products.time, "sleep", slept.append)
        code, log = self.run_script("screenshot", path, "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertIn("  already uploading", log)
        self.assertEqual(slept, [talk_products.SCREENSHOT_POLL_SECONDS])
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertEqual(self.apple.uploads, [])
        self.assertEqual(self.apple.screenshots[self.apple.shot_of[key]]["state"], "COMPLETE")

    def test_a_jpeg_of_an_accepted_size_is_uploaded(self):
        path = self.write_shot("talk-time-review.jpg", jpeg_bytes(*ACCEPTED))
        self.ready(shot=None)
        code, log = self.run_script("screenshot", path, "--only", "talk_300")
        self.assertEqual(code, 0, log)
        self.assertIn("screenshot talk-time-review.jpg  1206×2622", log)
        self.assertNotIn("upload.example.test", log)

    def test_screenshot_takes_neither_send_nor_activate(self):
        code, log = self.run_script("screenshot")
        self.assertEqual(code, 1)
        self.assertIn("screenshot takes the PNG or JPEG", log)
        code, log = self.run_script("screenshot", "x.png", "--send", "yes")
        self.assertEqual(code, 1)
        self.assertIn("neither --activate, nor --send, nor --version", log)
        self.assertEqual(self.calls, [])

    def test_review_dry_run_prints_the_rules_and_writes_nothing(self):
        self.ready_ten()
        self.ios()
        code, log = self.run_script("review", "--dry-run")
        self.assertEqual(code, 0, log)
        for rule in talk_products.RULES:
            self.assertIn(rule, log)
        self.assertIn("These are the first consumables, so they join iOS 1.44.0.", log)
        self.assertIn("  would create an iOS review submission", log)
        self.assertIn("  would add iOS 1.44.0", log)
        self.assertIn("  would add talk_300", log)
        self.assertIn("  would add talk_3000", log)
        self.assertIn("  would send it", log)
        self.assertIn("Dry run: nothing was written.", log)
        self.assertIn("Sending needs --send yes.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_review_without_send_yes_writes_nothing(self):
        self.ready_ten()
        self.ios()
        code, log = self.run_script("review")
        self.assertEqual(code, 1, log)
        self.assertIn("Sending needs --send yes. Nothing was written.", log)
        self.assertIn("  would send it", log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        code, log = self.run_script("review", "--send", "no")
        self.assertEqual(code, 1)
        self.assertIn("review sends only with --send yes", log)
        code, log = self.run_script("review", "--only", "talk_300")
        self.assertEqual(code, 1)
        self.assertIn("neither a file, nor --only, nor --activate", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_send_yes_creates_the_submission_and_adds_the_version_and_the_ten(self):
        seeded = self.ready_ten()
        version_id = self.ios()
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 0, log)
        self.assertIn("Sent. WAITING_FOR_REVIEW", log)
        self.assertNotIn("would ", log)
        methods = [method for method, _ in self.writes(APPLE_HOST)]
        self.assertEqual(methods, ["POST", "POST", *["POST"] * 10, "PATCH"])
        [submission] = self.apple.submissions.values()
        self.assertEqual(submission["state"], "WAITING_FOR_REVIEW")
        self.assertEqual(submission["items"][0], {"appStoreVersion": version_id})
        self.assertEqual(submission["items"][1:], [{"inAppPurchaseVersion": version} for _, version in seeded])

    def test_a_dry_run_does_not_send_even_with_send_yes(self):
        self.ready_ten()
        self.ios()
        code, log = self.run_script("review", "--dry-run", "--send", "yes")
        self.assertEqual(code, 0, log)
        self.assertIn("Dry run: nothing was written.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_an_approved_non_consumable_still_joins_the_version(self):
        self.ready_ten()
        self.ios()
        self.apple.states["100"] = "APPROVED"
        code, log = self.run_script("review", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("These are the first consumables, so they join iOS 1.44.0.", log)
        self.assertIn("  would add iOS 1.44.0", log)

    def test_an_approved_consumable_goes_without_a_version(self):
        seeded = self.ready_ten()
        self.apple.iaps["200"] = {"productId": f"{talk_products.BUNDLE}.old_talk", "name": "Old",
                                  "inAppPurchaseType": "CONSUMABLE", "reviewNote": "", "familySharable": False}
        self.apple.states["200"] = "APPROVED"
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 0, log)
        self.assertIn("A consumable is already approved, so these ten go on their own, with no app version.", log)
        [submission] = [item for item in self.apple.submissions.values() if item["state"] == "WAITING_FOR_REVIEW"]
        self.assertEqual(submission["items"], [{"inAppPurchaseVersion": version} for _, version in seeded])
        self.assertNotIn("appStoreVersion", log)
        self.assertFalse(any("appStoreVersion" in item for item in submission["items"]))

    def test_a_price_or_a_description_that_differs_is_not_a_refusal(self):
        self.ready(cents=1099, description="A different sentence.")
        for minutes in talk_products.MINUTES[1:]:
            self.ready(minutes)
        self.ios()
        code, log = self.run_script("review", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("talk_300 USA price is US$10.99, not US$9.99", log)
        self.assertIn("talk_300 description differs from this script's", log)
        self.assertIn("  would send it", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_one_that_is_not_ready_stops_the_run_with_nothing_written(self):
        seeded = {minutes: self.ready(minutes) for minutes in talk_products.MINUTES}
        self.ios()
        del self.apple.shot_of[seeded[300][0]]
        self.apple.localizations[f"l{seeded[600][0]}"]["description"] = "  "
        self.apple.schedules.pop(seeded[900][0])
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("talk_300 has no complete App Review screenshot", log)
        self.assertIn("talk_600 has no en-US description", log)
        self.assertIn("talk_900 has no current USA price", log)
        self.assertIn("3 not ready for App Review. Nothing was written.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_no_build_or_a_version_already_in_review_writes_nothing(self):
        self.ready_ten()
        self.ios(build=None)
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("iOS 1.44.0 has no build. Nothing was written.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

        self.apple.app_versions.clear()
        self.ios(state="WAITING_FOR_REVIEW")
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("an iOS version is already in review", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_two_ready_versions_need_version(self):
        self.ready_ten()
        self.ios("1.44.0")
        self.ios("1.45.0")
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("2 iOS versions are ready (1.44.0, 1.45.0). Pass --version.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        code, log = self.run_script("review", "--send", "yes", "--version", "1.45.0")
        self.assertEqual(code, 0, log)
        self.assertIn("add iOS 1.45.0", log)
        self.assertNotIn("add iOS 1.44.0", log)

    def test_an_unsent_submission_that_holds_only_the_version_is_reused(self):
        seeded = self.ready_ten()
        version_id = self.ios(state="READY_FOR_REVIEW")
        submission_id = self.submission(items=[{"appStoreVersion": version_id},
                                               {"inAppPurchaseVersion": seeded[0][1]}])
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 0, log)
        self.assertIn("reuse the unsent review submission", log)
        self.assertNotIn("create an iOS review submission", log)
        self.assertNotIn("add iOS 1.44.0", log)
        self.assertNotIn("add talk_300\n", log)
        self.assertIn("add talk_600\n", log)
        methods = [method for method, path in self.writes(APPLE_HOST)]
        self.assertNotIn(("POST", "/v1/reviewSubmissions"), self.writes(APPLE_HOST))
        self.assertEqual(methods, ["POST"] * 9 + ["PATCH"])
        self.assertEqual(self.apple.submissions[submission_id]["state"], "WAITING_FOR_REVIEW")
        self.assertEqual(self.apple.submissions[submission_id]["items"][0], {"appStoreVersion": version_id})

    def test_an_unsent_submission_holding_a_stranger_writes_nothing(self):
        self.ready_ten()
        self.ios()
        self.submission(items=[{"inAppPurchaseVersion": "stranger"}])
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("holds something other than these ten. Nothing was written.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

        self.apple.submissions.clear()
        self.submission(items=[{"other": True}])
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("holds something else. Nothing was written.", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_items_only_refuses_an_unsent_submission_that_holds_the_app_version(self):
        self.ready_ten()
        self.apple.iaps["200"] = {"productId": f"{talk_products.BUNDLE}.old_talk", "name": "Old",
                                  "inAppPurchaseType": "CONSUMABLE", "reviewNote": "", "familySharable": False}
        self.apple.states["200"] = "APPROVED"
        version_id = self.ios()
        self.submission(items=[{"appStoreVersion": version_id}])
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("already holds the app version", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_the_other_review_slot_may_already_be_in_review(self):
        self.ready_ten()
        self.ios()
        self.submission(state="IN_REVIEW", items=[{"inAppPurchaseVersion": "someone-else"}])
        code, log = self.run_script("review", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("would add iOS 1.44.0", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_a_missing_screenshot_and_build_come_back_null(self):
        self.assertEqual(self.apple.extra("GET", "/v2/inAppPurchases/none/appStoreReviewScreenshot", {}, None),
                         {"data": None})
        version_id = self.ios(build=None)
        self.assertEqual(self.apple.extra("GET", f"/v1/appStoreVersions/{version_id}/build", {}, None),
                         {"data": None})

    def test_the_slot_these_need_being_taken_writes_nothing(self):
        self.ready_ten()
        version_id = self.ios(state="IN_REVIEW")
        self.submission(state="IN_REVIEW", items=[{"appStoreVersion": version_id}])
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("These are the first consumables, so they need the iOS version.", log)
        self.assertIn("already in review in the slot these need, held by iOS 1.44.0", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

        self.apple.submissions.clear()
        self.apple.iaps["200"] = {"productId": f"{talk_products.BUNDLE}.old_talk", "name": "Old",
                                  "inAppPurchaseType": "CONSUMABLE", "reviewNote": "", "familySharable": False}
        self.apple.states["200"] = "APPROVED"
        self.submission(state="IN_REVIEW", items=[{"inAppPurchaseVersion": "someone-else"}])
        code, log = self.run_script("review", "--send", "yes")
        self.assertEqual(code, 1, log)
        self.assertIn("A consumable is already approved, so these ten go on their own.", log)
        self.assertIn("already in review in the slot these need, held by items without a version", log)
        self.assertEqual(self.writes(APPLE_HOST), [])


if __name__ == "__main__":
    unittest.main()
