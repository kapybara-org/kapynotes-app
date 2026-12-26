#!/usr/bin/env python3
#
# Creates the 20 talk time products (KAP-1007), one for each length from 30 min
# to 10 h in half-hour steps, in App Store Connect and Google Play.
#
#   packaging/talk_products.py plan     the ids, names and prices; no network
#   packaging/talk_products.py apple    App Store Connect
#   packaging/talk_products.py google   Google Play
#
#   --only talk_30   one length (talk_30, talk_60, ... talk_600)
#   --dry-run        read, print what would change, write nothing
#   --activate       google only: activate the purchase options, which shows
#                    their price range on the Play page; off until talk time
#                    goes on sale
#
# Each length costs its hours at HOUR_CENTS, less a cent, so it ends in .49 or
# .99: talk_30 is US$1.49, talk_120 US$5.99 and talk_600 US$29.99. India is set
# by hand in both stores at HOUR_RUPEES an hour, less one: ₹149, ₹599 and
# ₹2,999 (prices.md in the KAP-1007 handoff). Apple's own India prices give
# several lengths the same price, so they are not used.
#
# apple   for each length: a Consumable with the reference name "Talk time
#         {length}" and the review note; the en-US display name and
#         description on its version (since App Store Connect API 4.4.1 the
#         localizations belong to an In-App Purchase version, created when
#         there is none to edit); two manual prices, the USA point with USA as
#         the base territory, from which Apple prices every other territory,
#         and the India point of our rupee price; and every territory, new ones
#         too. Before anything is written it finds both points for every
#         length and stops if Apple has no such point. It prints Apple's own
#         India price beside ours, and, for all 20, the territories where at
#         Apple's own prices a longer length costs no more than a shorter one.
#         The App Review screenshot is left to App Store Connect.
# google  for each length: a one-time product with one purchase option, "buy"
#         (a buy option, legacy compatible, no multi-quantity), the en-US
#         title and description, the US and India prices set to ours and
#         every other region at Play's conversion of the US price, new regions
#         included. The purchase option is activated only with --activate:
#         Play shows the price range of active products on the app's page.
#
# A second run changes nothing that is already right and says "already there"
# for each such product. The first failure stops the run with a non-zero exit.
#
# Reads from the environment:
#
#   apple   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH: an App Store Connect team
#           API key with the Admin or App Manager role, and the path of its .p8
#   google  GOOGLE_PLAY_SERVICE_ACCOUNT: the path of the service account key;
#           the account needs "Manage store presence" for the app
#
# The tokens are asc_listing.py's and upload_play.py's, signed with openssl,
# so this runs on the standard library alone. Nothing printed names a person
# or a credential: this repository is public, and so are its CI logs. An HTTP
# error prints the method, the path, the status and the store's error code
# and title, never a response body.

import argparse
import collections
import contextlib
import io
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from decimal import Decimal

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_listing
import upload_play
from asc_submit import API as ASC_API, APP

BUNDLE = upload_play.PACKAGE_NAME
# US cents for an hour of talk time. Must equal the server's TALK_HOUR_PRICE_MINOR.
HOUR_CENTS = 300
# Rupees for an hour of talk time, set by hand in India on both stores.
HOUR_RUPEES = 300
MINUTES = tuple(range(30, 601, 30))
LOCALE = "en-US"
PURCHASE_OPTION = "buy"
PLAY_API = f"{upload_play.API}/applications/{BUNDLE}"

APPLE_DESCRIPTION = "Talk with Kapy. Kept until you use it."
GOOGLE_DESCRIPTION = ("Talk time with Kapy AI in Kapy Notes Pro. Used after your monthly talk time, "
                      "and kept until you use it.")
REVIEW_NOTE = ("Talk time with Kapy AI for Kapy Notes Pro. Sign in with the review account, which owns Pro. "
               "Open Settings › Account & sync › Add-ons, tap Choose on Talk time, pick a length and tap Buy. "
               "It is added to the account and used after the month's included talk time.")

