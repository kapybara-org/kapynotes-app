#!/usr/bin/env python3
#
# Writes the App Store's in-app event and custom product pages from the
# repository through the App Store Connect API, and sends them to App Review
# as a step of their own.
#
#   packaging/asc_store_pages.py check    check the files; no network
#   packaging/asc_store_pages.py event    write the in-app event in metadata/events/
#   packaging/asc_store_pages.py pages    write the custom product pages in metadata/pages/
#   packaging/asc_store_pages.py submit   send the event and the pages to App Review
#                                         (--pages-only: the pages alone; the event is left as it is)
#   packaging/asc_store_pages.py status   print where the event and the pages stand
#   packaging/asc_store_pages.py withdraw take the pages' review submission back from Apple
#
#   --dry-run   event, pages, submit and withdraw print what they would do and write nothing
#
# event: metadata/events/EVENT.json names the event (its referenceName finds
# it again), its badge, purpose, priority, purchase requirement, deep link
# (Apple sends no event without one, and it must open the event's place in
# the app), text and two pictures. It starts at 00:00 on its start day in each territory's own time,
# as metadata/events/territory-zones.json gives it, ends "days" later at the
# same hour, and shows from "shownDaysBefore" days before. The start day is
# the file's "start" when the event is sent on "startIfSentOn", and one day
# later for each day (UTC) it is sent after that; START overrides it. Only territories where the app is available
# are scheduled. An event Apple already has under that name is updated, never
# made twice, and only while it is a draft or was rejected.
#
# pages: each metadata/pages/*.json is one page, found again by its name: its
# promotional text, its screenshots (files in packaging/store-assets/app-store,
# in that order, on en-US), and the search keywords it takes for each
# language. Apple offers a page only the words of the newest approved
# version's keyword field in each language, so a word it doesn't offer is
# named and left out. A page that is in review is left alone. A page Apple has
# approved but not shown in search is made visible.
#
# submit puts the event and every page's unsent version in one review
# submission and sends it, reusing a submission Apple holds unsent with
# nothing else in it. If Apple refuses an item, the items this run added are
# taken out again, so no half-filled submission is left behind. It refuses an event whose schedule isn't 00:00 on
# today's start day in every territory: run event again first.
#
# withdraw cancels the one review submission that holds the pages, only while
# it is WAITING_FOR_REVIEW and holds nothing but these pages' versions, each
# WAITING_FOR_REVIEW. It waits until Apple has finished the cancel and the
# pages can be edited again, then prints status. Pages in review, or already
# through, are left as they are. The event and its submission are never
# touched.
#
# Nothing here reads or writes an App Store version, its texts or any
# product. Every write is read back, and a run fails when Apple holds
# something other than what was sent. Nothing printed names a person or a
# credential, and the upload addresses Apple hands out are never printed.
#
# Reads from the environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (an App
# Store Connect team API key), and START (optional, YYYY-MM-DD).

import datetime
import glob
import hashlib
import os
import sys
import time
import urllib.parse
import zoneinfo

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_listing  # signs asc_submit's requests without PyJWT
from asc_submit import APP, call, every, optional

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EVENTS = os.path.join(ROOT, "metadata", "events")
PAGES = os.path.join(ROOT, "metadata", "pages")
ASSETS = asc_listing.ASSETS
LOCALE = asc_listing.LOCALE
ZONES = os.path.join(EVENTS, "territory-zones.json")

BADGES = {"LIVE_EVENT", "PREMIERE", "CHALLENGE", "COMPETITION", "NEW_SEASON", "MAJOR_UPDATE", "SPECIAL_EVENT"}
PURPOSES = {"APPROPRIATE_FOR_ALL_USERS", "ATTRACT_NEW_USERS", "KEEP_ACTIVE_USERS_INFORMED", "BRING_BACK_LAPSED_USERS"}
PRIORITIES = {"HIGH", "NORMAL"}
EVENT_TEXT_LIMITS = {"name": 30, "shortDescription": 50, "longDescription": 120}
EVENT_ART = {"card": ("EVENT_CARD", (1920, 1080), (3840, 2160)),
             "details": ("EVENT_DETAILS_PAGE", (1080, 1920), (2160, 3840))}
