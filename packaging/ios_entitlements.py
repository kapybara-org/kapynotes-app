#!/usr/bin/env python3
#
# Carries every entitlement the iOS app and its extensions ask for into the
# App Store build, and proves it before the upload (KAP-982).
#
#   packaging/ios_entitlements.py sign <Runner.xcarchive>   before -exportArchive
#   packaging/ios_entitlements.py check <kapy-ios.ipa>      after the export
#   packaging/ios_entitlements.py wanted                    print what each bundle asks for
#
# release.sh archives the iOS app unsigned (CODE_SIGNING_ALLOWED=NO), so that
# a fresh runner never mints a development certificate. An unsigned archive
# carries no entitlements, and -exportArchive keeps only the entitlements
# already in a signature: it adds the profile's own (application-identifier,
# the team identifier, beta-reports-active, get-task-allow) and drops the
# rest. That is how Sign in with Apple left every App Store build from 1.35.51
# to 1.36.0 beta 5. sign gives every bundle in the archive an ad hoc
# signature, inside out, each app and extension with the entitlements file
# its target names, so the export has them to carry over. The export then
# signs everything again with the distribution certificate.
#
# check unpacks the exported IPA and compares the signed entitlements of each
# app and extension with what its target asks for. A missing or different
# entitlement, a bundle no target builds, or a target with entitlements whose
# bundle is not in the IPA stops the build with an error naming the bundle and
# the entitlement.
#
# What a bundle asks for comes from Xcode: each target of ios/Runner.xcodeproj,
# Release, for iphoneos, matched to a bundle by PRODUCT_BUNDLE_IDENTIFIER. The
# file is CODE_SIGN_ENTITLEMENTS, with $(VAR) and ${VAR} expanded from that
# target's build settings and $(AppIdentifierPrefix) and
# $(TeamIdentifierPrefix) as the team ID and a dot, as Xcode expands them. A
# variable it can't expand stops the build. A target without the setting asks
# for nothing. sign and check need a Mac; the rest runs anywhere, and
# packaging/test_ios_entitlements.py covers it on Linux.

import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT = os.path.join(ROOT, "ios", "Runner.xcodeproj")
SIGNED_WRAPPERS = ("app", "appex")
CODE_SUFFIXES = (".app", ".appex", ".framework", ".xpc", ".dylib")
VARIABLE = re.compile(r"\$\((\w+)(?::[^)]*)?\)|\$\{(\w+)\}")


class Refused(Exception):
    pass


def build_settings():
    out = subprocess.run(
        ["xcodebuild", "-project", PROJECT, "-alltargets", "-configuration", "Release",
         "-sdk", "iphoneos", "-showBuildSettings", "-json"],
        check=True, capture_output=True, text=True,
    ).stdout
    return parse_settings(out)


def parse_settings(out):
    """Every target entry in xcodebuild's output, from as many top-level JSON
    arrays as it printed, skipping any other line around them."""
    decoder, entries, done = json.JSONDecoder(), [], 0
    for start in re.finditer(r"^\[", out, re.M):
        if start.start() < done:
            continue
        try:
            value, end = decoder.raw_decode(out, start.start())
        except ValueError:
            continue
        if isinstance(value, list) and value and all(
                isinstance(entry, dict) and isinstance(entry.get("buildSettings"), dict) for entry in value):
            entries += value
            done = end
    if not entries:
        raise Refused("xcodebuild -showBuildSettings -json printed no build settings")
    return entries


def target_name(entry):
    return entry.get("target") or entry["buildSettings"].get("TARGET_NAME") or "?"


def listing(targets):
    """One line per entry xcodebuild listed: name, wrapper, bundle id, entitlements file."""
    lines = []
    for entry in targets:
        settings = entry["buildSettings"]
        lines.append(f"  {target_name(entry)}: {settings.get('WRAPPER_EXTENSION') or 'no wrapper'}, "
                     f"{settings.get('PRODUCT_BUNDLE_IDENTIFIER') or 'no bundle id'}, "
                     f"{settings.get('CODE_SIGN_ENTITLEMENTS') or 'no entitlements file'}")
    return "\n".join(lines)