# Apple: App Store Connect Help, In-App Purchase information. Google: OneTimeProductListing.
LIMITS = {"apple reference name": 64, "apple display name": 30, "apple description": 45,
          "apple review note": 4000, "google title": 55, "google description": 200}

APPLE_RIGHT = "The App Store Connect API key needs the Admin or App Manager role to create in-app purchases."
GOOGLE_RIGHT = ('The Play service account needs "Manage store presence" for the app '
                "(Play Console, Users and permissions).")
# Versions whose localizations cannot change until App Review is done with them.
IN_REVIEW = {"READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW"}

Product = collections.namedtuple("Product", "sku id length name reference cents rupees")


def say(text=""):
    print(text, flush=True)


# The products ------------------------------------------------------------------


def length(minutes):
    hours, rest = divmod(minutes, 60)
    return " ".join(part for part in (f"{hours} h" if hours else "", f"{rest} min" if rest else "") if part)


def us_cents(minutes):
    if HOUR_CENTS * minutes % 60:
        raise SystemExit(f"HOUR_CENTS {HOUR_CENTS} gives {minutes} min no whole number of cents")
    return HOUR_CENTS * minutes // 60 - 1


def india_rupees(minutes):
    if HOUR_RUPEES * minutes % 60:
        raise SystemExit(f"HOUR_RUPEES {HOUR_RUPEES} gives {minutes} min no whole number of rupees")
    return HOUR_RUPEES * minutes // 60 - 1


def product(minutes):
    return Product(sku=f"talk_{minutes}", id=f"{BUNDLE}.talk_{minutes}", length=length(minutes),
                   name=f"{length(minutes)} of talk time", reference=f"Talk time {length(minutes)}",
                   cents=us_cents(minutes), rupees=india_rupees(minutes))


PRODUCTS = [product(minutes) for minutes in MINUTES]


def select(only):
    if only is None:
        return PRODUCTS
    found = [item for item in PRODUCTS if item.sku == only]
    if not found:
        raise SystemExit(f"--only takes one of talk_30, talk_60, ... talk_600 (half-hour steps), not {only[:40]!r}")
    return found


def dollars_text(cents):
    return f"${cents // 100}.{cents % 100:02d}"


def rupees_text(amount):
    amount = Decimal(amount)
    return f"₹{int(amount):,}" if amount == amount.to_integral_value() else f"₹{amount}"


def check_copy():
    for item in PRODUCTS:
        for label, text in (("apple reference name", item.reference), ("apple display name", item.name),
                            ("google title", item.name)):
            if len(text) > LIMITS[label]:
                raise SystemExit(f"{item.sku}: the {label} is {len(text)} characters, over {LIMITS[label]}")
    for label, text in (("apple description", APPLE_DESCRIPTION), ("apple review note", REVIEW_NOTE),
                        ("google description", GOOGLE_DESCRIPTION)):
        if len(text) > LIMITS[label]:
            raise SystemExit(f"the {label} is {len(text)} characters, over {LIMITS[label]}")


def plan(selected, _dry_run):
    check_copy()
    say(f"Talk time at US{dollars_text(HOUR_CENTS)} an hour (HOUR_CENTS {HOUR_CENTS}, "
        "the server's TALK_HOUR_PRICE_MINOR)")
    say()
    say(f"{'sku':<9} {'store product id':<32} {'name':<24} {'US':>7}  India")
    for item in selected:
        say(f"{item.sku:<9} {item.id:<32} {item.name:<24} {dollars_text(item.cents):>7}  "
            f"{rupees_text(item.rupees)}")


# HTTP ---------------------------------------------------------------------------


def redact(text):
    text = re.sub(r"[\w.+-]+@[\w-]+(\.[\w-]+)+", "<email>", text)
    text = re.sub(r"[A-Za-z0-9_\-.~+/=]{60,}", "<redacted>", text)
    return text[:300]