EVENT_ATTRIBUTES = ("badge", "purpose", "priority", "purchaseRequirement", "primaryLocale", "deepLink")
DEEP_LINK_SCHEME = "kapynotes://"
EVENT_EDITABLE = {"DRAFT", "READY_FOR_REVIEW", "REJECTED"}
EVENT_LONGEST_DAYS = 31
EVENT_SHOWN_EARLIEST_DAYS = 14
STARTS_WITHIN_HOURS = 48
PROMO_LIMIT = asc_listing.PROMO_LIMIT
SHOT_SIZES = {display: size for display, _folder, size in asc_listing.SHOT_SETS}
PAGE_EDITABLE = {"PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "REJECTED"}
PAGE_WITH_APPLE = {"WAITING_FOR_REVIEW", "IN_REVIEW", "ACCEPTED"}
PAGE_APPROVED = {"APPROVED"}
UNSENT_SUBMISSIONS = "READY_FOR_REVIEW,UNRESOLVED_ISSUES"
OPEN_SUBMISSIONS = "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES,CANCELING,COMPLETING"
CANCEL_WAIT_SECONDS = 15 * 60
CANCEL_POLL_SECONDS = 10


def rel(path):
    return os.path.relpath(path, ROOT)


def stop(message):
    raise SystemExit(message)


# files -----------------------------------------------------------------------


def event_files():
    files = sorted(glob.glob(os.path.join(EVENTS, "*.json")))
    files = [path for path in files if path != ZONES]
    if len(files) != 1:
        stop(f"metadata/events holds {len(files)} event files; one is sent at a time")
    return files[0]


def event_copy():
    path = event_files()
    event = asc_listing.load(path)
    for field in ("referenceName", "badge", "purpose", "priority", "purchaseRequirement", "primaryLocale", "deepLink",
                  "start", "startIfSentOn", "days", "shownDaysBefore", "localizations", "card", "details"):
        if field not in event:
            stop(f"{rel(path)} has no {field}")
    if event["badge"] not in BADGES:
        stop(f"{rel(path)}: badge {event['badge']} is not one of Apple's")
    link = event["deepLink"]
    if not isinstance(link, str) or not link.startswith(DEEP_LINK_SCHEME) or len(link) == len(DEEP_LINK_SCHEME) \
            or any(ch.isspace() for ch in link):
        stop(f"{rel(path)}: deepLink must be a {DEEP_LINK_SCHEME} link to the event's place in the app; "
             "Apple sends no event without one")
    if event["purpose"] not in PURPOSES or event["priority"] not in PRIORITIES:
        stop(f"{rel(path)}: purpose or priority is not one of Apple's")
    if not 1 <= int(event["days"]) <= EVENT_LONGEST_DAYS:
        stop(f"{rel(path)}: an event lasts 1 to {EVENT_LONGEST_DAYS} days")
    if not 0 <= int(event["shownDaysBefore"]) <= EVENT_SHOWN_EARLIEST_DAYS:
        stop(f"{rel(path)}: an event shows at most {EVENT_SHOWN_EARLIEST_DAYS} days before it starts")
    if event["primaryLocale"] not in event["localizations"]:
        stop(f"{rel(path)} has no text for its primary locale {event['primaryLocale']}")
    for locale, text in event["localizations"].items():
        for field, limit in EVENT_TEXT_LIMITS.items():
            value = text.get(field) or ""
            if not value.strip():
                stop(f"{rel(path)}: {locale} {field} is empty")
            if len(value) > limit:
                stop(f"{rel(path)}: {locale} {field} is {len(value)} characters, over Apple's {limit}")
    folder = os.path.splitext(path)[0]
    art = {}
    for key, (kind, smallest, largest) in EVENT_ART.items():
        picture = os.path.join(folder, event[key])
        width, height, alpha = asc_listing.png_shape(picture)
        if width * smallest[1] != height * smallest[0] or not (
                smallest[0] <= width <= largest[0] and smallest[1] <= height <= largest[1]):
            stop(f"{rel(picture)} is {width}x{height}; Apple takes {smallest[0]}x{smallest[1]} "
                 f"to {largest[0]}x{largest[1]}")
        if alpha:
            stop(f"{rel(picture)} has an alpha channel")
        art[kind] = picture
    event["art"] = art
    return event


def now():
    return datetime.datetime.now(datetime.timezone.utc)


def today():
    return now().date()


def start_day(event):
    raw = os.environ.get("START", "").strip()
    if raw:
        try:
            return datetime.date.fromisoformat(raw)
        except ValueError:
            stop(f"START {raw!r} is not a date like 2026-12-31")
    late = (today() - datetime.date.fromisoformat(event["startIfSentOn"])).days
    return datetime.date.fromisoformat(event["start"]) + datetime.timedelta(days=max(0, late))


def local_starts(schedule_list):
    """territory -> its event start in its own time zone."""
    table = zones()
    return {territory: moments[1].astimezone(zoneinfo.ZoneInfo(table[territory]))
            for territory, moments in by_territory(schedule_list).items()
            if territory in table and moments[1] is not None}


def zones():
    return asc_listing.load(ZONES)


def schedules(event, territories, day=None):
    """One schedule per distinct (shown, start, end) instant: 00:00 local on
    the start day in each territory, as UTC."""
    day = day or start_day(event)
    table = zones()
    unknown = sorted(set(territories) - set(table))
    if unknown:
        stop(f"metadata/events/territory-zones.json has no zone for {', '.join(unknown)}")
    groups = {}
    for territory in sorted(territories):
        zone = zoneinfo.ZoneInfo(table[territory])

        def at(date):
            return datetime.datetime.combine(date, datetime.time(0), zone).astimezone(datetime.timezone.utc)

        key = (at(day - datetime.timedelta(days=int(event["shownDaysBefore"]))), at(day),
               at(day + datetime.timedelta(days=int(event["days"]))))
        groups.setdefault(key, []).append(territory)
    starts = [start for _shown, start, _end in groups]
    if starts and max(starts) - min(starts) > datetime.timedelta(hours=STARTS_WITHIN_HOURS):
        stop(f"the local starts span more than {STARTS_WITHIN_HOURS} hours; territory-zones.json looks wrong")
    return [{"territories": names, "publishStart": iso(shown), "eventStart": iso(start), "eventEnd": iso(end)}
            for (shown, start, end), names in sorted(groups.items())]


def iso(moment):
    return moment.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def instant(text):
    return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).astimezone(datetime.timezone.utc)


def by_territory(schedule_list):
    """territory -> (shown, start, end), whatever way Apple groups or writes them."""
    found = {}
    for schedule in schedule_list or []:
        moments = tuple(instant(schedule[name]) if schedule.get(name) else None
                        for name in ("publishStart", "eventStart", "eventEnd"))
        for territory in schedule.get("territories") or []:
            found[territory] = moments
    return found


