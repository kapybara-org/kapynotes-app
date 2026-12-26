import contextlib
import copy
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import urllib.error
import urllib.parse
import urllib.request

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

# prices.md, the $3 column.
PRICES_MD = {
    "talk_30": (149, 149), "talk_60": (299, 299), "talk_90": (449, 449), "talk_120": (599, 599),
    "talk_150": (749, 749), "talk_180": (899, 899), "talk_210": (1049, 1049), "talk_240": (1199, 1199),
    "talk_270": (1349, 1349), "talk_300": (1499, 1499), "talk_330": (1649, 1649), "talk_360": (1799, 1799),
    "talk_390": (1949, 1949), "talk_420": (2099, 2099), "talk_450": (2249, 2249), "talk_480": (2399, 2399),
    "talk_510": (2549, 2549), "talk_540": (2699, 2699), "talk_570": (2849, 2849), "talk_600": (2999, 2999),
}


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

    def __init__(self):
        self.iaps = {"100": {"productId": f"{talk_products.BUNDLE}.storage_5gb", "name": "Storage 5 GB",
                             "inAppPurchaseType": "NON_CONSUMABLE", "reviewNote": "", "familySharable": False}}
        self.versions = {}
        self.localizations = {}
        self.schedules = {}
        self.availability = {}
        # Apple's own price in a territory for a USA point, where a test wants it different.
        self.own = {}
        self.missing = set()
        self.next_id = 500

    def new_id(self):
        self.next_id += 1
        return str(self.next_id)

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
            return {"data": [{"type": "inAppPurchases", "id": key, "attributes": dict(value)}
                             for key, value in self.iaps.items()], "links": {}}
        if method == "GET" and path == "/v1/territories":
            return {"data": [{"type": "territories", "id": code} for code in self.TERRITORIES], "links": {}}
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
        raise AssertionError(f"unexpected App Store Connect call {method} {path}")


class FakePlay:
    """The Android Publisher one-time products API as far as talk_products uses it."""

    def __init__(self):
        self.products = {}

    def handle(self, method, path, query, body):
        assert path.startswith(PLAY_PREFIX), path
        path = path[len(PLAY_PREFIX):]
        found = re.fullmatch(r"/oneTimeProducts/([\w.]+)", path)
        if method == "GET" and found:
            return copy.deepcopy(self.products[found[1]]) if found[1] in self.products else 404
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


