#!/usr/bin/env python3
#
# Writes the App Store listing from the repository through the App Store
# Connect API, so nobody pastes it by hand.
#
#   packaging/asc_listing.py check     check the repository's copy and art; no network
#   packaging/asc_listing.py promo     set the promotional text on the live version
#   packaging/asc_listing.py version   write the listing of version VER, which must be
#                                      in Prepare for Submission
#
#   --dry-run   print what would change and write nothing
#   --pictures-only
#               check and version only: the screenshots and nothing else, so no
#               metadata/version folder is needed and, for version, VER only
#               names the App Store version
#
# What it writes, all from the repository, for each locale that has a file in
# metadata/version/VER (en-US must be one; a locale with no file there, such
# as one added by hand, is never touched):
#
#   promo     promotionalText from metadata/version/VER/<locale>.json, on the
#             one version that is live on the App Store. Apple lets the
#             promotional text change at any time, without a review.
#   version   name and subtitle from metadata/app-info/<locale>.json (the app
#             info that goes out with VER), description and keywords from
#             metadata/version/VER/<locale>.json, and, for en-US only, each
#             screenshot set in SHOT_SETS, replaced in filename order. A set
#             whose folder does not exist yet is left as it is. A locale the
#             app info doesn't have yet is added, with its privacy policy
#             link too. Every locale but en-US also gets the file's
#             promotional text and links on the version, compared and written
#             like its description: when the app info gains a locale, Apple
#             can make the version's page for it itself, with none of them.
#             So the version's pages are read again after each locale the app
#             info gains, a page that is there is updated, and one that isn't
#             is added; a 409 for a page Apple made a moment later is updated
#             too. A run stopped part way finishes on the next one. Other
#             locales show en-US's screenshots.
#
# version refuses any version that is not in Prepare for Submission, so a
# version waiting for review, in review or live is never touched, and it
# refuses when the app info that goes with it cannot be edited. What's New is
# left to the release (asc_submit.py prepare). Every mode reads back what it
# wrote and fails when the store does not hold exactly that.
#
# Reads from the environment:
#
#   VER           the metadata/version folder, for example 1.35.24; for version,
#                 also the App Store version that is written
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH
#                 an App Store Connect team API key and the path of its .p8
#
# The requests, the paging and the state names are asc_submit.py's. The token
# is signed with openssl, as upload_play.py signs Google's, so this runs on a
# Linux runner with the standard library alone. Nothing printed names a
# person or a credential, and the upload URLs Apple hands out are never
# printed: this repository is public, and so are its CI logs.

import base64
import hashlib
import json
import os
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_submit
from asc_submit import APP, TOKEN_LIFETIME, TOKEN_REFRESH, call, env, every, states, version_key

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCALE = "en-US"
APP_INFO_JSON = os.path.join(ROOT, "metadata", "app-info", f"{LOCALE}.json")
VERSION_CREATE_FIELDS = ("description", "keywords", "promotionalText", "marketingUrl", "supportUrl")
APP_INFO_CREATE_FIELDS = ("name", "subtitle", "privacyPolicyUrl")
ASSETS = os.path.join(ROOT, "packaging", "store-assets", "app-store")

APP_INFO_LIMITS = {"name": 30, "subtitle": 30}
VERSION_LIMITS = {"description": 4000, "keywords": 100}
PROMO_LIMIT = 170

# Apple's display type for each set, the folder its art lives in, and the size
# the art is made at, upright; Apple takes it on its side as well.
SHOT_SETS = [
    ("APP_IPHONE_67", "iphone-6.9", (1320, 2868)),
    ("APP_IPAD_PRO_3GEN_129", "ipad-13", (2064, 2752)),
]
SHOTS_PER_SET = 10

LIVE = {"READY_FOR_SALE", "READY_FOR_DISTRIBUTION"}
EDITABLE_VERSION = {"PREPARE_FOR_SUBMISSION"}
EDITABLE_APP_INFO = {"PREPARE_FOR_SUBMISSION"}
DELIVERY_WAIT_SECONDS = 15 * 60
DELIVERY_POLL_SECONDS = 5
PUT_TRIES = 4