def page_copies():
    found = []
    for path in sorted(glob.glob(os.path.join(PAGES, "*.json"))):
        page = asc_listing.load(path)
        for field in ("name", "promotionalText", "screenshots", "keywords"):
            if field not in page:
                stop(f"{rel(path)} has no {field}")
        if len(page["promotionalText"]) > PROMO_LIMIT or not page["promotionalText"].strip():
            stop(f"{rel(path)}: promotionalText is empty or over {PROMO_LIMIT} characters")
        for display, files in page["screenshots"].items():
            if display not in SHOT_SIZES:
                stop(f"{rel(path)}: {display} is not a set this repository makes")
            if not 1 <= len(files) <= asc_listing.SHOTS_PER_SET:
                stop(f"{rel(path)}: {display} has {len(files)} screenshots; Apple takes 1 to 10")
            size = SHOT_SIZES[display]
            for name in files:
                picture = os.path.join(ASSETS, name)
                width, height, alpha = asc_listing.png_shape(picture)
                if (width, height) not in (size, size[::-1]) or alpha:
                    stop(f"{rel(picture)} is {width}x{height}{' with alpha' if alpha else ''}, "
                         f"not {size[0]}x{size[1]}")
        if LOCALE not in page["keywords"]:
            stop(f"{rel(path)} has no {LOCALE} keywords")
        for locale, words in page["keywords"].items():
            field = asc_listing.version_copy(locale)["keywords"].split(",") if os.environ.get("VER") else None
            if field is not None:
                missing = [word for word in words if word not in field]
                if missing:
                    stop(f"{rel(path)}: {locale} {', '.join(missing)} not in metadata/version/"
                         f"{os.environ['VER']}/{locale}.json")
        page["file"] = rel(path)
        found.append(page)
    if not found:
        stop("metadata/pages holds no page")
    names = [page["name"] for page in found]
    if len(set(names)) != len(names):
        stop("two pages share a name")
    taken = {}
    for page in found:
        for locale, words in page["keywords"].items():
            for word in words:
                if (locale, word) in taken:
                    stop(f"{locale} {word} is on both {taken[(locale, word)]} and {page['name']}")
                taken[(locale, word)] = page["name"]
    return found


def check(_dry_run):
    event = event_copy()
    print(f"event {event['referenceName']!r} ({event['badge']}, link {event['deepLink']}), "
          f"{len(event['localizations'])} locale(s), starting {start_day(event)} for {event['days']} days; pictures within Apple's sizes")
    sample = schedules(event, sorted(zones()))
    print(f"  {len(sample)} local start(s) across every territory in territory-zones.json")
    for page in page_copies():
        shots = ", ".join(f"{len(files)} {display}" for display, files in page["screenshots"].items())
        words = sum(len(words) for words in page["keywords"].values())
        print(f"page {page['name']!r}: promotional text {len(page['promotionalText'])}, {shots}, "
              f"{words} keyword(s) in {len(page['keywords'])} locale(s)")
    print("the event and the pages are within Apple's limits")


# uploads ---------------------------------------------------------------------


def upload(kind, attributes, relationship, path):
    """Reserves, sends and commits one picture; returns its id. Apple's upload
    addresses are never printed."""
    with open(path, "rb") as handle:
        data = handle.read()
    item = call("POST", f"/v1/{kind}", {"data": {
        "type": kind, "attributes": {**attributes, "fileSize": len(data)}, "relationships": relationship,
    }}, quiet=True)["data"]
    for operation in item["attributes"].get("uploadOperations") or []:
        start = operation["offset"]
        asc_listing.put_part(operation, data[start:start + operation["length"]])
    commit = {"uploaded": True}
    if kind == "appScreenshots":
        commit["sourceFileChecksum"] = hashlib.md5(data).hexdigest()
    asc_listing.patch(kind, item["id"], commit)
    return item["id"]


def wait_complete(kind, ids):
    deadline = time.time() + asc_listing.DELIVERY_WAIT_SECONDS
    waiting = list(ids)
    while waiting:
        still = []
        for item_id in waiting:
            state = (call("GET", f"/v1/{kind}/{item_id}")["data"]["attributes"].get("assetDeliveryState") or {})
            if state.get("state") == "FAILED":
                stop(f"Apple could not process a picture: {[e.get('code') for e in state.get('errors') or []]}")
            if state.get("state") != "COMPLETE":
                still.append(item_id)
        waiting = still
        if waiting:
            if time.time() > deadline:
                stop(f"{len(waiting)} picture(s) still processing after "
                     f"{asc_listing.DELIVERY_WAIT_SECONDS // 60} minutes")
            time.sleep(asc_listing.DELIVERY_POLL_SECONDS)


def art_name(kind, path):
    return f"{kind.lower()}-{asc_listing.md5_of(path)[:16]}.png"


# event -----------------------------------------------------------------------


def available_territories():
    availability = optional(f"/v1/apps/{APP}/appAvailabilityV2")
    if not availability:
        stop("the app has no availability; nothing was changed")
    rows = every(f"/v2/appAvailabilities/{availability['id']}/territoryAvailabilities"
                 f"?include=territory&limit=200")
    found = sorted({(row.get("relationships") or {}).get("territory", {}).get("data", {}).get("id")
                    for row in rows if (row.get("attributes") or {}).get("available")} - {None})
    if not found:
        stop("the app is available in no territory; nothing was changed")
    return found


def find_event(name):
    events = [item for item in every(f"/v1/apps/{APP}/appEvents?limit=200")
              if item["attributes"].get("referenceName") == name]
    if len(events) > 1:
        stop(f"{len(events)} events are named {name!r}; stopping")
    return events[0] if events else None


def event_localizations(event_id):
    return {item["attributes"].get("locale"): item for item in every(f"/v1/appEvents/{event_id}/localizations")}