def expand(value, settings, where):
    if isinstance(value, str):
        def one(match):
            name = match.group(1) or match.group(2)
            if name in ("AppIdentifierPrefix", "TeamIdentifierPrefix"):
                team = settings.get("DEVELOPMENT_TEAM", "")
                if not team:
                    raise Refused(f"{where} uses $({name}), but its target sets no DEVELOPMENT_TEAM")
                return team + "."
            if name not in settings:
                raise Refused(f"{where} uses $({name}), which is not a build setting of its target")
            return settings[name]
        return VARIABLE.sub(one, value)
    if isinstance(value, list):
        return [expand(item, settings, where) for item in value]
    if isinstance(value, dict):
        return {key: expand(item, settings, where) for key, item in value.items()}
    return value


def wanted_from(targets):
    """{bundle id: {target, product, file, entitlements}} from -showBuildSettings -json.

    xcodebuild may list one target more than once (it lists Runner twice on
    Xcode 27). Entries that agree count once; any difference stops it."""
    wanted = {}
    for entry in targets:
        settings = entry["buildSettings"]
        if settings.get("WRAPPER_EXTENSION") not in SIGNED_WRAPPERS:
            continue
        bundle_id = settings.get("PRODUCT_BUNDLE_IDENTIFIER")
        target = target_name(entry)
        if not bundle_id:
            raise Refused(f"target {target} builds an .{settings['WRAPPER_EXTENSION']} but sets no "
                          "PRODUCT_BUNDLE_IDENTIFIER")
        relative = settings.get("CODE_SIGN_ENTITLEMENTS", "").strip()
        entitlements = {}
        if relative:
            path = relative if os.path.isabs(relative) else os.path.join(settings.get("SRCROOT", ""), relative)
            if not os.path.isfile(path):
                raise Refused(f"target {target} names {relative}, which does not exist")
            with open(path, "rb") as handle:
                entitlements = expand(plistlib.load(handle), settings, relative)
        found = {
            "target": target,
            "product": settings.get("FULL_PRODUCT_NAME", target),
            "file": relative or None,
            "entitlements": entitlements,
        }
        earlier = wanted.get(bundle_id)
        if earlier is None:
            wanted[bundle_id] = found
        elif earlier != found:
            differs = ", ".join(f"{key} {earlier[key]!r} against {found[key]!r}"
                                for key in found if earlier[key] != found[key])
            raise Refused(f"two entries build {bundle_id} differently: {differs}")
    if not wanted:
        raise Refused("no app or extension target found in ios/Runner.xcodeproj")
    return wanted


def bundle_id_of(bundle):
    with open(os.path.join(bundle, "Info.plist"), "rb") as handle:
        return plistlib.load(handle).get("CFBundleIdentifier")


def signed_bundles(top):
    """Every app and extension at or under top, top first."""
    found = []
    for folder, dirs, _files in os.walk(top):
        for name in sorted(dirs):
            if name.endswith((".app", ".appex")):
                found.append(os.path.join(folder, name))
    if top.endswith(".app"):
        found.insert(0, top)
    return found


def code_inside_out(app):
    """Every piece of code under app that gets its own signature, deepest first."""
    pieces = []
    for folder, dirs, files in os.walk(app):
        for name in dirs + files:
            if name.endswith(CODE_SUFFIXES):
                pieces.append(os.path.join(folder, name))
    pieces.sort(key=lambda path: (-path.count(os.sep), path))
    return pieces + [app]


def codesign(args):
    subprocess.run(["codesign", *args], check=True)


def archived_app(archive):
    folder = os.path.join(archive, "Products", "Applications")
    apps = [name for name in os.listdir(folder) if name.endswith(".app")] if os.path.isdir(folder) else []
    if len(apps) != 1:
        raise Refused(f"{archive} should hold one app under Products/Applications, not {len(apps)}")
    return os.path.join(folder, apps[0])