class ProductsTest(Case):
    def test_twenty_lengths_in_half_hour_steps(self):
        self.assertEqual([item.sku for item in talk_products.PRODUCTS],
                         [f"talk_{minutes}" for minutes in range(30, 601, 30)])
        self.assertEqual(talk_products.PRODUCTS[0].id, "com.kapybara.kapynotes.talk_30")
        self.assertEqual(talk_products.PRODUCTS[-1].id, "com.kapybara.kapynotes.talk_600")
        names = {item.sku: item.name for item in talk_products.PRODUCTS}
        self.assertEqual(names["talk_30"], "30 min of talk time")
        self.assertEqual(names["talk_60"], "1 h of talk time")
        self.assertEqual(names["talk_150"], "2 h 30 min of talk time")
        self.assertEqual(names["talk_600"], "10 h of talk time")
        self.assertEqual(talk_products.select("talk_150")[0].reference, "Talk time 2 h 30 min")

    def test_three_dollars_an_hour_less_a_cent(self):
        self.assertEqual(talk_products.HOUR_CENTS, 300)
        prices = {item.sku: (item.cents, item.rupees) for item in talk_products.PRODUCTS}
        self.assertEqual(prices["talk_30"], (149, 149))
        self.assertEqual(prices["talk_120"], (599, 599))
        self.assertEqual(prices["talk_600"], (2999, 2999))
        self.assertEqual(prices, PRICES_MD)

    def test_india_is_three_hundred_rupees_an_hour_less_one(self):
        self.assertEqual(talk_products.HOUR_RUPEES, 300)
        self.assertEqual(talk_products.india_rupees(30), 149)
        self.assertEqual(talk_products.india_rupees(120), 599)
        self.assertEqual(talk_products.india_rupees(210), 1049)
        self.assertEqual(talk_products.india_rupees(600), 2999)
        rupees = [item.rupees for item in talk_products.PRODUCTS]
        self.assertEqual(rupees, sorted(set(rupees)), "two lengths at one price")
        self.assertEqual(talk_products.rupees_text(2999), "₹2,999")
        self.assertEqual(talk_products.rupees_text(149), "₹149")

    def test_copy_fits_the_stores(self):
        talk_products.check_copy()
        self.assertLessEqual(max(len(item.name) for item in talk_products.PRODUCTS), 30)
        self.assertLessEqual(len(talk_products.APPLE_DESCRIPTION), 45)
        self.assertLessEqual(len(talk_products.REVIEW_NOTE), 4000)
        self.assertLessEqual(len(talk_products.GOOGLE_DESCRIPTION), 200)

    def test_plan_prints_every_length_offline(self):
        code, log = self.run_script("plan")
        self.assertEqual(code, 0)
        self.assertEqual(self.calls, [])
        self.assertIn("talk_30   com.kapybara.kapynotes.talk_30   30 min of talk time        $1.49  ₹149", log)
        self.assertIn("$29.99  ₹2,999", log)
        self.assertEqual(sum(1 for line in log.splitlines() if line.startswith("talk_")), 20)

    def test_only_picks_one_length(self):
        self.assertEqual([item.sku for item in talk_products.select("talk_30")], ["talk_30"])
        self.assertEqual(len(talk_products.select(None)), 20)
        code, log = self.run_script("plan", "--only", "talk_600")
        self.assertEqual(code, 0)
        self.assertEqual([line.split()[0] for line in log.splitlines() if line.startswith("talk_")], ["talk_600"])

    def test_only_refuses_anything_else(self):
        for bad in ("talk_45", "talk_0", "talk_630", "talk_030", "30", "TALK_30", "talk_30 "):
            code, log = self.run_script("plan", "--only", bad)
            self.assertEqual(code, 1, bad)
            self.assertIn("--only takes one of talk_30", log)