def event_pictures(localization_id):
    return every(f"/v1/appEventLocalizations/{localization_id}/appEventScreenshots?limit=50")


def event_wanted(event, schedule):
    wanted = {field: event[field] for field in EVENT_ATTRIBUTES}
    wanted["territorySchedules"] = schedule
    return wanted


def event_changes(wanted, held):
    change = {field: value for field, value in wanted.items()
              if field != "territorySchedules" and held.get(field) != value}
    if by_territory(held.get("territorySchedules")) != by_territory(wanted["territorySchedules"]):
        change["territorySchedules"] = wanted["territorySchedules"]
    return change


def event_art_plan(event, pictures):
    """For each kind: (path, wanted file name, ids to delete, whether to upload)."""
    plan = []
    for kind, path in event["art"].items():
        name = art_name(kind, path)
        held = [item for item in pictures if item["attributes"].get("appEventAssetType") == kind]
        keep = [item for item in held if item["attributes"].get("fileName") == name
                and (item["attributes"].get("assetDeliveryState") or {}).get("state") == "COMPLETE"]
        if len(keep) == 1 and len(held) == 1:
            plan.append((kind, path, name, [], False))
        else:
            plan.append((kind, path, name, [item["id"] for item in held], True))
    return plan


def event(dry_run):
    copy = event_copy()
    territories = available_territories()
    schedule = schedules(copy, territories)
    first = min(instant(item["eventStart"]) for item in schedule)
    print(f"event {copy['referenceName']!r}: {len(territories)} territories in {len(schedule)} local start(s), "
          f"the first {iso(first)}, each {copy['days']} days, shown {copy['shownDaysBefore']} day(s) before")
    wanted = event_wanted(copy, schedule)
    held = find_event(copy["referenceName"])
    if held:
        state = held["attributes"].get("eventState")
        if state not in EVENT_EDITABLE:
            stop(f"the event is {state}; only a draft or a rejected event is changed. Nothing was changed.")
        change = event_changes(wanted, held["attributes"])
        print(f"  event is there ({state}); " + (f"changes: {', '.join(sorted(change))}" if change else
                                                  "its settings already match"))
        texts = event_localizations(held["id"])
    else:
        change, texts = wanted, {}
        print("  event is added: " + ", ".join(f"{field} {wanted[field]}" for field in EVENT_ATTRIBUTES))
    text_changes = {}
    for locale, text in copy["localizations"].items():
        current = texts.get(locale)
        diff = asc_listing.differs(text, current["attributes"] if current else {})
        text_changes[locale] = diff
        print(f"  {locale} text " + ("is added" if not current else
                                     (f"changes: {', '.join(sorted(diff))}" if diff else "already matches")))
    pictures = event_pictures(texts[LOCALE]["id"]) if LOCALE in texts else []
    art = event_art_plan(copy, pictures)
    for kind, path, _name, _old, needed in art:
        print(f"  {kind:<20} " + (f"{rel(path)} is uploaded" if needed else "already this repository's"))
    if dry_run:
        print("dry run: nothing was written")
        return

    if held:
        event_id = held["id"]
        if change:
            asc_listing.patch("appEvents", event_id, change)
    else:
        event_id = call("POST", "/v1/appEvents", {"data": {
            "type": "appEvents", "attributes": {"referenceName": copy["referenceName"], **wanted},
            "relationships": {"app": {"data": {"type": "apps", "id": APP}}},
        }})["data"]["id"]
        print(f"  event made: {event_id}")
    texts = event_localizations(event_id)
    ids = {}
    for locale, text in copy["localizations"].items():
        if locale in texts:
            ids[locale] = texts[locale]["id"]
            diff = asc_listing.differs(text, texts[locale]["attributes"])
            if diff:
                asc_listing.patch("appEventLocalizations", ids[locale], diff)
        else:
            ids[locale] = call("POST", "/v1/appEventLocalizations", {"data": {
                "type": "appEventLocalizations", "attributes": {"locale": locale, **text},
                "relationships": {"appEvent": {"data": {"type": "appEvents", "id": event_id}}},
            }})["data"]["id"]
    art = event_art_plan(copy, event_pictures(ids[LOCALE]))
    uploaded = []
    for kind, path, name, old, needed in art:
        if not needed:
            continue
        for item_id in old:
            call("DELETE", f"/v1/appEventScreenshots/{item_id}")
        uploaded.append(upload("appEventScreenshots", {"fileName": name, "appEventAssetType": kind},
                               {"appEventLocalization": {"data": {"type": "appEventLocalizations",
                                                                  "id": ids[LOCALE]}}}, path))
        print(f"  {kind:<20} uploaded")
    wait_complete("appEventScreenshots", uploaded)

    read = call("GET", f"/v1/appEvents/{event_id}")["data"]["attributes"]
    if event_changes(wanted, read):
        stop(f"read back the event: {', '.join(sorted(event_changes(wanted, read)))} differ from what was sent")
    for locale, text in copy["localizations"].items():
        asc_listing.read_back("appEventLocalizations", ids[locale], text)
    pictures = event_pictures(ids[LOCALE])
    for kind, path in copy["art"].items():
        mine = [item for item in pictures if item["attributes"].get("appEventAssetType") == kind]
        if (len(mine) != 1 or mine[0]["attributes"].get("fileName") != art_name(kind, path)
                or (mine[0]["attributes"].get("assetDeliveryState") or {}).get("state") != "COMPLETE"):
            stop(f"read back the event's {kind}: not the one picture from {rel(path)}")
    print(f"event {copy['referenceName']!r} ({read.get('eventState')}): settings, schedule, text and both "
          "pictures read back as sent; nothing was sent for review")


