#!/usr/bin/env python3
#
# Creates the ten talk time products (KAP-1007), one for each length from 5 h
# to 50 h in 5-hour steps, in App Store Connect and Google Play.
#
#   packaging/talk_products.py plan     the ids, names and prices; no network
#   packaging/talk_products.py apple    App Store Connect
#   packaging/talk_products.py google   Google Play
#   packaging/talk_products.py retire apple|google
#                                       delete the 18 half-hour lengths that
#                                       are no longer sold (see RETIRED)
#   packaging/talk_products.py screenshot <png-or-jpeg>
#                                       one App Review screenshot on each product
#   packaging/talk_products.py review   send the ten for App Review; sends only
#                                       with --send yes
#
#   --only talk_300  one length (talk_300, talk_600, ... talk_3000); not retire
#                    or review
#   --dry-run        read, print what would change, write nothing
#   --activate       google only: activate the purchase options, which shows
#                    their price range on the Play page; off until talk time
#                    goes on sale
#   --send yes       review only: the only value that sends. Without it, review
#                    writes nothing
#   --version 1.44.0 review only: which iOS version the first consumables join,
#                    when more than one is ready
#
# Each length costs its hours at HOUR_CENTS, less a cent, so it ends in .99:
# talk_300 is US$9.99, talk_1200 US$39.99 and talk_3000 US$99.99. India is set
# by hand in both stores at HOUR_RUPEES an hour, less one: ₹999, ₹3,999 and
# ₹9,999. Apple's own India prices give several lengths the same price, so they
# are not used.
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
#         India price beside ours, and, for all ten, the territories where at
#         Apple's own prices a longer length costs no more than a shorter one,
#         with their ten prices: one line per currency and set of prices, a
#         price marked = where it is the same as the shorter length's and <
#         where it is less, and how many territories have each.
#         screenshot then puts one App Review screenshot on each product, and
#         review sends the ten. review is the submit: do not also run the
#         store-release iOS submit, which would send the version on its own.
# google  for each length: a one-time product with one purchase option, "buy"
#         (a buy option, legacy compatible, no multi-quantity), the en-US
#         title and description, the US and India prices set to ours and
#         every other region at Play's conversion of the US price, new regions
#         included. The purchase option is activated only with --activate:
#         Play shows the price range of active products on the app's page.
#
# A second run changes nothing that is already right and says "already there"
# for each such product. A product that exists at another price is moved to
# ours, and the run says so ("reprice from ... to ...") and lists it at the
# end: talk_300 and talk_600 were first made at the old half-hour prices. The
# first failure stops the run with a non-zero exit.
#
# retire  deletes the 18 half-hour lengths that are no longer sold, the ids in
#         RETIRED and nothing else (never a list read from the store, never a
#         length in MINUTES). Deleting cannot be undone, so it first reads all
#         18 and stops before deleting any when one of them has been sent to
#         App Review, is in review or has been on sale: on Apple, any state but
#         MISSING_METADATA or READY_TO_SUBMIT; on Google, any purchase option
#         that is ACTIVE. A product that is already gone says "already gone".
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
import hashlib
import io
import json
import os
import re
import sys
import time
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
HOUR_CENTS = 200
# Rupees for an hour of talk time, set by hand in India on both stores.
HOUR_RUPEES = 200
MINUTES = tuple(range(300, 3001, 300))
# The half-hour lengths that are no longer sold, talk_30 to talk_570 less
# talk_300, which is still sold: a fixed list, deleted by "retire".
RETIRED = (30, 60, 90, 120, 150, 180, 210, 240, 270,
           330, 360, 390, 420, 450, 480, 510, 540, 570)
LOCALE = "en-US"
PURCHASE_OPTION = "buy"
PLAY_API = f"{upload_play.API}/applications/{BUNDLE}"

APPLE_DESCRIPTION = "Talk with Kapy. Kept until you use it."
GOOGLE_DESCRIPTION = ("Talk time with Kapy AI in Kapy Notes Pro. Added to the talk time you have, "
                      "and kept until you use it.")
REVIEW_NOTE = ("Talk time with Kapy AI for Kapy Notes Pro. Sign in with the review account, which owns Pro. "
               "Open Settings › Account & sync › Add-ons, tap Choose on Talk time, pick a length and tap Buy. "
               "It is added to the account's talk time, which is kept until it is used.")