def error_code(raw):
    """The store's error code and title from an error body, and nothing else from it.

    Apple: each error's code, title and the field it points at. Google: the
    status, the reason and the names of the fields it refused; its message,
    which can quote the request, is left out."""
    try:
        found = json.loads(raw)
    except ValueError:
        found = None
    parts = []
    if isinstance(found, dict) and isinstance(found.get("errors"), list):
        for error in found["errors"][:3]:
            if isinstance(error, dict):
                pointer = (error.get("source") or {}).get("pointer")
                parts.append(f"{error.get('code')}: {error.get('title')}" + (f" ({pointer})" if pointer else ""))
    elif isinstance(found, dict) and isinstance(found.get("error"), dict):
        error = found["error"]
        reasons = sorted({item.get("reason") for item in error.get("errors") or []
                          if isinstance(item, dict) and item.get("reason")})
        fields = [violation.get("field") for detail in error.get("details") or [] if isinstance(detail, dict)
                  for violation in detail.get("fieldViolations") or [] if isinstance(violation, dict)]
        parts.append(" ".join(str(part) for part in (error.get("status"), *reasons) if part))
        if any(fields):
            parts.append("fields " + ", ".join(str(field) for field in fields if field))
    return redact("; ".join(part for part in parts if part)) or "(no error code)"


def send(method, url, body, bearer, right, missing_ok=False):
    request = urllib.request.Request(
        url, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "Bearer " + bearer, "Content-Type": "application/json"},
    )
    path = urllib.parse.urlsplit(url).path
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            raw = response.read().decode()
    except urllib.error.HTTPError as error:
        with error:
            raw = error.read().decode(errors="replace")
        if missing_ok and error.code == 404:
            return None
        message = f"{method} {path} -> {error.code} {error_code(raw)}"
        if error.code in (401, 403):
            message += f"\n{right}"
        raise SystemExit(message) from None
    except urllib.error.URLError as error:
        raise SystemExit(f"{method} {path} -> no answer ({type(error.reason).__name__})") from None
    return json.loads(raw) if raw else {}


def asc(method, path, body=None, missing_ok=False):
    return send(method, ASC_API + path, body, asc_listing.token(), APPLE_RIGHT, missing_ok)


def asc_all(path):
    """A list that fits in one page. A second page stops the run rather than
    leaving something unseen."""
    page = asc("GET", path)
    if (page.get("links") or {}).get("next"):
        raise SystemExit(f"GET {path.split('?')[0]} has more than one page; stopping")
    return page["data"]


_play_token = None


def play_token():
    """upload_play.py's token. Its failure message is replaced by one that
    can't carry anything Google sent back."""
    global _play_token
    if _play_token is None:
        said = io.StringIO()
        try:
            with contextlib.redirect_stderr(said):
                _play_token = upload_play.access_token()
        except SystemExit:
            reason = re.sub(r"\x1b\[[0-9;]*m", "", said.getvalue()).strip()
            if "token exchange" in reason:
                reason = "Google's token endpoint refused the service account key"
            raise SystemExit(redact(reason) or "no Google token") from None
    return _play_token


def play(method, path, body=None, missing_ok=False):
    return send(method, PLAY_API + path, body, play_token(), GOOGLE_RIGHT, missing_ok)


class Run:
    """Counts what a run writes. A dry run prints each write and sends none."""

    def __init__(self, dry_run):
        self.dry_run = dry_run
        self.writes = 0

    def write(self, what, action):
        self.writes += 1
        if self.dry_run:
            say(f"  would {what}")
            return None
        say(f"  {what}")
        return action()


def finish(run, settled, total):
    say()
    say(f"{settled} of {total} already there")
    if run.dry_run:
        say("Dry run: nothing was written.")


# App Store Connect --------------------------------------------------------------


def wanted_prices(item):
    """Our manual prices on Apple, by territory: the base first."""
    return {"USA": Decimal(item.cents) / 100, "IND": Decimal(item.rupees)}


def price_text(territory, amount):
    return f"US{dollars_text(int(amount * 100))}" if territory == "USA" else rupees_text(amount)


def price_point(iap_id, territory, amount):
    """The point at [amount] on one product's grid for [territory]. Point ids
    belong to one product, so a new product's are read from its own grid."""
    for point in asc_all(f"/v2/inAppPurchases/{iap_id}/pricePoints?filter[territory]={territory}&limit=8000"):
        if Decimal(point["attributes"]["customerPrice"]) == amount:
            return point
    raise SystemExit(f"Apple has no {territory} price point at {price_text(territory, amount)}; stopping")