def b64url(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def raw_signature(der):
    """openssl's DER ECDSA signature as the 64 bytes of r and s a JWT carries."""
    if der[0] != 0x30:
        raise SystemExit("openssl returned a signature that is not DER")
    index = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        if der[index] != 0x02:
            raise SystemExit("openssl returned a signature that is not DER")
        length = der[index + 1]
        value = der[index + 2:index + 2 + length].lstrip(b"\0")
        if len(value) > 32:
            raise SystemExit("openssl returned a signature that is not P-256")
        parts.append(value.rjust(32, b"\0"))
        index += 2 + length
    return b"".join(parts)


_token, _minted = None, 0


def token():
    global _token, _minted
    now = int(time.time())
    if _token is None or now - _minted > TOKEN_REFRESH:
        header = {"alg": "ES256", "kid": env("ASC_KEY_ID"), "typ": "JWT"}
        claims = {"iss": env("ASC_ISSUER_ID"), "iat": now, "exp": now + TOKEN_LIFETIME,
                  "aud": "appstoreconnect-v1"}
        signing_input = f"{b64url(json.dumps(header).encode())}.{b64url(json.dumps(claims).encode())}"
        signed = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", env("ASC_KEY_PATH")],
            input=signing_input.encode(), capture_output=True,
        )
        if signed.returncode != 0:
            raise SystemExit("openssl could not sign the App Store Connect token with ASC_KEY_PATH")
        _token = f"{signing_input}.{b64url(raw_signature(signed.stdout))}"
        _minted = now
    return _token


# asc_submit.call signs every request with asc_submit.token, which needs PyJWT;
# this sends the same claims, signed without it.
asc_submit.token = token


def load(path):
    if not os.path.isfile(path):
        raise SystemExit(f"no {os.path.relpath(path, ROOT)}")
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def version_copy(locale=LOCALE):
    return load(os.path.join(ROOT, "metadata", "version", env("VER"), f"{locale}.json"))


def app_info_copy(locale=LOCALE):
    return load(os.path.join(ROOT, "metadata", "app-info", f"{locale}.json"))


def locales():
    """en-US, then every other locale metadata/version/VER has a file for."""
    version_copy()
    folder = os.path.join(ROOT, "metadata", "version", env("VER"))
    others = sorted(name[:-len(".json")] for name in os.listdir(folder)
                    if name.endswith(".json") and name != f"{LOCALE}.json")
    return [LOCALE, *others]


def label(text, locale):
    return text if locale == LOCALE else f"{text} {locale}"


def checked(copy, limits, source):
    for field, limit in limits.items():
        value = copy.get(field) or ""
        if not value.strip():
            raise SystemExit(f"{field} is empty in {source}")
        size = len(value.encode()) if field == "keywords" else len(value)
        if size > limit:
            unit = "bytes" if field == "keywords" else "characters"
            raise SystemExit(f"{field} is {size} {unit} in {source}, over Apple's limit of {limit}")
    return {field: copy[field] for field in limits}


def png_shape(path):
    """Width, height and whether the PNG can carry alpha, from its header."""
    with open(path, "rb") as handle:
        head = handle.read(33)
    if head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        raise SystemExit(f"{os.path.relpath(path, ROOT)} is not a PNG")
    width, height = struct.unpack(">II", head[16:24])
    return width, height, head[25] in (4, 6)


def local_sets():
    """Each set's files in upload order, or None when its folder is not there yet."""
    found = []
    for display, folder, size in SHOT_SETS:
        source = os.path.join(ASSETS, folder)
        if not os.path.isdir(source):
            found.append((display, folder, None))
            continue
        files = sorted(os.path.join(source, name) for name in os.listdir(source) if name.endswith(".png"))
        if not 1 <= len(files) <= SHOTS_PER_SET:
            raise SystemExit(f"{folder} has {len(files)} screenshots; Apple takes 1 to {SHOTS_PER_SET}")
        for path in files:
            width, height, alpha = png_shape(path)
            if (width, height) not in (size, size[::-1]):
                raise SystemExit(f"{folder}/{os.path.basename(path)} is {width}x{height}, "
                                 f"not {size[0]}x{size[1]} or {size[1]}x{size[0]}")
            if alpha:
                raise SystemExit(f"{folder}/{os.path.basename(path)} has an alpha channel, which Apple refuses")
        found.append((display, folder, files))
    return found


def md5_of(path):
    with open(path, "rb") as handle:
        return hashlib.md5(handle.read()).hexdigest()