# pages -----------------------------------------------------------------------


def find_pages():
    return {item["attributes"].get("name"): item for item in every(f"/v1/apps/{APP}/appCustomProductPages?limit=200")}


def page_versions(page_id):
    return every(f"/v1/appCustomProductPages/{page_id}/appCustomProductPageVersions?limit=200")


def newest(versions, states):
    found = [item for item in versions if item["attributes"].get("state") in states]
    return max(found, key=lambda item: int(item["attributes"].get("version") or 0)) if found else None


def page_localizations(version_id):
    return {item["attributes"].get("locale"): item for item in
            every(f"/v1/appCustomProductPageVersions/{version_id}/appCustomProductPageLocalizations?limit=200")}


def page_sets(localization_id):
    return {item["attributes"]["screenshotDisplayType"]: item["id"] for item in
            every(f"/v1/appCustomProductPageLocalizations/{localization_id}/appScreenshotSets?limit=50")}


OFFERED = {}


def offered_keywords(locale):
    """The words Apple lets a page take in [locale], as {word: keyword id}."""
    cache = OFFERED
    if locale not in cache:
        rows = every(f"/v1/apps/{APP}/searchKeywords?filter[platform]=IOS"
                     f"&filter[locale]={urllib.parse.quote(locale)}&limit=200")
        cache[locale] = {keyword_word(row["id"]): row["id"] for row in rows}
    return cache[locale]


def offered_ids(locale, words):
    """(keyword ids for the words Apple offers, the words it doesn't)."""
    offered = offered_keywords(locale)
    ids = {offered[word.strip().lower()] for word in words if word.strip().lower() in offered}
    return ids, [word for word in words if word.strip().lower() not in offered]


def keyword_word(keyword_id):
    """Apple's keyword ids name the word; anything else stays as it is, so it
    matches no word and is reported."""
    return urllib.parse.unquote(str(keyword_id)).strip().lower()


def assigned_keywords(localization_id):
    return {row["id"] for row in
            every(f"/v1/appCustomProductPageLocalizations/{localization_id}/relationships/searchKeywords?limit=200")}


def page_plan(page, held, version):
    """What a page needs, printed, as a dict the write step follows."""
    texts = page_localizations(version["id"]) if version else {}
    locales = [LOCALE, *sorted(set(page["keywords"]) - {LOCALE})]
    plan = {"texts": {}, "sets": {}, "keywords": {}, "unknown": {}}
    for locale in locales:
        current = texts.get(locale)
        diff = asc_listing.differs({"promotionalText": page["promotionalText"]},
                                   current["attributes"] if current else {})
        plan["texts"][locale] = diff
        print(f"  {locale:<8} promotional text " + ("is added" if not current else
                                                    ("changes" if diff else "already matches")))
    sets = page_sets(texts[LOCALE]["id"]) if LOCALE in texts else {}
    for display, files in page["screenshots"].items():
        paths = [os.path.join(ASSETS, name) for name in files]
        current = asc_listing.shots_in(sets[display]) if display in sets else []
        same = [shot["attributes"].get("sourceFileChecksum") for shot in current] == [
            asc_listing.md5_of(path) for path in paths]
        plan["sets"][display] = (paths, sets.get(display), not same)
        print(f"  {display:<24} " + (f"{len(paths)} screenshot(s), already these" if same else
                                     f"{len(current)} there -> {len(paths)}: {', '.join(files)}"))
    for locale in locales:
        offered = offered_keywords(locale)
        words = page["keywords"].get(locale, [])
        ids, unknown = offered_ids(locale, words)
        current = assigned_keywords(texts[locale]["id"]) if locale in texts else set()
        plan["keywords"][locale] = (ids, current)
        plan["unknown"][locale] = unknown
        print(f"  {locale:<8} keywords: {len(ids)} of {len(words)} offered by Apple"
              + (f" ({len(ids - current)} to add, {len(current - ids)} to take off)" if ids != current
                 else ", already assigned")
              + (f"; not offered: {', '.join(unknown)}" if unknown else ""))
        if unknown and not offered:
            print(f"  {locale:<8} Apple offers this language no keyword through the API")
        elif unknown:
            sample = sorted(offered)[:3]
            print(f"  {locale:<8} Apple's words here look like: {', '.join(sample)}")
    return plan