def equalized(point_id):
    """Apple's own price in every other territory for a USA point, by territory."""
    found = asc_all(f"/v1/inAppPurchasePricePoints/{point_id}/equalizations?include=territory&limit=200")
    prices = {}
    for point in found:
        territory = (((point.get("relationships") or {}).get("territory") or {}).get("data") or {}).get("id")
        if territory:
            prices[territory] = Decimal(point["attributes"]["customerPrice"])
    return prices


def not_rising(own):
    """The territories where, at Apple's own prices, a longer length costs the
    same as or less than a shorter one. [own] holds each length's prices by
    territory, shortest first."""
    territories = set().union(*own) if own else set()
    return sorted(territory for territory in territories
                  if any(later.get(territory) is not None and earlier.get(territory) is not None
                         and later[territory] <= earlier[territory]
                         for earlier, later in zip(own, own[1:])))


def apple_product(run, item, iap):
    if iap is None:
        return run.write(f'create the consumable "{item.reference}" with its review note', lambda: asc(
            "POST", "/v2/inAppPurchases", {"data": {
                "type": "inAppPurchases",
                "attributes": {"name": item.reference, "productId": item.id, "inAppPurchaseType": "CONSUMABLE",
                               "familySharable": False, "reviewNote": REVIEW_NOTE},
                "relationships": {"app": {"data": {"type": "apps", "id": APP}}},
            }})["data"])
    attributes = iap["attributes"]
    if attributes.get("inAppPurchaseType") != "CONSUMABLE":
        raise SystemExit(f"{item.id} is {attributes.get('inAppPurchaseType')}, not CONSUMABLE; stopping")
    changed = {field: value for field, value in (("name", item.reference), ("reviewNote", REVIEW_NOTE))
               if attributes.get(field) != value}
    if changed:
        run.write(f"set the {' and '.join(sorted(changed))}", lambda: asc(
            "PATCH", f"/v2/inAppPurchases/{iap['id']}",
            {"data": {"type": "inAppPurchases", "id": iap["id"], "attributes": changed}}))
    return iap


def apple_localization(run, item, iap_id):
    wanted = {"name": item.name, "description": APPLE_DESCRIPTION}
    words = f'the en-US name "{item.name}" and description'

    def add(version_id):
        asc("POST", "/v2/inAppPurchaseLocalizations", {"data": {
            "type": "inAppPurchaseLocalizations",
            "attributes": {"locale": LOCALE, **wanted},
            "relationships": {"version": {"data": {"type": "inAppPurchaseVersions", "id": version_id}}},
        }})

    def new_version():
        version = asc("POST", "/v1/inAppPurchaseVersions", {"data": {
            "type": "inAppPurchaseVersions",
            "relationships": {"inAppPurchase": {"data": {"type": "inAppPurchases", "id": iap_id}}},
        }})["data"]
        add(version["id"])

    if iap_id is None:
        run.write(f"add {words}", None)
        return
    versions = asc_all(f"/v2/inAppPurchases/{iap_id}/versions?limit=200")
    newest = max(versions, key=lambda version: version["attributes"].get("version") or 0, default=None)
    if newest is None:
        run.write(f"add a version with {words}", new_version)
        return
    localizations = asc_all(f"/v1/inAppPurchaseVersions/{newest['id']}/localizations?limit=200")
    current = next((found for found in localizations if found["attributes"].get("locale") == LOCALE), None)
    if current and all(current["attributes"].get(field) == value for field, value in wanted.items()):
        return
    state = newest["attributes"].get("state")
    if state in IN_REVIEW:
        raise SystemExit(f"{item.id}: its en-US name or description differs, and its version is {state}. "
                         "Run again once App Review is done with it; stopping")
    if state != "PREPARE_FOR_SUBMISSION":
        run.write(f"add a version with {words}", new_version)
    elif current:
        changed = sorted(field for field, value in wanted.items() if current["attributes"].get(field) != value)
        run.write(f"set the en-US {' and '.join(changed)}", lambda: asc(
            "PATCH", f"/v2/inAppPurchaseLocalizations/{current['id']}",
            {"data": {"type": "inAppPurchaseLocalizations", "id": current["id"], "attributes": wanted}}))
    else:
        run.write(f"add {words}", lambda: add(newest["id"]))


