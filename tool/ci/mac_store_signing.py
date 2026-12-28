#!/usr/bin/env python3
"""One-off, never merged (KAP-973): what the App Store Connect key's account
holds for signing the Mac App Store copy. Only GET requests: it lists the
team's certificates, the Mac profiles and the bundle id, and changes nothing.

  mac_store_signing.py list <out.json> [--stop-if-full]
  mac_store_signing.py diff <before.json> <after.json>

Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH. Lines start with STORESIGN.
"""
import json
import os
import sys
import time
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
BUNDLE = "com.kapybara.kapynotes"
# The export signs the app with an Apple Distribution (or Mac App
# Distribution) certificate and the installer with a Mac Installer
# Distribution one. Apple refuses a new one of a type once the team holds its
# maximum; 3 is the lowest such maximum, so stop there before building.
NEEDED = {"DISTRIBUTION", "MAC_APP_DISTRIBUTION", "MAC_INSTALLER_DISTRIBUTION"}
FULL_AT = 3


def say(text):
    print(f"STORESIGN {text}", flush=True)


def token():
    import jwt

    now = int(time.time())
    with open(os.environ["ASC_KEY_PATH"]) as handle:
        key = handle.read()
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def get_all(path, params):
    auth = {"Authorization": "Bearer " + token()}
    url = API + path + "?" + urllib.parse.urlencode(params)
    data, included = [], []
    while url:
        with urllib.request.urlopen(urllib.request.Request(url, headers=auth), timeout=60) as response:
            page = json.loads(response.read().decode())
        data += page.get("data", [])
        included += page.get("included", [])
        url = page.get("links", {}).get("next")
    return data, included


def snapshot():
    certs, _ = get_all("/v1/certificates", {
        "limit": 200,
        "fields[certificates]": "name,displayName,certificateType,platform,expirationDate,serialNumber,activated"})
    profiles, included = get_all("/v1/profiles", {
        "limit": 200,
        "filter[profileType]": "MAC_APP_STORE,MAC_APP_DEVELOPMENT,MAC_APP_DIRECT",
        "include": "bundleId",
        "fields[profiles]": "name,profileType,profileState,expirationDate,createdDate,uuid,platform,bundleId",
        "fields[bundleIds]": "identifier,platform"})
    bundles, caps = get_all("/v1/bundleIds", {
        "limit": 200, "filter[identifier]": BUNDLE,
        "include": "bundleIdCapabilities",
        "fields[bundleIds]": "identifier,platform,name,seedId,bundleIdCapabilities"})
    ids = {b["id"]: b["attributes"]["identifier"] for b in included if b["type"] == "bundleIds"}
    return {
        "certificates": [{"id": c["id"], **{k: c["attributes"].get(k) for k in
                          ("name", "displayName", "certificateType", "platform", "expirationDate", "serialNumber", "activated")}}
                         for c in certs],
        "profiles": [{"id": p["id"], "bundle": ids.get(((p.get("relationships") or {}).get("bundleId") or {}).get("data", {}).get("id")),
                      **{k: p["attributes"].get(k) for k in
                         ("name", "profileType", "profileState", "expirationDate", "createdDate", "uuid", "platform")}}
                     for p in profiles],
        "bundleIds": [{"id": b["id"], **b["attributes"],
                       "capabilities": sorted(c["attributes"].get("capabilityType") for c in caps
                                              if c["type"] == "bundleIdCapabilities"
                                              and c["id"] in {r["id"] for r in b.get("relationships", {}).get("bundleIdCapabilities", {}).get("data", [])})}
                      for b in bundles if b["attributes"]["identifier"] == BUNDLE],
    }


def show_cert(c, label="certificate"):
    say(f"{label}: {c['certificateType']} | {c['displayName'] or c['name']} | platform {c['platform']} | expires {c['expirationDate']} | serial …{(c['serialNumber'] or '')[-6:]} | id {c['id']}")


def show_profile(p, label="profile"):
    say(f"{label}: {p['profileType']} | {p['name']} | {p['bundle']} | {p['profileState']} | created {p['createdDate']} | expires {p['expirationDate']} | uuid {p['uuid']}")


def main(argv):
    if argv[:1] == ["list"]:
        snap = snapshot()
        with open(argv[1], "w") as handle:
            json.dump(snap, handle, indent=1)
        counts = {}
        for c in snap["certificates"]:
            counts[c["certificateType"]] = counts.get(c["certificateType"], 0) + 1
            show_cert(c)
        for kind, n in sorted(counts.items()):
            say(f"count {kind}: {n}")
        for p in snap["profiles"]:
            show_profile(p)
        say(f"Mac profiles: {len(snap['profiles'])}")
        for b in snap["bundleIds"]:
            say(f"bundle id: {b['identifier']} | platform {b['platform']} | {b['name']} | capabilities {', '.join(b['capabilities']) or 'none'}")
        if not snap["bundleIds"]:
            say(f"bundle id: {BUNDLE} NOT REGISTERED")
        full = [k for k in NEEDED if counts.get(k, 0) >= FULL_AT]
        if "--stop-if-full" in argv and full:
            say(f"LIMIT FULL for {', '.join(sorted(full))}: stopping before the export, nothing made")
            return 3
        return 0
    if argv[:1] == ["diff"]:
        with open(argv[1]) as a, open(argv[2]) as b:
            before, after = json.load(a), json.load(b)
        made = 0
        for key, show in (("certificates", show_cert), ("profiles", show_profile)):
            old = {x["id"] for x in before[key]}
            new = {x["id"] for x in after[key]}
            for x in after[key]:
                if x["id"] not in old:
                    show(x, "MADE " + key[:-1])
                    made += 1
            for x in before[key]:
                if x["id"] not in new:
                    show(x, "GONE " + key[:-1])
        say(f"made by this run: {made}")
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