# Apple: App Store Connect Help, In-App Purchase information. Google: OneTimeProductListing.
LIMITS = {"apple reference name": 64, "apple display name": 30, "apple description": 45,
          "apple review note": 4000, "google title": 55, "google description": 200}

APPLE_RIGHT = "The App Store Connect API key needs the Admin or App Manager role to create in-app purchases."
GOOGLE_RIGHT = ('The Play service account needs "Manage store presence" for the app '
                "(Play Console, Users and permissions).")
# Versions whose localizations cannot change until App Review is done with them.
IN_REVIEW = {"READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW"}
# InAppPurchaseV2 states (Apple's InAppPurchaseState) of a product that has never
# been sent to App Review: the only ones "retire" deletes. Every other state
# (WAITING_FOR_REVIEW, IN_REVIEW, APPROVED, REJECTED, DEVELOPER_ACTION_NEEDED,
# PENDING_BINARY_APPROVAL, REMOVED_FROM_SALE, DEVELOPER_REMOVED_FROM_SALE, ...)
# and a missing state stop the run.
NEVER_SUBMITTED = {"MISSING_METADATA", "READY_TO_SUBMIT"}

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
        raise SystemExit(f"--only takes one of talk_300, talk_600, ... talk_3000 (5-hour steps), not {only[:40]!r}")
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
        self.repriced = []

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
    if run.repriced:
        say(f"{'Would reprice' if run.dry_run else 'Repriced'} {len(run.repriced)}: {', '.join(run.repriced)}")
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


def amount_text(amount):
    """A price as Apple gives it, without its currency: 9900, 9.99."""
    return f"{amount.normalize():f}" if amount == amount.to_integral() else f"{amount:.2f}"


def not_rising_report(own, flat, currencies):
    """The lines that show, for each territory in [flat], its ten prices at
    Apple's own conversion: one line for territories with the same currency
    and the same prices. A price is marked = where it is the same as the
    shorter length's, < where it is less."""
    groups = {}
    for territory in flat:
        prices = tuple(prices.get(territory) for prices in own)
        groups.setdefault((currencies.get(territory) or "?", prices), []).append(territory)
    rows, kinds = [], {"same": 0, "less": 0}
    for (currency, prices), members in sorted(groups.items(), key=lambda group: (group[0][0], group[1])):
        cells, less, same = [], False, False
        for index, price in enumerate(prices):
            earlier = prices[index - 1] if index else None
            mark = ""
            if price is not None and earlier is not None and price < earlier:
                mark, less = "<", True
            elif price is not None and earlier is not None and price == earlier:
                mark, same = "=", True
            cells.append(mark + ("-" if price is None else amount_text(price)))
        kind = "less" if less else "same"
        kinds[kind] += len(members)
        rows.append((currency, cells, f"{kind}{' and same' if less and same else ''}", members))
    widths = [max(len(item.length), *(len(cells[index]) for _, cells, _, _ in rows))
              for index, item in enumerate(PRODUCTS)]
    lines = [f"  {kinds['same']} where a longer length costs the same as a shorter one, and no less; "
             f"{kinds['less']} where one costs less (= same as the length before it, < less)",
             "  " + "     " + "  ".join(f"{item.length:>{width}}" for item, width in zip(PRODUCTS, widths))]
    for currency, cells, kind, members in rows:
        lines.append(f"  {currency:<4} " + "  ".join(f"{cell:>{width}}" for cell, width in zip(cells, widths))
                     + f"  {kind}: {', '.join(members)}")
    return lines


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


def data_of(body):
    """One resource, or {} when the body is missing or Apple answered null.

    A missing to-one relationship comes back as {"data": null}. dict.get's
    default is not used when the key is present, so .get("data", {}) is None.
    """
    data = (body or {}).get("data")
    return data if isinstance(data, dict) else {}