def write_page(page, held, version, plan):
    if held is None:
        page_id = call("POST", "/v1/appCustomProductPages", {
            "data": {"type": "appCustomProductPages", "attributes": {"name": page["name"]},
                     "relationships": {
                         "app": {"data": {"type": "apps", "id": APP}},
                         "appCustomProductPageVersions": {"data": [
                             {"type": "appCustomProductPageVersions", "id": "${new-version}"}]}}},
            "included": [
                {"type": "appCustomProductPageVersions", "id": "${new-version}",
                 "relationships": {"appCustomProductPageLocalizations": {"data": [
                     {"type": "appCustomProductPageLocalizations", "id": "${new-localization}"}]}}},
                {"type": "appCustomProductPageLocalizations", "id": "${new-localization}",
                 "attributes": {"locale": LOCALE, "promotionalText": page["promotionalText"]}},
            ]})["data"]["id"]
        print(f"  page made: {page_id}")
        version = newest(page_versions(page_id), PAGE_EDITABLE)
        if version is None:
            stop(f"page {page['name']!r} was made, but Apple lists no version of it to edit")
    elif version is None:
        version = call("POST", "/v1/appCustomProductPageVersions", {"data": {
            "type": "appCustomProductPageVersions",
            "relationships": {"appCustomProductPage": {"data": {"type": "appCustomProductPages",
                                                                "id": held["id"]}}},
        }})["data"]
        print(f"  a new version of the page is made: {version['id']}")
    texts = page_localizations(version["id"])
    ids = {}
    for locale in plan["texts"]:
        if locale in texts:
            ids[locale] = texts[locale]["id"]
            diff = asc_listing.differs({"promotionalText": page["promotionalText"]}, texts[locale]["attributes"])
            if diff:
                asc_listing.patch("appCustomProductPageLocalizations", ids[locale], diff)
        else:
            ids[locale] = call("POST", "/v1/appCustomProductPageLocalizations", {"data": {
                "type": "appCustomProductPageLocalizations",
                "attributes": {"locale": locale, "promotionalText": page["promotionalText"]},
                "relationships": {"appCustomProductPageVersion": {"data": {
                    "type": "appCustomProductPageVersions", "id": version["id"]}}},
            }})["data"]["id"]
    sets = page_sets(ids[LOCALE])
    for display, files in page["screenshots"].items():
        paths = [os.path.join(ASSETS, name) for name in files]
        current = asc_listing.shots_in(sets[display]) if display in sets else []
        if [shot["attributes"].get("sourceFileChecksum") for shot in current] == [
                asc_listing.md5_of(path) for path in paths]:
            continue
        set_id = sets.get(display)
        if set_id is None:
            set_id = call("POST", "/v1/appScreenshotSets", {"data": {
                "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": display},
                "relationships": {"appCustomProductPageLocalization": {"data": {
                    "type": "appCustomProductPageLocalizations", "id": ids[LOCALE]}}},
            }})["data"]["id"]
        for shot in current:
            call("DELETE", f"/v1/appScreenshots/{shot['id']}")
        shot_ids = [upload("appScreenshots", {"fileName": f"page-{os.path.basename(os.path.dirname(path))}-"
                                                          f"{os.path.basename(path)}"},
                           {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}, path)
                    for path in paths]
        wait_complete("appScreenshots", shot_ids)
        call("PATCH", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots",
             {"data": [{"type": "appScreenshots", "id": shot_id} for shot_id in shot_ids]})
        print(f"  {display:<24} {len(paths)} screenshot(s) uploaded")
    for locale, (wanted, _before) in plan["keywords"].items():
        current = assigned_keywords(ids[locale])
        extra, missing = sorted(current - wanted), sorted(wanted - current)
        path = f"/v1/appCustomProductPageLocalizations/{ids[locale]}/relationships/searchKeywords"
        if extra:
            call("DELETE", path, {"data": [{"type": "appKeywords", "id": item} for item in extra]})
        if missing:
            call("POST", path, {"data": [{"type": "appKeywords", "id": item} for item in missing]})
    if version.get("attributes", {}).get("deepLink"):
        asc_listing.patch("appCustomProductPageVersions", version["id"], {"deepLink": None})
    return version["id"], ids


def read_back_page(page, version_id, ids, plan):
    if call("GET", f"/v1/appCustomProductPageVersions/{version_id}")["data"]["attributes"].get("deepLink"):
        stop(f"read back {page['name']!r}: the page has a deep link")
    for locale, localization_id in ids.items():
        asc_listing.read_back("appCustomProductPageLocalizations", localization_id,
                              {"promotionalText": page["promotionalText"]})
        if assigned_keywords(localization_id) != plan["keywords"][locale][0]:
            stop(f"read back {page['name']!r} {locale}: its keywords are not the ones sent")
    sets = page_sets(ids[LOCALE])
    for display, files in page["screenshots"].items():
        held = asc_listing.shots_in(sets[display]) if display in sets else []
        paths = [os.path.join(ASSETS, name) for name in files]
        if ([shot["attributes"].get("sourceFileChecksum") for shot in held] != [asc_listing.md5_of(p) for p in paths]
                or any((shot["attributes"].get("assetDeliveryState") or {}).get("state") != "COMPLETE"
                       for shot in held)):
            stop(f"read back {page['name']!r} {display}: not the {len(paths)} screenshots in order")


def pages(dry_run):
    copies = page_copies()
    held_pages = find_pages()
    work = []
    for page in copies:
        held = held_pages.get(page["name"])
        versions = page_versions(held["id"]) if held else []
        with_apple = newest(versions, PAGE_WITH_APPLE)
        if with_apple:
            print(f"page {page['name']!r}: {with_apple['attributes'].get('state')} with Apple; left as it is")
            continue
        version = newest(versions, PAGE_EDITABLE)
        approved = newest(versions, PAGE_APPROVED)
        if held and approved and not version:
            visible = held["attributes"].get("visible")
            print(f"page {page['name']!r}: approved" + ("" if visible else "; it is made visible in search"))
            print(f"  its url: {held['attributes'].get('url')}")
            work.append((page, held, None, None, not visible))
            continue
        print(f"page {page['name']!r}: " + ("is made" if not held else
                                            f"version {version['attributes'].get('version')} "
                                            f"{version['attributes'].get('state')}" if version else
                                            "a new version is made"))
        work.append((page, held, version, page_plan(page, held, version), False))
    if dry_run:
        print("dry run: nothing was written")
        return
    for page, held, version, plan, show in work:
        if plan is None:
            if show:
                asc_listing.patch("appCustomProductPages", held["id"], {"visible": True})
                asc_listing.read_back("appCustomProductPages", held["id"], {"visible": True})
                print(f"page {page['name']!r}: visible in search, read back")
            continue
        version_id, ids = write_page(page, held, version, plan)
        read_back_page(page, version_id, ids, plan)
        left = {locale: words for locale, words in plan["unknown"].items() if words}
        print(f"page {page['name']!r}: text, screenshots and keywords read back as sent"
              + (f"; not offered, so not assigned: {left}" if left else "") + "; nothing was sent for review")


