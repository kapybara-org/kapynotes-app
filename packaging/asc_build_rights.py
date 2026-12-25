#!/usr/bin/env python3
#
# Read only, for KAP-982: prints the bundles and the entitlements App Store
# Connect records for each build number in BUILDS (space-separated), so we can
# see whether Sign in with Apple's entitlement reached the store.
#
# It sends GET requests only: get() is the one way out to Apple, and it
# refuses every other method. Nothing printed names a person or a credential.
#
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH   the team API key and its .p8
#   BUILDS                                    for example "94 95 97 104"

import json
import os
import sys
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc_listing  # noqa: E402  (signs the token with openssl, no PyJWT)
from asc_submit import API, APP, env  # noqa: E402

APPLE_SIGN_IN = "com.apple.developer.applesignin"


def get(path):
    request = urllib.request.Request(
        API + path, method="GET", headers={"Authorization": "Bearer " + asc_listing.token()}
    )
    if request.get_method() != "GET":
        raise SystemExit("this check only reads")
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            return response.status, json.loads(response.read().decode() or "{}")
    except urllib.error.HTTPError as error:
        body = error.read().decode()[:600]
        try:
            detail = "; ".join(
                f"{e.get('code')}: {e.get('detail') or e.get('title')}" for e in json.loads(body)["errors"]
            )
        except (ValueError, KeyError, TypeError):
            detail = body
        return error.code, {"error": detail}


def holds(value, key):
    if isinstance(value, dict):
        return key in value or any(holds(v, key) for v in value.values())
    if isinstance(value, list):
        return any(holds(v, key) for v in value)
    return isinstance(value, str) and key in value


def bundles_for(build_id):
    """Each place Apple documents a build's bundles, until one answers."""
    tried = []
    for path, label, key in (
        (f"/v1/builds/{build_id}?include=buildBundles&limit[buildBundles]=50",
         "GET /v1/builds/{id}?include=buildBundles", "included"),
        (f"/v1/builds/{build_id}/buildBundles?limit=50", "GET /v1/builds/{id}/buildBundles", "data"),
    ):
        status, body = get(path)
        tried.append(f"{label} -> {status}" + (f" ({body['error']})" if status != 200 else ""))
        if status == 200:
            return [b for b in body.get(key) or [] if b.get("type") == "buildBundles"], tried
    return None, tried


def main():
    numbers = env("BUILDS").split()
    verdicts = []
    for number in numbers:
        print(f"\n=== Build {number} ===")
        status, body = get(
            f"/v1/builds?filter[app]={APP}&filter[version]={number}"
            f"&filter[preReleaseVersion.platform]=IOS&include=preReleaseVersion&limit=5"
        )
        if status != 200:
            print(f"  GET /v1/builds -> {status} ({body['error']})")
            verdicts.append((number, "could not read the build"))
            continue
        versions = {v["id"]: v["attributes"].get("version") for v in body.get("included", [])
                    if v.get("type") == "preReleaseVersions"}
        if not body.get("data"):
            print("  no iOS build with this number")
            verdicts.append((number, "no such build"))
            continue
        for build in body["data"]:
            attributes = build["attributes"]
            pre = (build.get("relationships", {}).get("preReleaseVersion", {}).get("data") or {}).get("id")
            print(f"  version {versions.get(pre, '?')}, processing {attributes.get('processingState')}, "
                  f"uploaded {attributes.get('uploadedDate')}, expired {attributes.get('expired')}")
            bundles, tried = bundles_for(build["id"])
            for line in tried:
                print(f"  {line}")
            if bundles is None:
                verdicts.append((number, "Apple refused to show its bundles"))
                continue
            if not bundles:
                print("  Apple answered with no bundles")
                verdicts.append((number, "no bundles listed"))
                continue
            for bundle in bundles:
                b = bundle["attributes"]
                print(f"\n  bundle {b.get('bundleId')} ({b.get('bundleType')}, {b.get('fileName')})")
                entitlements = b.get("entitlements")
                print("  entitlements: " + ("(none recorded)" if not entitlements else ""))
                if entitlements:
                    for line in json.dumps(entitlements, indent=2, sort_keys=True).splitlines():
                        print(f"    {line}")
            app = [x for x in bundles if (x["attributes"].get("bundleType") or "") == "APP"] or bundles
            has = any(holds(x["attributes"].get("entitlements"), APPLE_SIGN_IN) for x in app)
            verdicts.append((number, f"{APPLE_SIGN_IN} {'PRESENT' if has else 'MISSING'} in the app bundle"))
    print("\n=== Summary ===")
    for number, verdict in verdicts:
        print(f"  build {number}: {verdict}")


if __name__ == "__main__":
    main()