def manual_price(schedule_id, territory):
    """The schedule's one current manual price in [territory], or None when
    there is none, or more than one."""
    found = asc("GET", f"/v1/inAppPurchasePriceSchedules/{schedule_id}/manualPrices"
                       f"?filter[territory]={territory}&include=inAppPurchasePricePoint&limit=200")
    prices = found.get("data") or []
    if len(prices) != 1 or prices[0]["attributes"].get("startDate") or prices[0]["attributes"].get("endDate"):
        return None
    point_id = ((prices[0].get("relationships") or {}).get("inAppPurchasePricePoint") or {}).get("data", {}).get("id")
    points = {point["id"]: point for point in found.get("included") or []
              if point.get("type") == "inAppPurchasePricePoints"}
    customer = ((points.get(point_id) or {}).get("attributes") or {}).get("customerPrice")
    return Decimal(customer) if customer is not None else None


def price_is(schedule_id, item):
    """Whether the schedule has USA as base territory and our USA and India prices."""
    base = asc("GET", f"/v1/inAppPurchasePriceSchedules/{schedule_id}/baseTerritory", missing_ok=True)
    if not base or (base.get("data") or {}).get("id") != "USA":
        return False
    return all(manual_price(schedule_id, territory) == amount for territory, amount in wanted_prices(item).items())


def apple_price(run, item, iap_id):
    what = f"set the price to US{dollars_text(item.cents)} and {rupees_text(item.rupees)} in India, base territory USA"

    def set_price():
        prices = [(f"${{price-{territory.lower()}}}", price_point(iap_id, territory, amount))
                  for territory, amount in wanted_prices(item).items()]
        asc("POST", "/v1/inAppPurchasePriceSchedules", {
            "data": {
                "type": "inAppPurchasePriceSchedules",
                "relationships": {
                    "inAppPurchase": {"data": {"type": "inAppPurchases", "id": iap_id}},
                    "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
                    "manualPrices": {"data": [{"type": "inAppPurchasePrices", "id": local} for local, _ in prices]},
                },
            },
            "included": [{
                "type": "inAppPurchasePrices",
                "id": local,
                "attributes": {"startDate": None},
                "relationships": {
                    "inAppPurchaseV2": {"data": {"type": "inAppPurchases", "id": iap_id}},
                    "inAppPurchasePricePoint": {"data": {"type": "inAppPurchasePricePoints", "id": point["id"]}},
                },
            } for local, point in prices],
        })

    if iap_id is None:
        run.write(what, None)
        return
    schedule = asc("GET", f"/v2/inAppPurchases/{iap_id}/iapPriceSchedule", missing_ok=True)
    if schedule and price_is(schedule["data"]["id"], item):
        return
    run.write(what, set_price)


def apple_availability(run, iap_id, territories):
    what = f"make it available in all {len(territories)} territories and in new ones"
    if iap_id is not None:
        found = asc("GET", f"/v2/inAppPurchases/{iap_id}/inAppPurchaseAvailability", missing_ok=True)
        availability = (found or {}).get("data")
        if availability and availability["attributes"].get("availableInNewTerritories") is True:
            have = {territory["id"] for territory in asc_all(
                f"/v1/inAppPurchaseAvailabilities/{availability['id']}/availableTerritories?limit=200")}
            if have >= set(territories):
                return
    run.write(what, lambda: asc("POST", "/v1/inAppPurchaseAvailabilities", {"data": {
        "type": "inAppPurchaseAvailabilities",
        "attributes": {"availableInNewTerritories": True},
        "relationships": {
            "inAppPurchase": {"data": {"type": "inAppPurchases", "id": iap_id}},
            "availableTerritories": {"data": [{"type": "territories", "id": code} for code in territories]},
        },
    }}))