# submit and status -----------------------------------------------------------


def submit_items(pages_only=False):
    """(kind, id, label) for the event and each page's unsent version."""
    items = []
    copy = event_copy()
    held = None if pages_only else find_event(copy["referenceName"])
    if pages_only:
        print(f"event {copy['referenceName']!r} is left as it is (pages only)")
    elif held is None:
        stop("the event isn't in App Store Connect yet; run event first. Nothing was sent.")
    state = held["attributes"].get("eventState") if held else None
    if pages_only:
        pass
    elif state in {"DRAFT", "READY_FOR_REVIEW", "REJECTED"}:
        starts = local_starts(held["attributes"].get("territorySchedules"))
        if not starts:
            stop("the event has no schedule; run event first. Nothing was sent.")
        day = start_day(copy)
        wrong = sorted(territory for territory, moment in starts.items()
                       if moment.date() != day or moment.time() != datetime.time(0))
        if wrong:
            stop(f"the event doesn't start at 00:00 on {day} in {len(wrong)} territories "
                 f"({', '.join(wrong[:5])}); run event again. Nothing was sent.")
        first = min(moment.astimezone(datetime.timezone.utc) for moment in starts.values())
        if first <= now():
            stop(f"the event's first start {iso(first)} has passed; run event again. Nothing was sent.")
        items.append(("appEvent", held["id"], f"event {copy['referenceName']!r} ({state}, first start {iso(first)})"))
    else:
        print(f"event {copy['referenceName']!r} is {state}; it isn't sent again")
    held_pages = find_pages()
    for page in page_copies():
        held = held_pages.get(page["name"])
        if held is None:
            stop(f"page {page['name']!r} isn't in App Store Connect yet; run pages first. Nothing was sent.")
        version = newest(page_versions(held["id"]), PAGE_EDITABLE)
        if version is None:
            print(f"page {page['name']!r} has no unsent version; it isn't sent")
            continue
        items.append(("appCustomProductPageVersion", version["id"],
                      f"page {page['name']!r} version {version['attributes'].get('version')}"))
    return items


def submission_holds(submission_id):
    rows = every(f"/v1/reviewSubmissions/{submission_id}/items?limit=50"
                 f"&include=appEvent,appCustomProductPageVersion,appStoreVersion")
    held = []
    for row in rows:
        found = [(kind, link["data"].get("id")) for kind, link in (row.get("relationships") or {}).items()
                 if isinstance(link, dict) and isinstance(link.get("data"), dict)]
        held.extend(found or [("something else", row.get("id"))])
    return held


def submit(dry_run, pages_only=False):
    items = submit_items(pages_only)
    if not items:
        print("nothing to send")
        return
    for _kind, _item_id, name in items:
        print(f"  sends {name}")
    unsent = [item for item in every(f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS"
                                     f"&filter[state]={UNSENT_SUBMISSIONS}&limit=200")
              if item["attributes"].get("state") in UNSENT_SUBMISSIONS.split(",")]
    if len(unsent) > 1:
        stop(f"{len(unsent)} unsent review submissions; stopping. Nothing was sent.")
    reuse = None
    if unsent:
        holds = submission_holds(unsent[0]["id"])
        ours = {(kind, item_id) for kind, item_id, _name in items}
        if any(pair not in ours for pair in holds):
            stop("an unsent review submission holds something else (perhaps an app version); stopping. "
                 "Nothing was sent.")
        reuse = (unsent[0]["id"], holds)
        print(f"  reuses review submission {reuse[0]} ({unsent[0]['attributes'].get('state')}), "
              f"holding {len(holds)} of these")
    if dry_run:
        print("dry run: nothing was sent")
        return
    if reuse:
        submission_id, holds = reuse
    else:
        submission_id = call("POST", "/v1/reviewSubmissions", {"data": {
            "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
            "relationships": {"app": {"data": {"type": "apps", "id": APP}}},
        }})["data"]["id"]
        holds = []
    added = []
    try:
        for kind, item_id, _name in items:
            if (kind, item_id) in holds:
                continue
            plural = {"appEvent": "appEvents", "appCustomProductPageVersion": "appCustomProductPageVersions"}[kind]
            added.append(call("POST", "/v1/reviewSubmissionItems", {"data": {
                "type": "reviewSubmissionItems",
                "relationships": {
                    "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": submission_id}},
                    kind: {"data": {"type": plural, "id": item_id}},
                },
            }})["data"]["id"])
    except SystemExit as refused:
        for item_id in added:
            call("DELETE", f"/v1/reviewSubmissionItems/{item_id}")
        print(f"Apple refused an item; the {len(added)} item(s) this run added were taken out again and "
              f"review submission {submission_id} is left unsent and empty of them. Nothing was sent.")
        raise refused
    if sorted(submission_holds(submission_id)) != sorted((kind, item_id) for kind, item_id, _n in items):
        stop(f"review submission {submission_id} doesn't hold exactly the event and pages; it is left unsent")
    result = call("PATCH", f"/v1/reviewSubmissions/{submission_id}", {"data": {
        "type": "reviewSubmissions", "id": submission_id, "attributes": {"submitted": True},
    }})["data"]["attributes"].get("state")
    print(f"review submission {submission_id}: {result}")
    time.sleep(10)
    status(False)