class AppleTest(Case):
    def test_dry_run_reads_and_writes_nothing(self):
        code, log = self.run_script("apple", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertIn('would create the consumable "Talk time 30 min"', log)
        self.assertIn("would set the price to US$1.49 and ₹149 in India, base territory USA", log)
        self.assertIn("would make it available in all 5 territories and in new ones", log)
        self.assertIn("  talk_30     US$1.49    ₹149  (Apple's own ₹149)", log)
        self.assertIn("  talk_90     US$4.49    ₹449  (Apple's own ₹449)", log)
        self.assertIn("  talk_600   US$29.99  ₹2,999  (Apple's own ₹2,999)", log)
        self.assertIn("in 0 of 4 territories (India is set by hand and left out)", log)
        self.assertIn("Dry run: nothing was written.", log)

    def test_apply_creates_in_order_then_changes_nothing(self):
        code, log = self.run_script("apple", "--only", "talk_30")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [
            ("POST", "/v2/inAppPurchases"),
            ("POST", "/v1/inAppPurchaseVersions"),
            ("POST", "/v2/inAppPurchaseLocalizations"),
            ("POST", "/v1/inAppPurchasePriceSchedules"),
            ("POST", "/v1/inAppPurchaseAvailabilities"),
        ])
        [iap_id] = [key for key, value in self.apple.iaps.items() if value["productId"].endswith("talk_30")]
        self.assertEqual(self.apple.iaps[iap_id], {
            "name": "Talk time 30 min", "productId": "com.kapybara.kapynotes.talk_30",
            "inAppPurchaseType": "CONSUMABLE", "familySharable": False, "reviewNote": talk_products.REVIEW_NOTE})
        [localization] = self.apple.localizations.values()
        self.assertEqual((localization["locale"], localization["name"], localization["description"]),
                         ("en-US", "30 min of talk time", "Talk with Kapy. Kept until you use it."))
        self.assertEqual(self.apple.schedules[iap_id], {"base": "USA", "points": {
            "USA": f"pp-{iap_id}-USA-149", "IND": f"pp-{iap_id}-IND-149"}})
        self.assertEqual(self.apple.availability[iap_id], {"new": True, "territories": FakeApple.TERRITORIES})
        self.assertIn("App Review screenshot", log)

        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_30")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertIn("  already there", log)
        self.assertIn("1 of 1 already there", log)

    def test_all_twenty_then_a_second_run_writes_nothing(self):
        code, log = self.run_script("apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(len(self.writes(APPLE_HOST)), 100)
        self.calls.clear()
        code, log = self.run_script("apple")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [])
        self.assertEqual(log.count("  already there"), 20)

    def test_only_what_differs_is_written(self):
        self.run_script("apple", "--only", "talk_120")
        [localization_id] = self.apple.localizations
        self.apple.localizations[localization_id]["name"] = "2 hours"
        [iap_id] = [key for key, value in self.apple.iaps.items() if value["productId"].endswith("talk_120")]
        self.apple.iaps[iap_id]["reviewNote"] = "old note"
        self.apple.schedules[iap_id]["points"]["USA"] = f"pp-{iap_id}-USA-999"
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_120")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [
            ("PATCH", f"/v2/inAppPurchases/{iap_id}"),
            ("PATCH", f"/v2/inAppPurchaseLocalizations/{localization_id}"),
            ("POST", "/v1/inAppPurchasePriceSchedules"),
        ])
        self.assertEqual(self.apple.localizations[localization_id]["name"], "2 h of talk time")
        self.assertEqual(self.apple.schedules[iap_id]["points"], {"USA": f"pp-{iap_id}-USA-599",
                                                                  "IND": f"pp-{iap_id}-IND-599"})

    def test_a_wrong_or_missing_india_price_is_put_right(self):
        for spoil in ("wrong", "missing"):
            with self.subTest(spoil=spoil):
                self.apple = FakeApple()
                self.run_script("apple", "--only", "talk_120")
                [iap_id] = [key for key, value in self.apple.iaps.items() if value["productId"].endswith("talk_120")]
                if spoil == "wrong":
                    self.apple.schedules[iap_id]["points"]["IND"] = f"pp-{iap_id}-IND-999"
                else:
                    del self.apple.schedules[iap_id]["points"]["IND"]
                self.calls.clear()
                code, log = self.run_script("apple", "--only", "talk_120")
                self.assertEqual(code, 0, log)
                self.assertEqual(self.writes(APPLE_HOST), [("POST", "/v1/inAppPurchasePriceSchedules")])
                self.assertEqual(self.apple.schedules[iap_id]["points"]["IND"], f"pp-{iap_id}-IND-599")
                self.calls.clear()
                self.assertEqual(self.run_script("apple", "--only", "talk_120")[0], 0)
                self.assertEqual(self.writes(APPLE_HOST), [])

    def test_a_wrong_base_territory_or_closed_new_territories_is_put_right(self):
        self.run_script("apple", "--only", "talk_120")
        [iap_id] = [key for key, value in self.apple.iaps.items() if value["productId"].endswith("talk_120")]
        self.apple.schedules[iap_id]["base"] = "IND"
        self.apple.availability[iap_id]["new"] = False
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_120")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [("POST", "/v1/inAppPurchasePriceSchedules"),
                                                   ("POST", "/v1/inAppPurchaseAvailabilities")])
        self.assertEqual(self.apple.schedules[iap_id]["base"], "USA")
        self.assertIs(self.apple.availability[iap_id]["new"], True)

    def test_an_approved_version_gets_a_new_one(self):
        self.run_script("apple", "--only", "talk_30")
        [version] = self.apple.versions.values()
        version["state"] = "APPROVED"
        [localization] = self.apple.localizations.values()
        localization["description"] = "Old words."
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_30")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(APPLE_HOST), [("POST", "/v1/inAppPurchaseVersions"),
                                                    ("POST", "/v2/inAppPurchaseLocalizations")])

    def test_a_version_in_review_stops_the_run(self):
        self.run_script("apple", "--only", "talk_30")
        [version] = self.apple.versions.values()
        version["state"] = "WAITING_FOR_REVIEW"
        [localization] = self.apple.localizations.values()
        localization["name"] = "Old name"
        self.calls.clear()
        code, log = self.run_script("apple", "--only", "talk_30")
        self.assertEqual(code, 1)
        self.assertIn("WAITING_FOR_REVIEW", log)
        self.assertEqual(self.writes(APPLE_HOST), [])

    def test_no_rupee_point_stops_the_run_before_anything_is_written(self):
        self.apple.missing.add(("IND", 1049))
        for args in (("apple",), ("apple", "--dry-run")):
            self.calls.clear()
            code, log = self.run_script(*args)
            self.assertEqual(code, 1, args)
            self.assertIn("Apple has no IND price point at ₹1,049; stopping", log)
            self.assertEqual(self.writes(APPLE_HOST), [])
            self.assertNotIn("would create", log)

    def test_apples_own_india_price_is_shown_beside_ours(self):
        self.apple.own[("IND", 1049)] = 999
        code, log = self.run_script("apple", "--only", "talk_210", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("  talk_210   US$10.49  ₹1,049  (Apple's own ₹999)", log)
        self.assertNotIn("costs the same as or less", log)

    def test_territories_where_a_longer_length_costs_no_more_are_listed(self):
        self.apple.own[("GBR", 899)] = self.apple.own_price("GBR", 749)
        self.apple.own[("JPN", 1049)] = self.apple.own_price("JPN", 899) - 1
        self.apple.own[("IND", 1049)] = 999
        self.apple.own[("IND", 899)] = 999
        code, log = self.run_script("apple", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertIn("costs the same as or less than a shorter one in 2 of 4 territories: GBR, JPN "
                      "(India is set by hand and left out)", log)

    def test_a_product_of_another_type_stops_the_run(self):
        self.apple.iaps["200"] = {"productId": "com.kapybara.kapynotes.talk_30", "name": "Talk time 30 min",
                                  "inAppPurchaseType": "NON_CONSUMABLE", "reviewNote": "", "familySharable": False}
        code, log = self.run_script("apple", "--only", "talk_30")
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
    PRODUCT = "com.kapybara.kapynotes.talk_30"

    def test_dry_run_reads_and_writes_nothing(self):
        code, log = self.run_script("google", "--dry-run")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertEqual(len(self.calls), 20)
        self.assertIn("would create it: US and IN at our prices", log)
        self.assertNotIn("would activate", log)
        self.assertIn('"buy" stays inactive until a run with activate', log)
        self.assertIn("Dry run: nothing was written.", log)

    def test_a_dry_run_with_activate_says_it_would_activate(self):
        code, log = self.run_script("google", "--only", "talk_30", "--dry-run", "--activate")
        self.assertEqual(code, 0, log)
        self.assertIn('would activate the purchase option "buy"', log)
        self.assertEqual(self.writes(PLAY_HOST), [])

    def test_activate_is_for_google_only(self):
        code, log = self.run_script("apple", "--activate")
        self.assertEqual(code, 1)
        self.assertIn("--activate is for google only", log)
        self.assertEqual(self.calls, [])

    def test_apply_creates_in_order_then_changes_nothing(self):
        code, log = self.run_script("google", "--only", "talk_30")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.calls, [
            (PLAY_HOST, "GET", f"{PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT}"),
            (PLAY_HOST, "POST", f"{PLAY_PREFIX}/pricing:convertRegionPrices"),
            (PLAY_HOST, "PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}"),
        ])
        stored = self.play.products[self.PRODUCT]
        self.assertEqual(stored["listings"], [{"languageCode": "en-US", "title": "30 min of talk time",
                                               "description": talk_products.GOOGLE_DESCRIPTION}])
        [option] = stored["purchaseOptions"]
        self.assertEqual(option["purchaseOptionId"], "buy")
        self.assertEqual(option["state"], "DRAFT")
        self.assertEqual(option["buyOption"], {"legacyCompatible": True, "multiQuantityEnabled": False})
        prices = {config["regionCode"]: config["price"] for config in option["regionalPricingAndAvailabilityConfigs"]}
        self.assertEqual(prices["US"], {"currencyCode": "USD", "units": "1", "nanos": 490000000})
        self.assertEqual(prices["IN"], {"currencyCode": "INR", "units": "149", "nanos": 0})
        self.assertEqual(prices["GB"], {"currencyCode": "GBP", "units": "1", "nanos": 290000000})
        self.assertEqual(sorted(prices), ["GB", "IN", "JP", "US"])
        self.assertTrue(all(config["availability"] == "AVAILABLE"
                            for config in option["regionalPricingAndAvailabilityConfigs"]))
        self.assertEqual(option["newRegionsConfig"]["availability"], "AVAILABLE")

        self.calls.clear()
        code, log = self.run_script("google", "--only", "talk_30")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.calls, [(PLAY_HOST, "GET", f"{PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT}")])
        self.assertIn("  already there", log)

        self.calls.clear()
        code, log = self.run_script("google", "--only", "talk_30", "--activate")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [
            ("POST", f"{PLAY_PREFIX}/oneTimeProducts/{self.PRODUCT}/purchaseOptions:batchUpdateStates")])
        self.assertEqual(self.play.products[self.PRODUCT]["purchaseOptions"][0]["state"], "ACTIVE")

        for args in (("--activate",), ()):
            self.calls.clear()
            code, log = self.run_script("google", "--only", "talk_30", *args)
            self.assertEqual(code, 0, log)
            self.assertEqual(self.writes(PLAY_HOST), [])
            self.assertIn("1 of 1 already there", log)
            self.assertEqual(self.play.products[self.PRODUCT]["purchaseOptions"][0]["state"], "ACTIVE")

    def test_all_twenty_then_a_second_run_writes_nothing(self):
        code, log = self.run_script("google")
        self.assertEqual(code, 0, log)
        self.assertEqual(len(self.writes(PLAY_HOST)), 40)
        self.calls.clear()
        code, log = self.run_script("google")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [])
        self.assertIn("20 of 20 already there", log)

    def test_a_wrong_price_is_rewritten_and_an_active_option_left_active(self):
        self.run_script("google", "--only", "talk_30", "--activate")
        [option] = self.play.products[self.PRODUCT]["purchaseOptions"]
        for config in option["regionalPricingAndAvailabilityConfigs"]:
            if config["regionCode"] == "IN":
                config["price"] = {"currencyCode": "INR", "units": "130", "nanos": 0}
        self.calls.clear()
        code, log = self.run_script("google", "--only", "talk_30")
        self.assertEqual(code, 0, log)
        self.assertEqual(self.writes(PLAY_HOST), [("POST", f"{PLAY_PREFIX}/pricing:convertRegionPrices"),
                                                  ("PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}")])
        self.assertIn("update the IN price", log)

    def test_a_closed_region_or_a_buy_option_not_legacy_compatible_is_put_right(self):
        for spoil in ("region", "legacy"):
            with self.subTest(spoil=spoil):
                self.play = FakePlay()
                self.run_script("google", "--only", "talk_30")
                [option] = self.play.products[self.PRODUCT]["purchaseOptions"]
                if spoil == "region":
                    for config in option["regionalPricingAndAvailabilityConfigs"]:
                        if config["regionCode"] == "GB":
                            config["availability"] = "NO_LONGER_AVAILABLE"
                else:
                    option["buyOption"]["legacyCompatible"] = False
                self.calls.clear()
                code, log = self.run_script("google", "--only", "talk_30")
                self.assertEqual(code, 0, log)
                self.assertEqual(self.writes(PLAY_HOST), [("POST", f"{PLAY_PREFIX}/pricing:convertRegionPrices"),
                                                          ("PATCH", f"{PLAY_PREFIX}/onetimeproducts/{self.PRODUCT}")])
                self.calls.clear()
                self.assertEqual(self.run_script("google", "--only", "talk_30")[0], 0)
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


class SecretsTest(Case):
    def test_no_secret_reaches_the_log(self):
        logs = []
        for args in (("apple", "--dry-run"), ("apple",), ("apple",), ("google", "--dry-run"), ("google",)):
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


if __name__ == "__main__":
    unittest.main()