def sign(archive, wanted, run=None):
    run = run or codesign
    app = archived_app(archive)
    with tempfile.TemporaryDirectory() as scratch:
        for index, piece in enumerate(code_inside_out(app)):
            args = ["--force", "--sign", "-", "--timestamp=none"]
            label = os.path.relpath(piece, os.path.dirname(app))
            if piece.endswith((".app", ".appex")):
                bundle_id = bundle_id_of(piece)
                if bundle_id not in wanted:
                    raise Refused(f"{label} is {bundle_id}, which no target in ios/Runner.xcodeproj builds")
                entitlements = wanted[bundle_id]["entitlements"]
                if entitlements:
                    path = os.path.join(scratch, f"{index}.entitlements")
                    with open(path, "wb") as handle:
                        plistlib.dump(entitlements, handle)
                    args += ["--entitlements", path]
                print(f"  {label}: {', '.join(sorted(entitlements)) or 'no entitlements'}")
            run([*args, piece])


def signed_entitlements(bundle):
    out = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", bundle],
        check=True, capture_output=True,
    ).stdout
    return plistlib.loads(out) if out.strip() else {}


def problems_with(label, asked, signed, source):
    found = []
    for key in sorted(asked):
        if key not in signed:
            found.append(f"{label} is missing {key}, which {source} asks for")
        elif signed[key] != asked[key]:
            found.append(f"{label} has {key} as {signed[key]!r}, but {source} asks for {asked[key]!r}")
    return found


def check(ipa, wanted, read=None):
    read = read or signed_entitlements
    problems, seen = [], set()
    with tempfile.TemporaryDirectory() as scratch:
        with zipfile.ZipFile(ipa) as archive:
            archive.extractall(scratch)
        payload = os.path.join(scratch, "Payload")
        apps = [name for name in os.listdir(payload) if name.endswith(".app")] if os.path.isdir(payload) else []
        if len(apps) != 1:
            raise Refused(f"{ipa} should hold one app under Payload, not {len(apps)}")
        for bundle in signed_bundles(os.path.join(payload, apps[0])):
            label = os.path.relpath(bundle, payload)
            bundle_id = bundle_id_of(bundle)
            seen.add(bundle_id)
            if bundle_id not in wanted:
                problems.append(f"{label} is {bundle_id}, which no target in ios/Runner.xcodeproj builds")
                continue
            asked = wanted[bundle_id]["entitlements"]
            found = problems_with(label, asked, read(bundle), wanted[bundle_id]["file"])
            problems += found
            if not found:
                print(f"  {label}: {', '.join(sorted(asked)) or 'asks for no entitlements'}")
    for bundle_id, entry in sorted(wanted.items()):
        if entry["entitlements"] and bundle_id not in seen:
            problems.append(f"{entry['product']} ({bundle_id}) asks for "
                            f"{', '.join(sorted(entry['entitlements']))} in {entry['file']}, "
                            f"but it is not in {os.path.basename(ipa)}")
    return problems


def main(argv):
    mode = argv[0] if argv else ""
    if mode not in ("sign", "check", "wanted") or len(argv) != (1 if mode == "wanted" else 2):
        raise SystemExit("usage: packaging/ios_entitlements.py sign <xcarchive> | check <ipa> | wanted")
    try:
        targets = build_settings()
        print("Targets xcodebuild lists for Release on iphoneos (name: wrapper, bundle id, entitlements file):")
        print(listing(targets))
        wanted = wanted_from(targets)
        if mode == "wanted":
            print(json.dumps(wanted, indent=2, sort_keys=True, default=str))
        elif mode == "sign":
            print("Ad hoc signing the archive with each bundle's entitlements")
            sign(argv[1], wanted)
        else:
            print(f"Checking the entitlements signed into {os.path.basename(argv[1])}")
            problems = check(argv[1], wanted)
            if problems:
                for problem in problems:
                    print(f"error: {problem}", file=sys.stderr)
                raise SystemExit(f"error: the App Store build lacks {len(problems)} entitlement(s) it asks for; "
                                 "nothing was uploaded")
            print("  every bundle carries the entitlements it asks for")
    except Refused as refusal:
        raise SystemExit(f"error: {refusal}")


if __name__ == "__main__":
    main(sys.argv[1:])