def by_locale(localizations, what):
    """Each localization by its locale; en-US must be one of them."""
    found = {localization["attributes"].get("locale"): localization for localization in localizations}
    if LOCALE not in found:
        raise SystemExit(f"{what} has no {LOCALE} localization; stopping")
    return found


def version_localizations(version_id):
    return by_locale(every(f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations"),
                     "the version")


def patch(kind, item_id, attributes):
    call("PATCH", f"/v1/{kind}/{item_id}",
         {"data": {"type": kind, "id": item_id, "attributes": attributes}})


def report(label, wanted, current):
    for field, value in wanted.items():
        verdict = "already matches" if current.get(field) == value else "changes"
        print(f"  {label} {field:<16} {len(value):>5}  {verdict}")
    return differs(wanted, current)


def read_back(kind, item_id, wanted):
    held = call("GET", f"/v1/{kind}/{item_id}")["data"]["attributes"]
    wrong = sorted(field for field, value in wanted.items() if held.get(field) != value)
    if wrong:
        raise SystemExit(f"read back {kind}: {', '.join(wrong)} differ from what was sent")


# promo -----------------------------------------------------------------------


def live_version(versions):
    """The version people get from the App Store: the newest one Apple released.

    Apple leaves every version it ever released READY_FOR_SALE or
    READY_FOR_DISTRIBUTION in this API (28 of them on 7 Dec 2026), so a state
    alone can't tell which one is on sale. Only a newer release replaces one,
    so the highest version string among them is it. A version still waiting
    for or in review, or approved and not yet released, is in neither state.
    """
    released = sorted((version for version in versions if states(version) & LIVE),
                      key=lambda version: version_key(version["attributes"].get("versionString")))
    if not released:
        raise SystemExit("found no released App Store version; nothing was changed")
    newest = released[-1]
    if len(released) > 1 and (version_key(released[-2]["attributes"].get("versionString"))
                              == version_key(newest["attributes"].get("versionString"))):
        raise SystemExit("two released App Store versions share the newest version string; "
                         "nothing was changed")
    return newest, len(released)


def promo(dry_run):
    texts = {locale: promo_text(locale) for locale in locales()}
    version, released = live_version(
        every(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=200"))
    print(f"live version {version['attributes'].get('versionString')} {sorted(states(version))}, "
          f"the newest of {released} released")
    held = version_localizations(version["id"])
    missing = [locale for locale in texts if locale not in held]
    if missing:
        raise SystemExit(f"the live version has no {', '.join(missing)} localization; a version adds "
                         "one when app_store_version writes it. Nothing was changed.")
    changes = {locale: report(label("promo", locale), {"promotionalText": text}, held[locale]["attributes"])
               for locale, text in texts.items()}
    if dry_run:
        print("dry run: nothing was written")
        return
    if not any(changes.values()):
        print("the promotional text already matches; nothing to change")
        return
    for locale, change in changes.items():
        if change:
            patch("appStoreVersionLocalizations", held[locale]["id"], change)
            read_back("appStoreVersionLocalizations", held[locale]["id"], change)
    print("promotional text set and read back")


# version ---------------------------------------------------------------------


def editable_version():
    version = asc_submit.find_version()
    if not version:
        raise SystemExit(f"there is no App Store version {env('VER')} yet; the store release creates it. "
                         "Nothing was changed.")
    found = states(version)
    if not found <= EDITABLE_VERSION:
        raise SystemExit(f"version {env('VER')} is {sorted(found)}; only a version in Prepare for "
                         "Submission is edited. Nothing was changed.")
    return version


def app_info_states(app_info):
    return {app_info["attributes"].get(name) for name in ("state", "appStoreState")} - {None}


def editable_app_info():
    editable = [app_info for app_info in every(f"/v1/apps/{APP}/appInfos")
                if app_info_states(app_info) and app_info_states(app_info) <= EDITABLE_APP_INFO]
    if len(editable) != 1:
        raise SystemExit(f"found {len(editable)} app infos in Prepare for Submission, not one; "
                         "the name and subtitle can only change with a new version. Nothing was changed.")
    return editable[0]


def screenshot_sets(localization_id):
    return {shot_set["attributes"]["screenshotDisplayType"]: shot_set["id"] for shot_set in
            every(f"/v1/appStoreVersionLocalizations/{localization_id}/appScreenshotSets?limit=50")}


def shots_in(set_id):
    return every(f"/v1/appScreenshotSets/{set_id}/appScreenshots?limit=50")


def put_part(operation, chunk):
    """One of the upload operations Apple returns. The URL is presigned, so it
    is never printed."""
    request = urllib.request.Request(operation["url"], data=chunk, method=operation["method"])
    for header in operation.get("requestHeaders") or []:
        request.add_header(header["name"], header["value"])
    for attempt in range(1, PUT_TRIES + 1):
        try:
            with urllib.request.urlopen(request, timeout=300) as response:
                response.read()
            return
        except urllib.error.HTTPError as error:
            if error.code < 500 or attempt == PUT_TRIES:
                raise SystemExit(f"uploading a screenshot part failed with {error.code}")
        except urllib.error.URLError as error:
            if attempt == PUT_TRIES:
                raise SystemExit(f"uploading a screenshot part failed: {error.reason}")
        time.sleep(attempt * 5)


def upload_shot(set_id, folder, path):
    with open(path, "rb") as handle:
        data = handle.read()
    shot = call("POST", "/v1/appScreenshots", {"data": {
        "type": "appScreenshots",
        "attributes": {"fileName": f"{folder}-{os.path.basename(path)}", "fileSize": len(data)},
        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}},
    }})["data"]
    for operation in shot["attributes"].get("uploadOperations") or []:
        start = operation["offset"]
        put_part(operation, data[start:start + operation["length"]])
    patch("appScreenshots", shot["id"], {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()})
    return shot["id"]


def wait_delivered(shot_ids):
    deadline = time.time() + DELIVERY_WAIT_SECONDS
    waiting = list(shot_ids)
    while waiting:
        still = []
        for shot_id in waiting:
            delivery = call("GET", f"/v1/appScreenshots/{shot_id}")["data"]["attributes"].get(
                "assetDeliveryState") or {}
            if delivery.get("state") == "FAILED":
                codes = [error.get("code") for error in delivery.get("errors") or []]
                raise SystemExit(f"Apple could not process a screenshot: {codes}")
            if delivery.get("state") != "COMPLETE":
                still.append(shot_id)
        waiting = still
        if waiting:
            if time.time() > deadline:
                raise SystemExit(f"{len(waiting)} screenshot(s) still processing after "
                                 f"{DELIVERY_WAIT_SECONDS // 60} minutes")
            time.sleep(DELIVERY_POLL_SECONDS)


def replace_set(localization_id, set_id, display, folder, files):
    if set_id is None:
        set_id = call("POST", "/v1/appScreenshotSets", {"data": {
            "type": "appScreenshotSets",
            "attributes": {"screenshotDisplayType": display},
            "relationships": {"appStoreVersionLocalization": {
                "data": {"type": "appStoreVersionLocalizations", "id": localization_id}}},
        }})["data"]["id"]
    # Apple takes ten a set, so the old ones go first. The version is not live,
    # so a run that stops here leaves only its draft short, and a rerun fills it.
    for shot in shots_in(set_id):
        call("DELETE", f"/v1/appScreenshots/{shot['id']}")
    shot_ids = [upload_shot(set_id, folder, path) for path in files]
    wait_delivered(shot_ids)
    call("PATCH", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots",
         {"data": [{"type": "appScreenshots", "id": shot_id} for shot_id in shot_ids]})
    return set_id


def version_wanted(locale, copy, copy_file):
    """What the version holds for [locale]: en-US's description and keywords
    (its promotional text is promo's), and for any other locale every one of
    VERSION_CREATE_FIELDS its file gives."""
    if locale == LOCALE:
        return copy
    return {**copy, **{field: copy_file[field] for field in VERSION_CREATE_FIELDS if copy_file.get(field)}}


def differs(wanted, current):
    return {field: value for field, value in wanted.items() if current.get(field) != value}


def create(kind, parent_kind, parent_id, locale, source, fields):
    attributes = {"locale": locale, **{field: source[field] for field in fields if source.get(field)}}
    relation = {"appInfoLocalizations": "appInfo", "appStoreVersionLocalizations": "appStoreVersion"}[kind]
    return call("POST", f"/v1/{kind}", {"data": {
        "type": kind, "attributes": attributes,
        "relationships": {relation: {"data": {"type": parent_kind, "id": parent_id}}},
    }})["data"]["id"]


def add_version_page(version_id, locale, wanted):
    """Adds [locale]'s page to the version, or, when Apple answers that it has
    one already (it makes one when the app info gains the locale, and may
    list it only a moment later), updates that one."""
    try:
        return create("appStoreVersionLocalizations", "appStoreVersions", version_id, locale,
                      wanted, VERSION_CREATE_FIELDS)
    except SystemExit as stop:
        if " -> 409 " not in str(stop.code) or "DUPLICATE" not in str(stop.code):
            raise
    held = version_localizations(version_id).get(locale)
    if held is None:
        raise SystemExit(f"Apple says the version has {locale} already, but doesn't list it; stopping")
    print(f"  version  {locale} was there already; it is updated")
    change = differs(wanted, held["attributes"])
    if change:
        patch("appStoreVersionLocalizations", held["id"], change)
    return held["id"]


def plan_sets(localization_id, sets):
    """Prints what each screenshot set would change, and returns those with a folder."""
    remote_sets = screenshot_sets(localization_id)
    plan = []
    for display, folder, files in sets:
        set_id = remote_sets.get(display)
        current = shots_in(set_id) if set_id else []
        if files is None:
            print(f"  {display:<24} no {folder} folder in the repository yet; the {len(current)} there stay")
            continue
        same = [shot["attributes"].get("sourceFileChecksum") for shot in current] == [md5_of(p) for p in files]
        print(f"  {display:<24} " + (f"{len(files)} screenshot(s), already the repository's" if same else
                                     f"{len(current)} there -> {len(files)} from {folder}"))
        plan.append((display, folder, files, set_id, not same))
    return plan


def replace_sets(localization_id, plan):
    for index, (display, folder, files, set_id, changes) in enumerate(plan):
        if changes:
            plan[index] = (display, folder, files,
                           replace_set(localization_id, set_id, display, folder, files), changes)
            print(f"  {display:<24} {len(files)} screenshot(s) uploaded")


def read_back_sets(plan):
    for display, folder, files, set_id, _ in plan:
        held = shots_in(set_id)
        if ([shot["attributes"].get("sourceFileChecksum") for shot in held] != [md5_of(p) for p in files]
                or any((shot["attributes"].get("assetDeliveryState") or {}).get("state") != "COMPLETE"
                       for shot in held)):
            raise SystemExit(f"read back {display}: {len(held)} screenshot(s), not the {len(files)} "
                             f"from {folder} in order")
        print(f"  read back {display:<24} {len(held)} screenshot(s), in order")


def version_pictures(dry_run):
    """version's screenshots alone: no app info, no text, no new locale."""
    sets = local_sets()
    target = editable_version()
    held = version_localizations(target["id"])
    print(f"version {env('VER')} {sorted(states(target))}, pictures only")
    plan = plan_sets(held[LOCALE]["id"], sets)
    written = {(LOCALE, display) for display, _, files in sets if files}
    for locale in sorted(held):
        for display, set_id in sorted(screenshot_sets(held[locale]["id"]).items()):
            if (locale, display) not in written and (count := len(shots_in(set_id))):
                print(f"  {locale} {display}: {count} screenshot(s) there, left as they are")
    if dry_run:
        print("dry run: nothing was written")
        return
    replace_sets(held[LOCALE]["id"], plan)
    read_back_sets(plan)
    print(f"version {env('VER')}: {LOCALE} screenshots read back as sent; nothing else was written")


def version(dry_run, pictures_only=False):
    if pictures_only:
        return version_pictures(dry_run)
    wanted = locales()
    info_files = {locale: app_info_copy(locale) for locale in wanted}
    copy_files = {locale: version_copy(locale) for locale in wanted}
    info_copies = {locale: checked(info_files[locale], APP_INFO_LIMITS, f"metadata/app-info/{locale}.json")
                   for locale in wanted}
    copies = {locale: version_wanted(locale, checked(copy_files[locale], VERSION_LIMITS,
                                                     f"metadata/version/{env('VER')}/{locale}.json"),
                                     copy_files[locale])
              for locale in wanted}
    for locale in wanted:
        promo_text(locale)
    sets = local_sets()

    target = editable_version()
    app_info = editable_app_info()
    print(f"version {env('VER')} {sorted(states(target))}, app info {sorted(app_info_states(app_info))}")
    info_held = by_locale(every(f"/v1/appInfos/{app_info['id']}/appInfoLocalizations"), "the app info")
    copy_held = version_localizations(target["id"])

    info_changes = {}
    for locale in wanted:
        if locale in info_held:
            info_changes[locale] = report(label("app info", locale), info_copies[locale],
                                          info_held[locale]["attributes"])
        else:
            print(f"  app info {locale} is added")
        if locale in copy_held:
            report(label("version ", locale), copies[locale], copy_held[locale]["attributes"])
        elif locale in info_held:
            print(f"  version  {locale} is added")
        else:
            print(f"  version  {locale} is added, or updated if Apple makes it with the app info's")
    localization = copy_held[LOCALE]
    plan = plan_sets(localization["id"], sets)

    if dry_run:
        print("dry run: nothing was written")
        return
    info_ids, copy_ids = {}, {}
    for locale in wanted:
        if locale in info_held:
            info_ids[locale] = info_held[locale]["id"]
            if info_changes[locale]:
                patch("appInfoLocalizations", info_ids[locale], info_changes[locale])
        else:
            info_ids[locale] = create("appInfoLocalizations", "appInfos", app_info["id"], locale,
                                      info_files[locale], APP_INFO_CREATE_FIELDS)
            # Apple may have made the version's page for it just now.
            copy_held = version_localizations(target["id"])
        if locale in copy_held:
            copy_ids[locale] = copy_held[locale]["id"]
            change = differs(copies[locale], copy_held[locale]["attributes"])
            if change:
                patch("appStoreVersionLocalizations", copy_ids[locale], change)
        else:
            copy_ids[locale] = add_version_page(target["id"], locale, copies[locale])
    replace_sets(localization["id"], plan)

    for locale in wanted:
        read_back("appInfoLocalizations", info_ids[locale], info_copies[locale])
        read_back("appStoreVersionLocalizations", copy_ids[locale], copies[locale])
    read_back_sets(plan)
    print(f"version {env('VER')} ({', '.join(wanted)}): name, subtitle, description, keywords, the other "
          "locales' promotional text and links, and screenshots read back as sent")


def promo_text(locale=LOCALE):
    text = version_copy(locale).get("promotionalText") or ""
    if not text.strip():
        source = f"metadata/version/{env('VER')}" + ("" if locale == LOCALE else f"/{locale}.json")
        raise SystemExit(f"promotionalText is empty in {source}")
    if len(text) > PROMO_LIMIT:
        raise SystemExit(f"promotionalText is {len(text)} characters, over Apple's limit of {PROMO_LIMIT}")
    return text


def check_sets():
    for display, folder, files in local_sets():
        print(f"  {display:<24} " + (f"{len(files)} screenshot(s) from {folder}" if files else
                                     f"no {folder} folder yet; left as it is"))


def check(_dry_run, pictures_only=False):
    if pictures_only:
        check_sets()
        print("the App Store art is within Apple's limits")
        return
    checked(load(APP_INFO_JSON), APP_INFO_LIMITS, "metadata/app-info")
    checked(version_copy(), VERSION_LIMITS, f"metadata/version/{env('VER')}")
    promo_text()
    for locale in locales()[1:]:
        checked(app_info_copy(locale), APP_INFO_LIMITS, f"metadata/app-info/{locale}.json")
        checked(version_copy(locale), VERSION_LIMITS, f"metadata/version/{env('VER')}/{locale}.json")
        promo_text(locale)
    check_sets()
    print(f"metadata/version/{env('VER')} ({', '.join(locales())}) and the App Store art are within "
          "Apple's limits")


MODES = {"check": check, "promo": promo, "version": version}

if __name__ == "__main__":
    args = sys.argv[1:]
    dry = "--dry-run" in args
    pictures = "--pictures-only" in args
    args = [arg for arg in args if arg not in ("--dry-run", "--pictures-only")]
    if len(args) != 1 or args[0] not in MODES or (pictures and args[0] == "promo"):
        raise SystemExit(f"usage: packaging/asc_listing.py {'|'.join(MODES)} [--dry-run] [--pictures-only]")
    MODES[args[0]](dry, *([True] if pictures else []))