def manual_price(schedule_id, territory):
    """The schedule's one current manual price in [territory], or None when
    there is none, or more than one."""
    found = asc("GET", f"/v1/inAppPurchasePriceSchedules/{schedule_id}/manualPrices"
                       f"?filter[territory]={territory}&include=inAppPurchasePricePoint&limit=200")
    prices = found.get("data") or []
    if len(prices) != 1 or prices[0]["attributes"].get("startDate") or prices[0]["attributes"].get("endDate"):
        return None
    point_id = data_of((prices[0].get("relationships") or {}).get("inAppPurchasePricePoint")).get("id")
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
    target = f"US{dollars_text(item.cents)} and {rupees_text(item.rupees)}"
    what = f"set the price to {target} in India, base territory USA"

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
    if schedule:
        if price_is(schedule["data"]["id"], item):
            return
        have = {territory: manual_price(schedule["data"]["id"], territory) for territory in wanted_prices(item)}
        was = " and ".join(price_text(territory, amount) for territory, amount in have.items()
                           if amount is not None)
        if was and was != target:
            what = f"reprice from {was} to {target} (India set by hand, base territory USA)"
            run.repriced.append(item.sku)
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
    listed = asc_all("/v1/territories?limit=200")
    territories = sorted(territory["id"] for territory in listed)
    currencies = {territory["id"]: (territory.get("attributes") or {}).get("currency") for territory in listed}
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
        for line in not_rising_report(own, flat, currencies) if flat else []:
            say(line)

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
    say("Next, still by hand until you run them: screenshot puts one App Review screenshot on each product, "
        "then review sends the ten. review sends only with --send yes.")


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


def money_text(price):
    price = price or {}
    units, nanos = int(price.get("units") or 0), int(price.get("nanos") or 0)
    if price.get("currencyCode") == "USD":
        return f"US{dollars_text(units * 100 + nanos // 10_000_000)}"
    if price.get("currencyCode") == "INR":
        return rupees_text(Decimal(units) + Decimal(nanos) / 10**9)
    return None


def play_now(found):
    """The US and India prices a product has now, as text."""
    configs = {config.get("regionCode"): config
               for config in (buy_option(found) or {}).get("regionalPricingAndAvailabilityConfigs") or []}
    return " and ".join(text for text in (money_text((configs.get(region) or {}).get("price"))
                                          for region in ("US", "IN")) if text)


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
            if found is not None and {"US price", "IN price"} & set(wrong):
                what += f" (reprice from {play_now(found)})"
                run.repriced.append(item.sku)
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


# Retire ---------------------------------------------------------------------------


def retired_ids():
    if set(RETIRED) & set(MINUTES):
        raise SystemExit("A length that is still sold is on the retire list; stopping")
    return [(f"talk_{minutes}", f"{BUNDLE}.talk_{minutes}") for minutes in RETIRED]


def retire_report(run, gone, deleted, total):
    say()
    say(f"{len(gone)} of {total} already gone")
    say(f"{'Would delete' if run.dry_run else 'Deleted'} {deleted}")
    if run.dry_run:
        say("Dry run: nothing was written.")