def status(_dry_run):
    copy = event_copy()
    held = find_event(copy["referenceName"])
    print(f"event {copy['referenceName']!r}: " + (held["attributes"].get("eventState") if held else "not made"))
    held_pages = find_pages()
    for page in page_copies():
        found = held_pages.get(page["name"])
        if not found:
            print(f"page {page['name']!r}: not made")
            continue
        versions = sorted(page_versions(found["id"]), key=lambda item: int(item["attributes"].get("version") or 0))
        states = ", ".join(f"{item['attributes'].get('version')} {item['attributes'].get('state')}"
                           for item in versions)
        print(f"page {page['name']!r}: {states}; visible {found['attributes'].get('visible')}")
    for submission in every(f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS"
                            f"&filter[state]={OPEN_SUBMISSIONS}&limit=200"):
        kinds = sorted({kind for kind, _id in submission_holds(submission["id"])})
        print(f"review submission {submission['id']}: {submission['attributes'].get('state')}, "
              f"holding {', '.join(kinds) or 'nothing'}")


def page_submission():
    """(submission, {version id: (page name, state)}) for the open review
    submission that holds a page, or (None, those versions) when none does."""
    held_pages = find_pages()
    versions = {}
    for page in page_copies():
        found = held_pages.get(page["name"])
        if found is None:
            stop(f"page {page['name']!r} isn't in App Store Connect; nothing was changed")
        for version in page_versions(found["id"]):
            versions[version["id"]] = (page["name"], version["attributes"].get("state"))
    holding = []
    for submission in every(f"/v1/reviewSubmissions?filter[app]={APP}&filter[platform]=IOS"
                            f"&filter[state]={OPEN_SUBMISSIONS}&limit=200"):
        holds = submission_holds(submission["id"])
        if any(kind == "appCustomProductPageVersion" for kind, _id in holds):
            holding.append((submission, holds))
    if len(holding) > 1:
        stop(f"{len(holding)} open review submissions hold a page; stopping. Nothing was changed.")
    if not holding:
        return None, None, versions
    return holding[0][0], holding[0][1], versions


def withdraw(dry_run):
    submission, holds, versions = page_submission()
    if submission is None:
        states = sorted({state for _name, state in versions.values()})
        print(f"no open review submission holds a page (their versions: {', '.join(states)}); "
              "they are through or not sent, so there is nothing to take back. Nothing was changed.")
        status(False)
        return
    submission_id = submission["id"]
    state = submission["attributes"].get("state")
    others = sorted({kind for kind, _id in holds if kind != "appCustomProductPageVersion"})
    if others:
        stop(f"review submission {submission_id} holds {', '.join(others)} beside the pages; it is not "
             "taken back. Nothing was changed.")
    strangers = [item_id for _kind, item_id in holds if item_id not in versions]
    if strangers:
        stop(f"review submission {submission_id} holds a page version that isn't one of metadata/pages'; "
             "it is not taken back. Nothing was changed.")
    held = {item_id: versions[item_id] for _kind, item_id in holds}
    for item_id, (name, version_state) in sorted(held.items(), key=lambda item: item[1]):
        print(f"  page {name!r}: {version_state}, in review submission {submission_id} ({state})")
    if state != "WAITING_FOR_REVIEW" or any(s != "WAITING_FOR_REVIEW" for _n, s in held.values()):
        status(False)
        stop(f"review submission {submission_id} is {state}; only a submission whose pages all still wait "
             "for review is taken back. Nothing was changed.")
    if dry_run:
        print(f"dry run: review submission {submission_id} would be taken back; nothing was changed")
        return
    call("PATCH", f"/v1/reviewSubmissions/{submission_id}", {"data": {
        "type": "reviewSubmissions", "id": submission_id, "attributes": {"canceled": True},
    }})
    print(f"review submission {submission_id}: cancel asked")
    deadline = time.time() + CANCEL_WAIT_SECONDS
    while True:
        found = optional(f"/v1/reviewSubmissions/{submission_id}")
        now_state = found["attributes"].get("state") if found else "GONE"
        page_states = {item_id: call("GET", f"/v1/appCustomProductPageVersions/{item_id}")["data"]
                       ["attributes"].get("state") for item_id in held}
        print(f"  submission {now_state}, pages {', '.join(sorted(set(page_states.values())))}")
        if now_state not in ("WAITING_FOR_REVIEW", "CANCELING", "COMPLETING", "COMPLETE", "GONE"):
            stop(f"review submission {submission_id} went to {now_state} while being taken back")
        moved = sorted(s for s in page_states.values() if s not in PAGE_EDITABLE | {"WAITING_FOR_REVIEW"})
        if moved:
            stop(f"a page went to {', '.join(moved)} while being taken back")
        if now_state in ("COMPLETE", "GONE") and all(s in PAGE_EDITABLE for s in page_states.values()):
            break
        if time.time() > deadline:
            stop(f"the cancel did not finish within {CANCEL_WAIT_SECONDS // 60} minutes")
        time.sleep(CANCEL_POLL_SECONDS)
    print(f"review submission {submission_id} taken back; the pages can be edited and sent again")
    status(False)
    if page_submission()[0] is not None:
        stop("an open review submission still holds a page")


MODES = {"check": check, "event": event, "pages": pages, "submit": submit, "status": status,
         "withdraw": withdraw}

if __name__ == "__main__":
    args = sys.argv[1:]
    dry = "--dry-run" in args
    only = "--pages-only" in args
    args = [arg for arg in args if arg not in ("--dry-run", "--pages-only")]
    if len(args) != 1 or args[0] not in MODES or (only and args[0] != "submit"):
        raise SystemExit(f"usage: packaging/asc_store_pages.py {'|'.join(MODES)} [--dry-run] "
                         "(submit also takes --pages-only)")
    if only:
        submit(dry, pages_only=True)
    else:
        MODES[args[0]](dry)