def apple(selected, dry_run):
    check_copy()
    iaps = {iap["attributes"]["productId"]: iap
            for iap in asc_all(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200")}
    territories = sorted(territory["id"] for territory in asc_all("/v1/territories?limit=200"))
    say(f"App Store Connect app {APP}: {len(iaps)} in-app purchases, {len(territories)} territories")
    if not iaps:
        raise SystemExit("The app has no in-app purchase to read Apple's price grid through; stopping")

    # Every price point first, so a missing one stops the run before anything is written.
    say()
    say("Prices: USA and India set by hand, every other territory Apple's from the USA price")
    own = []
    for item in selected:
        # Until a product exists, Apple's price grid is read through another of the app's.
        grid = iaps.get(item.id) or iaps[min(iaps)]
        usa = price_point(grid["id"], "USA", Decimal(item.cents) / 100)
        price_point(grid["id"], "IND", Decimal(item.rupees))
        prices = {"USA": Decimal(usa["attributes"]["customerPrice"]), **equalized(usa["id"])}
        own.append(prices)
        apple_india = rupees_text(prices["IND"]) if "IND" in prices else "none"
        say(f"  {item.sku:<9} {'US' + dollars_text(item.cents):>9}  {rupees_text(item.rupees):>6}  "
            f"(Apple's own {apple_india})")
    if len(selected) == len(PRODUCTS):
        flat = [territory for territory in not_rising(own) if territory != "IND"]
        say(f"At Apple's own prices a longer length costs the same as or less than a shorter one in "
            f"{len(flat)} of {len(set().union(*own) - {'IND'})} territories"
            + (f": {', '.join(flat)}" if flat else "") + " (India is set by hand and left out)")

    run, settled = Run(dry_run), 0
    for item in selected:
        say()
        say(f"{item.id}  {item.name}  US{dollars_text(item.cents)}  {rupees_text(item.rupees)}")
        before = run.writes
        iap = apple_product(run, item, iaps.get(item.id))
        iap_id = iap["id"] if iap else None
        apple_localization(run, item, iap_id)
        apple_price(run, item, iap_id)
        apple_availability(run, iap_id, territories)
        if run.writes == before:
            say("  already there")
            settled += 1
    finish(run, settled, len(selected))
    say("Left by hand in App Store Connect: an App Review screenshot on each product, "
        "then submit them with the app version that sells them.")


# Google Play --------------------------------------------------------------------


def money(currency, minor):
    return {"currencyCode": currency, "units": str(minor // 100), "nanos": minor % 100 * 10_000_000}


def same_money(found, wanted):
    found = found or {}
    return (found.get("currencyCode") == wanted["currencyCode"]
            and int(found.get("units") or 0) == int(wanted["units"])
            and int(found.get("nanos") or 0) == wanted["nanos"])


def ours(item):
    return {"US": money("USD", item.cents), "IN": money("INR", item.rupees * 100)}


def buy_option(found):
    return next((option for option in (found or {}).get("purchaseOptions") or []
                 if option.get("purchaseOptionId") == PURCHASE_OPTION), None)


def play_differences(found, item):
    if found is None:
        return ["missing"]
    wrong = []
    listing = next((listing for listing in found.get("listings") or [] if listing.get("languageCode") == LOCALE), {})
    if listing.get("title") != item.name or listing.get("description") != GOOGLE_DESCRIPTION:
        wrong.append("en-US listing")
    option = buy_option(found)
    if option is None:
        return wrong + [f'purchase option "{PURCHASE_OPTION}"']
    buy = option.get("buyOption")
    if buy is None or buy.get("legacyCompatible") is not True or buy.get("multiQuantityEnabled"):
        wrong.append("buy option")
    configs = {config.get("regionCode"): config for config in option.get("regionalPricingAndAvailabilityConfigs") or []}
    for region, wanted in ours(item).items():
        config = configs.get(region) or {}
        if config.get("availability") != "AVAILABLE" or not same_money(config.get("price"), wanted):
            wrong.append(f"{region} price")
    if any(config.get("availability") != "AVAILABLE" for config in configs.values()):
        wrong.append("regions")
    if (option.get("newRegionsConfig") or {}).get("availability") != "AVAILABLE":
        wrong.append("new regions")
    return wrong


def play_upsert(item):
    converted = play("POST", "/pricing:convertRegionPrices", {"price": money("USD", item.cents)})
    version = (converted.get("regionVersion") or {}).get("version")
    if not version:
        raise SystemExit("Play's price conversion named no regions version; stopping")
    configs = {}
    for code, region in (converted.get("convertedRegionPrices") or {}).items():
        code = region.get("regionCode") or code
        configs[code] = {"regionCode": code, "price": region["price"], "availability": "AVAILABLE"}
    for code, price in ours(item).items():
        configs[code] = {"regionCode": code, "price": price, "availability": "AVAILABLE"}
    option = {
        "purchaseOptionId": PURCHASE_OPTION,
        "buyOption": {"legacyCompatible": True, "multiQuantityEnabled": False},
        "regionalPricingAndAvailabilityConfigs": [configs[code] for code in sorted(configs)],
    }
    other = converted.get("convertedOtherRegionsPrice") or {}
    if other.get("usdPrice") and other.get("eurPrice"):
        option["newRegionsConfig"] = {"usdPrice": other["usdPrice"], "eurPrice": other["eurPrice"],
                                      "availability": "AVAILABLE"}
    say(f"    {len(configs)} regions, regions version {version}")
    query = urllib.parse.urlencode({"allowMissing": "true", "updateMask": "listings,purchaseOptions",
                                    "regionsVersion.version": version})
    return play("PATCH", f"/onetimeproducts/{item.id}?{query}", {
        "packageName": BUNDLE,
        "productId": item.id,
        "listings": [{"languageCode": LOCALE, "title": item.name, "description": GOOGLE_DESCRIPTION}],
        "purchaseOptions": [option],
    })


def google(selected, dry_run, activate=False):
    check_copy()
    say(f"Google Play app {BUNDLE}")
    run, settled = Run(dry_run), 0
    for item in selected:
        say()
        say(f"{item.id}  {item.name}  US{dollars_text(item.cents)}  {rupees_text(item.rupees)}")
        before = run.writes
        found = play("GET", f"/oneTimeProducts/{item.id}", missing_ok=True)
        wrong = play_differences(found, item)
        if wrong:
            what = "create it" if found is None else f"update the {', '.join(wrong)}"
            written = run.write(f"{what}: US and IN at our prices, every other region at Play's conversion",
                                lambda: play_upsert(item))
            found = written if written is not None else found
        state = (buy_option(found) or {}).get("state")
        if state != "ACTIVE" and activate:
            run.write(f'activate the purchase option "{PURCHASE_OPTION}"', lambda: play(
                "POST", f"/oneTimeProducts/{item.id}/purchaseOptions:batchUpdateStates",
                {"requests": [{"activatePurchaseOptionRequest": {
                    "packageName": BUNDLE, "productId": item.id, "purchaseOptionId": PURCHASE_OPTION}}]}))
        elif state != "ACTIVE":
            say(f'  "{PURCHASE_OPTION}" stays inactive until a run with activate')
        if run.writes == before:
            say("  already there")
            settled += 1
    finish(run, settled, len(selected))


MODES = {"plan": plan, "apple": apple, "google": google}


def main(argv=None):
    parser = argparse.ArgumentParser(prog="packaging/talk_products.py",
                                     description="Create the talk time products in the stores.")
    parser.add_argument("mode", choices=sorted(MODES))
    parser.add_argument("--only", metavar="talk_30", help="one length only")
    parser.add_argument("--dry-run", action="store_true", help="print what would change, write nothing")
    parser.add_argument("--activate", action="store_true",
                        help="google only: activate the purchase options, which shows their price range on Play")
    args = parser.parse_args(argv)
    if args.activate and args.mode != "google":
        raise SystemExit("--activate is for google only")
    if args.activate:
        google(select(args.only), args.dry_run, activate=True)
    else:
        MODES[args.mode](select(args.only), args.dry_run)


if __name__ == "__main__":
    main()