def retire_apple(dry_run):
    ids = retired_ids()
    iaps = {iap["attributes"]["productId"]: iap
            for iap in asc_all(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200")}
    say(f"App Store Connect app {APP}: retiring {len(ids)} half-hour lengths")
    found = [(sku, iaps[product_id]) for sku, product_id in ids if product_id in iaps]
    gone = [sku for sku, product_id in ids if product_id not in iaps]
    kept = [(sku, iap["attributes"].get("state")) for sku, iap in found
            if iap["attributes"].get("state") not in NEVER_SUBMITTED]
    if kept:
        for sku, state in kept:
            say(f"  {sku} is {state}")
        raise SystemExit(f"{len(kept)} of them have been submitted to App Review or on sale, and only a product "
                         f"that is {' or '.join(sorted(NEVER_SUBMITTED))} can be deleted. "
                         "Nothing was deleted; stopping")
    run = Run(dry_run)
    for sku, product_id in ids:
        if sku in gone:
            say(f"  {sku}: already gone")
    for sku, iap in found:
        run.write(f"delete {sku}", lambda: asc("DELETE", f"/v2/inAppPurchases/{iap['id']}", missing_ok=True))
    retire_report(run, gone, run.writes, len(ids))


def retire_google(dry_run):
    ids = retired_ids()
    say(f"Google Play app {BUNDLE}: retiring {len(ids)} half-hour lengths")
    found = {}
    for sku, product_id in ids:
        found[sku] = play("GET", f"/oneTimeProducts/{product_id}", missing_ok=True)
    live = [sku for sku, product in found.items()
            if any(option.get("state") == "ACTIVE" for option in (product or {}).get("purchaseOptions") or [])]
    if live:
        for sku in live:
            say(f"  {sku} has an active purchase option")
        raise SystemExit(f"{len(live)} of them have an active purchase option. Nothing was deleted; stopping")
    run = Run(dry_run)
    gone = [sku for sku, product in found.items() if product is None]
    for sku, product_id in ids:
        if found[sku] is None:
            say(f"  {sku}: already gone")
        else:
            run.write(f"delete {sku}", lambda: play("DELETE", f"/oneTimeProducts/{product_id}", missing_ok=True))
    retire_report(run, gone, run.writes, len(ids))


# App Review screenshot ----------------------------------------------------------

# iPhone screenshot sizes App Store Connect accepts for an app that supports
# them (screenshot specifications). Portrait only, and no alpha channel.
SCREENSHOT_SIZES = {(1179, 2556), (1206, 2622), (1260, 2736), (1290, 2796), (1320, 2868)}
# One product that never finishes must not eat the whole 30-minute job.
SCREENSHOT_WAIT_SECONDS = 150
SCREENSHOT_POLL_SECONDS = 5
# A version in one of these can be added to a draft. A sent one cannot.
SUBMITTABLE = {"PREPARE_FOR_SUBMISSION", "READY_TO_SUBMIT", "READY_FOR_REVIEW"}
JOINABLE = {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW"}
VERSION_SENT = {"WAITING_FOR_REVIEW", "IN_REVIEW"}
# A consumable that has been approved, even if it was later taken off sale,
# means these ten are not the first of their type.
APPROVED_CONSUMABLE = {"APPROVED", "DEVELOPER_REMOVED_FROM_SALE", "REMOVED_FROM_SALE"}
RULES = (
    "The first consumable has to be submitted with an iOS version. "
    "Once one consumable is approved, later ones can be submitted on their own.",
    "A platform can have two submissions in review at once: one with an app version, "
    "and one of items without an app version.",
    "Items are added to a draft, then the draft is sent. A sent submission takes no more items.",
)

ReviewPlan = collections.namedtuple(
    "ReviewPlan", "heading lines submission_id add_version version_id version_string iaps")


def png_size(data):
    """Width, height and whether the PNG has an alpha channel, or None."""
    if len(data) < 26 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        return None
    width, height = int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")
    alpha = data[25] in (4, 6)
    offset = 8
    while not alpha and offset + 8 <= len(data):
        length = int.from_bytes(data[offset:offset + 4], "big")
        kind = data[offset + 4:offset + 8]
        if kind == b"tRNS":
            alpha = True
        if kind == b"IEND" or length < 0 or offset + 12 + length > len(data):
            break
        offset += 12 + length
    return width, height, alpha


def jpeg_size(data):
    """Width and height of a JPEG, or None. A JPEG has no alpha channel."""
    if len(data) < 4 or data[:2] != b"\xff\xd8":
        return None
    offset = 2
    sof = {0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF}
    while offset + 1 < len(data):
        if data[offset] != 0xFF:
            return None
        while offset < len(data) and data[offset] == 0xFF:
            offset += 1
        if offset >= len(data):
            return None
        marker = data[offset]
        offset += 1
        if marker in (0xD8, 0xD9) or 0xD0 <= marker <= 0xD7:
            continue
        if offset + 2 > len(data):
            return None
        length = int.from_bytes(data[offset:offset + 2], "big")
        if length < 2 or offset + length > len(data):
            return None
        if marker in sof:
            if length < 7:
                return None
            height = int.from_bytes(data[offset + 3:offset + 5], "big")
            width = int.from_bytes(data[offset + 5:offset + 7], "big")
            return width, height, False
        offset += length
    return None


def read_screenshot(path):
    """The file's name, bytes and MD5, after refusing anything Apple would reject.

    Checked before any network call. The MD5 is the lowercase hex of the whole
    file, which is the checksum App Store Connect asks for on commit.
    """
    name = os.path.basename(path or "")
    suffix = os.path.splitext(name)[1].lower()
    if suffix not in (".png", ".jpg", ".jpeg") or not path or not os.path.isfile(path):
        raise SystemExit("screenshot takes a PNG or JPEG that exists. Nothing was written.")
    with open(path, "rb") as handle:
        data = handle.read()
    size = png_size(data) if suffix == ".png" else jpeg_size(data)
    if size is None:
        raise SystemExit("the file is not a PNG or JPEG. Nothing was written.")
    width, height, alpha = size
    if alpha:
        raise SystemExit("the screenshot has an alpha channel, which Apple refuses. Nothing was written.")
    if (width, height) not in SCREENSHOT_SIZES:
        raise SystemExit(f"the screenshot is {width}×{height}, not an iPhone size Apple accepts "
                         "(1179×2556, 1206×2622, 1260×2736, 1290×2796 or 1320×2868). Nothing was written.")
    return name, data, hashlib.md5(data).hexdigest()


def shot_state(attributes):
    state = (attributes or {}).get("assetDeliveryState")
    if isinstance(state, dict):
        return state.get("state")
    return state


def same_checksum(found, wanted):
    return (found or "").replace("-", "").lower() == wanted.lower()


def parts_cover(operations, size):
    """Whether the upload parts tile the file exactly, with no gap or overlap."""
    if not operations or size <= 0:
        return False
    covered = []
    for operation in operations:
        try:
            offset = int(operation.get("offset") or 0)
            length = int(operation.get("length") or 0)
        except (TypeError, ValueError):
            return False
        if not operation.get("url") or length <= 0 or offset < 0 or offset + length > size:
            return False
        covered.append((offset, offset + length))
    cursor = 0
    for start, end in sorted(covered):
        if start != cursor:
            return False
        cursor = end
    return cursor == size


def put_bytes(method, url, headers, data):
    """Upload one part. The URL can carry a signature, so it is never printed."""
    request = urllib.request.Request(url, data=data, method=method or "PUT")
    for header in headers:
        if not isinstance(header, dict):
            continue
        name, value = header.get("name"), header.get("value")
        if name and value is not None and name.lower() != "authorization":
            request.add_header(name, value)
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            response.read()
    except urllib.error.HTTPError as error:
        with error:
            error.read()
        raise SystemExit(f"PUT upload -> {error.code}") from None
    except Exception:
        raise SystemExit("PUT upload -> no answer") from None


def wait_complete(sku, shot_id):
    deadline = time.time() + SCREENSHOT_WAIT_SECONDS
    while True:
        found = asc("GET", f"/v1/inAppPurchaseAppStoreReviewScreenshots/{shot_id}")
        state = shot_state((found.get("data") or {}).get("attributes"))
        if state == "COMPLETE":
            return
        if state == "FAILED":
            raise SystemExit(f"{sku}: the App Review screenshot failed in App Store Connect. Stopping")
        if time.time() >= deadline:
            raise SystemExit(f"{sku}: the App Review screenshot is still {state or 'missing'} "
                             f"after {SCREENSHOT_WAIT_SECONDS}s. Stopping")
        time.sleep(SCREENSHOT_POLL_SECONDS)


def upload_screenshot(run, item, iap_id, name, data, checksum):
    found = asc("GET", f"/v2/inAppPurchases/{iap_id}/appStoreReviewScreenshot", missing_ok=True)
    current = (found or {}).get("data")
    attributes = (current or {}).get("attributes") or {}
    state = shot_state(attributes)
    same = current is not None and same_checksum(attributes.get("sourceFileChecksum"), checksum)
    if same and state == "COMPLETE":
        say("  already there")
        return True
    if same and state not in ("FAILED", "AWAITING_UPLOAD", "UPLOAD_COMPLETE", "COMPLETE"):
        say("  already uploading")
        if not run.dry_run:
            wait_complete(item.sku, current["id"])
        return True

    def action():
        if current is not None:
            asc("DELETE", f"/v1/inAppPurchaseAppStoreReviewScreenshots/{current['id']}")
        reserved = asc("POST", "/v1/inAppPurchaseAppStoreReviewScreenshots", {"data": {
            "type": "inAppPurchaseAppStoreReviewScreenshots",
            "attributes": {"fileName": name, "fileSize": len(data)},
            "relationships": {"inAppPurchaseV2": {"data": {"type": "inAppPurchases", "id": iap_id}}},
        }})["data"]
        operations = (reserved.get("attributes") or {}).get("uploadOperations") or []
        if not parts_cover(operations, len(data)):
            raise SystemExit(f"{item.sku}: App Store Connect did not give a complete upload. Stopping")
        for operation in sorted(operations, key=lambda item: int(item.get("offset") or 0)):
            offset = int(operation.get("offset") or 0)
            length = int(operation["length"])
            put_bytes(operation.get("method") or "PUT", operation["url"],
                      operation.get("requestHeaders") or [], data[offset:offset + length])
        asc("PATCH", f"/v1/inAppPurchaseAppStoreReviewScreenshots/{reserved['id']}", {"data": {
            "type": "inAppPurchaseAppStoreReviewScreenshots",
            "id": reserved["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": checksum},
        }})
        wait_complete(item.sku, reserved["id"])

    what = "upload the App Review screenshot" if current is None else "replace the App Review screenshot"
    run.write(what, action)
    return False


def screenshot(path, selected, dry_run):
    name, data, checksum = read_screenshot(path)
    width, height, _ = png_size(data) if name.lower().endswith(".png") else jpeg_size(data)
    say(f"screenshot {name}  {width}×{height}")
    iaps = {iap["attributes"]["productId"]: iap
            for iap in asc_all(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200")}
    missing = [item.sku for item in selected if item.id not in iaps]
    if missing:
        raise SystemExit(f"{', '.join(missing)} is not in App Store Connect. Nothing was written.")
    say(f"App Store Connect app {APP}: {len(iaps)} in-app purchases")
    run, settled = Run(dry_run), 0
    for item in selected:
        say()
        say(f"{item.id}  {item.name}")
        if upload_screenshot(run, item, iaps[item.id]["id"], name, data, checksum):
            settled += 1
    finish(run, settled, len(selected))


# App Review ---------------------------------------------------------------------


def rel_id(resource, name):
    data = ((resource.get("relationships") or {}).get(name) or {}).get("data")
    return data.get("id") if isinstance(data, dict) else None


def version_states(version):
    attributes = version.get("attributes") or {}
    return {attributes.get("appStoreState"), attributes.get("appVersionState")} - {None}


def newest_version(iap_id):
    versions = asc_all(f"/v2/inAppPurchases/{iap_id}/versions?limit=200")
    return max(versions, key=lambda version: version["attributes"].get("version") or 0, default=None)


def review_one(item, iap):
    """None when the product can be sent, otherwise why it cannot.

    A price or description that is merely different from this script's is
    printed and is not, by itself, a reason to stop.
    """
    if iap is None:
        return f"{item.sku} is not in App Store Connect"
    iap_id = iap["id"]
    if iap["attributes"].get("inAppPurchaseType") != "CONSUMABLE":
        return f"{item.sku} is not a consumable"
    shot = asc("GET", f"/v2/inAppPurchases/{iap_id}/appStoreReviewScreenshot", missing_ok=True)
    if shot_state(data_of(shot).get("attributes")) != "COMPLETE":
        return f"{item.sku} has no complete App Review screenshot"
    schedule = asc("GET", f"/v2/inAppPurchases/{iap_id}/iapPriceSchedule", missing_ok=True)
    schedule_id = data_of(schedule).get("id")
    price = manual_price(schedule_id, "USA") if schedule_id else None
    if price is None:
        return f"{item.sku} has no current USA price"
    wanted = Decimal(item.cents) / 100
    if price != wanted:
        say(f"  {item.sku} USA price is {price_text('USA', price)}, not {price_text('USA', wanted)}")
    version = newest_version(iap_id)
    state = (version or {}).get("attributes", {}).get("state")
    if version is None or state not in SUBMITTABLE:
        return f"{item.sku} has no version that can be submitted" + (f" ({state})" if state else "")
    localizations = asc_all(f"/v1/inAppPurchaseVersions/{version['id']}/localizations?limit=200")
    current = next((found for found in localizations if found["attributes"].get("locale") == LOCALE), None)
    description = ((current or {}).get("attributes") or {}).get("description") or ""
    if not description.strip():
        return f"{item.sku} has no en-US description"
    if description != APPLE_DESCRIPTION:
        say(f"  {item.sku} description differs from this script's")
    return None


def open_submissions(states):
    listed = asc_all(f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS"
                     f"&filter[state]={','.join(sorted(states))}&limit=200")
    return [submission for submission in listed if (submission.get("attributes") or {}).get("state") in states]


def held(submission_id):
    """App version ids and in-app purchase version ids on one submission."""
    versions, purchases, other = set(), set(), False
    for item in asc_all(f"/v1/reviewSubmissions/{submission_id}/items?include=appStoreVersion&limit=50"):
        version_id, purchase_id = rel_id(item, "appStoreVersion"), rel_id(item, "inAppPurchaseVersion")
        if version_id:
            versions.add(version_id)
        elif purchase_id:
            purchases.add(purchase_id)
        else:
            other = True
    return versions, purchases, other


def slot_holder(versions):
    """What holds the in-review slot: an app version's number, or items without one."""
    if not versions:
        return "items without a version"
    listed = asc_all(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=200")
    by_id = {version["id"]: (version.get("attributes") or {}).get("versionString") for version in listed}
    return ", ".join(f"iOS {by_id.get(version_id) or version_id}" for version_id in sorted(versions))


def review_plan(selected, version_name):
    iaps = {iap["attributes"]["productId"]: iap
            for iap in asc_all(f"/v1/apps/{APP}/inAppPurchasesV2?limit=200")}
    lacks, ready = [], []
    for item in selected:
        iap = iaps.get(item.id)
        problem = review_one(item, iap)
        if problem:
            lacks.append(problem)
        else:
            ready.append((item, newest_version(iap["id"])))
    if lacks:
        for line in lacks:
            say(f"  {line}")
        raise SystemExit(f"{len(lacks)} not ready for App Review. Nothing was written.")
    first = not any(iap["attributes"].get("inAppPurchaseType") == "CONSUMABLE"
                    and iap["attributes"].get("state") in APPROVED_CONSUMABLE for iap in iaps.values())
    # The slot these need must be free. The other slot may already be in review:
    # one submission with an app version, and one of items without.
    for submission in open_submissions(VERSION_SENT):
        versions, purchases, other = held(submission["id"])
        taken = other or (first and versions) or (not first and not versions)
        if taken:
            which = ("These are the first consumables, so they need the iOS version" if first else
                     "A consumable is already approved, so these ten go on their own")
            raise SystemExit(f"{which}. A review submission is already in review in the slot these need, "
                             f"held by {slot_holder(versions)}. A sent submission takes no more items. "
                             "Nothing was written.")
    unsent = open_submissions({"READY_FOR_REVIEW"})
    if len(unsent) > 1:
        raise SystemExit(f"{len(unsent)} unsent review submissions. Nothing was written.")
    submission_id = unsent[0]["id"] if unsent else None
    held_versions, held_purchases, held_other = held(submission_id) if submission_id else (set(), set(), False)
    if held_other:
        raise SystemExit("the unsent review submission holds something else. Nothing was written.")
    ours = {version["id"] for _, version in ready}
    if held_purchases - ours:
        raise SystemExit("the unsent review submission holds something other than these ten. Nothing was written.")
    if first:
        return review_with_version(version_name, ready, submission_id, held_versions, held_purchases)
    if held_versions:
        raise SystemExit("the unsent review submission already holds the app version. Send that one, or remove it, "
                         "before sending these on their own. Nothing was written.")
    add = [(item.sku, version["id"]) for item, version in ready if version["id"] not in held_purchases]
    lines = (["create an iOS review submission"] if submission_id is None else
             ["reuse the unsent review submission"])
    lines += [f"add {sku}" for sku, _ in add] + ["send it"]
    return ReviewPlan("A consumable is already approved, so these ten go on their own, with no app version.",
                      lines, submission_id, False, None, None, add)


def review_with_version(version_name, ready, submission_id, held_versions, held_purchases):
    listed = asc_all(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=200")
    if any(version_states(version) & VERSION_SENT for version in listed):
        raise SystemExit("an iOS version is already in review. A sent submission takes no more items. "
                         "Nothing was written.")
    joinable = [version for version in listed if version_states(version) and version_states(version) <= JOINABLE]
    if version_name:
        chosen = [version for version in joinable
                  if (version.get("attributes") or {}).get("versionString") == version_name]
        if len(chosen) != 1:
            raise SystemExit(f"no iOS version {version_name} is ready to take them. Nothing was written.")
        chosen = chosen[0]
    elif len(joinable) == 1:
        chosen = joinable[0]
    elif not joinable:
        raise SystemExit("no iOS version is ready to take the first consumables. Nothing was written.")
    else:
        names = ", ".join(sorted((version.get("attributes") or {}).get("versionString") or "?"
                                 for version in joinable))
        raise SystemExit(f"{len(joinable)} iOS versions are ready ({names}). Pass --version. Nothing was written.")
    version_id = chosen["id"]
    version_string = (chosen.get("attributes") or {}).get("versionString") or version_id
    if held_versions - {version_id}:
        raise SystemExit("the unsent review submission holds a different app version. Nothing was written.")
    if version_states(chosen) == {"READY_FOR_REVIEW"} and version_id not in held_versions:
        raise SystemExit(f"iOS {version_string} is ready for review, but no unsent submission holds it. "
                         "Nothing was written.")
    build = asc("GET", f"/v1/appStoreVersions/{version_id}/build", missing_ok=True)
    if not data_of(build).get("id"):
        raise SystemExit(f"iOS {version_string} has no build. Nothing was written.")
    add_version = version_id not in held_versions
    add = [(item.sku, version["id"]) for item, version in ready if version["id"] not in held_purchases]
    lines = (["create an iOS review submission"] if submission_id is None else
             ["reuse the unsent review submission"])
    if add_version:
        lines.append(f"add iOS {version_string}")
    lines += [f"add {sku}" for sku, _ in add] + ["send it"]
    return ReviewPlan(f"These are the first consumables, so they join iOS {version_string}.",
                      lines, submission_id, add_version, version_id, version_string, add)


def add_item(submission_id, relationship, type_name, item_id):
    asc("POST", "/v1/reviewSubmissionItems", {"data": {
        "type": "reviewSubmissionItems",
        "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": submission_id}},
            relationship: {"data": {"type": type_name, "id": item_id}},
        },
    }})


def review(selected, dry_run, send, version_name):
    for rule in RULES:
        say(rule)
    say()
    plan = review_plan(selected, version_name)
    say(plan.heading)
    if dry_run or not send:
        for line in plan.lines:
            say(f"  would {line}")
        say()
        if dry_run:
            say("Dry run: nothing was written.")
            say("Sending needs --send yes.")
            return
        raise SystemExit("Sending needs --send yes. Nothing was written.")
    submission_id = plan.submission_id
    if submission_id is None:
        say("  create an iOS review submission")
        submission_id = asc("POST", "/v1/reviewSubmissions", {"data": {
            "type": "reviewSubmissions",
            "attributes": {"platform": "IOS"},
            "relationships": {"app": {"data": {"type": "apps", "id": APP}}},
        }})["data"]["id"]
    else:
        say("  reuse the unsent review submission")
    if plan.add_version:
        say(f"  add iOS {plan.version_string}")
        add_item(submission_id, "appStoreVersion", "appStoreVersions", plan.version_id)
    for sku, version_id in plan.iaps:
        say(f"  add {sku}")
        add_item(submission_id, "inAppPurchaseVersion", "inAppPurchaseVersions", version_id)
    say("  send it")
    result = asc("PATCH", f"/v1/reviewSubmissions/{submission_id}", {"data": {
        "type": "reviewSubmissions", "id": submission_id, "attributes": {"submitted": True},
    }})
    say(f"Sent. {(result.get('data') or {}).get('attributes', {}).get('state')}")


MODES = {"plan": plan, "apple": apple, "google": google}


def main(argv=None):
    parser = argparse.ArgumentParser(prog="packaging/talk_products.py",
                                     description="Create the talk time products in the stores.")
    parser.add_argument("mode", choices=sorted((*MODES, "retire", "screenshot", "review")))
    parser.add_argument("store", nargs="?", help="retire: apple or google. screenshot: the PNG or JPEG")
    parser.add_argument("--only", metavar="talk_300", help="one length only")
    parser.add_argument("--dry-run", action="store_true", help="print what would change, write nothing")
    parser.add_argument("--activate", action="store_true",
                        help="google only: activate the purchase options, which shows their price range on Play")
    parser.add_argument("--send", metavar="yes", help="review only: send the submission; the only value is yes")
    parser.add_argument("--version", metavar="1.44.0",
                        help="review only: the iOS version the first consumables join, when more than one is ready")
    args = parser.parse_args(argv)
    if args.mode == "retire":
        if args.store not in ("apple", "google"):
            raise SystemExit("retire takes apple or google")
        if args.only or args.activate or args.send or args.version:
            raise SystemExit("retire takes neither --only, nor --activate, nor --send, nor --version")
        {"apple": retire_apple, "google": retire_google}[args.store](args.dry_run)
        return
    if args.mode == "screenshot":
        if not args.store:
            raise SystemExit("screenshot takes the PNG or JPEG")
        if args.activate or args.send or args.version:
            raise SystemExit("screenshot takes neither --activate, nor --send, nor --version")
        screenshot(args.store, select(args.only), args.dry_run)
        return
    if args.mode == "review":
        if args.store or args.only or args.activate:
            raise SystemExit("review takes neither a file, nor --only, nor --activate")
        if args.send is not None and args.send != "yes":
            raise SystemExit("review sends only with --send yes")
        review(select(None), args.dry_run, send=args.send == "yes", version_name=args.version)
        return
    if args.store:
        raise SystemExit(f"{args.mode} takes no store; only retire does")
    if args.send or args.version:
        raise SystemExit("--send and --version are for review only")
    if args.activate and args.mode != "google":
        raise SystemExit("--activate is for google only")
    if args.activate:
        google(select(args.only), args.dry_run, activate=True)
    else:
        MODES[args.mode](select(args.only), args.dry_run)


if __name__ == "__main__":
    main()
