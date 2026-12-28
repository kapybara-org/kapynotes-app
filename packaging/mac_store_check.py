#!/usr/bin/env python3
#
# Proves a Mac App Store package is what the Store copy has to be, before
# anything uploads it (KAP-973).
#
#   packaging/mac_store_check.py <Kapy Notes.pkg> [--unsigned]
#   packaging/mac_store_check.py --app <Kapy Notes.app> [--unsigned]
#
# The package must install one app, Kapy Notes, into /Applications, and that
# app must carry:
# - no Sparkle: no Sparkle.framework and no SU key in its Info.plist, because
#   the App Store updates this copy;
# - no KapyToolRunner.xpc, the one unsandboxed helper of the site copy;
# - no temporary exception for mach-lookup, which only Sparkle's installer
#   needed, and no get-task-allow;
# - the sandbox on every process it can start: the app itself, every nested
#   app, extension, XPC service and login item, and every loose executable
#   (which also inherits it);
# - the site copy's keychain access group, TEAM_ID.BUNDLE_ID, so it finds the
#   session and master key an earlier install stored, and no entitlement
#   holding an Xcode variable nobody filled in.
#
# A signed package (the default) must be signed by an installer certificate
# and the app by our team; --unsigned is for the CI build with no
# certificate, whose app release.sh signs ad hoc with AppStore.entitlements,
# so its entitlements are checked all the same.
#
# Reading a package and a signature needs a Mac (pkgutil, codesign); the
# rules run anywhere, and packaging/test_mac_store_check.py covers them on
# Linux.

import os
import plistlib
import subprocess
import sys
import tempfile

BUNDLE_ID = "com.kapybara.kapynotes"
TEAM_ID = "96V66447C6"
APP_NAME = "Kapy Notes.app"
SANDBOX = "com.apple.security.app-sandbox"
INHERIT = "com.apple.security.inherit"
MACH_LOOKUP = "com.apple.security.temporary-exception.mach-lookup.global-name"
KEYCHAIN = "keychain-access-groups"
PROCESS_BUNDLES = (".app", ".appex", ".xpc")
MACHO_MAGIC = {
    b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf",
    b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca",
}


class Refused(Exception):
    pass


def is_macho(path):
    try:
        with open(path, "rb") as f:
            return f.read(4) in MACHO_MAGIC
    except OSError:
        return False


def info_plist(bundle):
    path = os.path.join(bundle, "Contents", "Info.plist")
    if not os.path.isfile(path):
        raise Refused(f"{bundle} has no Contents/Info.plist")
    with open(path, "rb") as f:
        return plistlib.load(f)


def processes(app):
    """Every bundle and loose executable in [app] that runs as a process of
    its own, the app first: (path, kind), where kind is 'bundle' or 'tool'.
    Frameworks and libraries are loaded into a process, so they aren't one."""
    found = [(app, "bundle")]
    contents = os.path.join(app, "Contents")
    main = info_plist(app).get("CFBundleExecutable")
    for root, dirs, files in os.walk(contents):
        for name in list(dirs):
            path = os.path.join(root, name)
            if name.endswith(".framework"):
                dirs.remove(name)
            elif name.endswith(PROCESS_BUNDLES):
                found.append((path, "bundle"))
                dirs.remove(name)
                found.extend(p for p in processes(path) if p[0] != path)
        for name in files:
            path = os.path.join(root, name)
            if name.endswith(".dylib") or os.path.islink(path):
                continue
            if root == os.path.join(contents, "MacOS") and name == main:
                continue
            if os.access(path, os.X_OK) and is_macho(path):
                found.append((path, "tool"))
    return found


def check_app(app, entitlements_of, unsigned=False, signer_of=None):
    """Raises Refused naming the first rule [app] breaks. [entitlements_of]
    reads a signed path's entitlements as a dict; [signer_of] its team."""
    problems = []
    info = info_plist(app)
    if info.get("CFBundleIdentifier") != BUNDLE_ID:
        problems.append(f"bundle id is {info.get('CFBundleIdentifier')}, not {BUNDLE_ID}")
    su = sorted(k for k in info if k.startswith("SU"))
    if su:
        problems.append(f"Info.plist keeps Sparkle's keys: {', '.join(su)}")
    for root, dirs, files in os.walk(app):
        for name in dirs + files:
            rel = os.path.relpath(os.path.join(root, name), app)
            if name.startswith("Sparkle"):
                problems.append(f"Sparkle is in the app: {rel}")
            if name.startswith("KapyToolRunner"):
                problems.append(f"the helper is in the app: {rel}")
    for path, kind in processes(app):
        rel = os.path.relpath(path, os.path.dirname(app))
        wanted = entitlements_of(path)
        if wanted.get(SANDBOX) is not True:
            problems.append(f"{rel} runs without the sandbox")
        if kind == "tool" and wanted.get(INHERIT) is not True:
            problems.append(f"{rel} doesn't inherit the app's sandbox")
        if MACH_LOOKUP in wanted:
            problems.append(f"{rel} keeps a mach-lookup exception: {wanted[MACH_LOOKUP]}")
        if wanted.get("com.apple.security.get-task-allow"):
            problems.append(f"{rel} is signed with get-task-allow")
        if "$(" in repr(wanted) or "${" in repr(wanted):
            problems.append(f"{rel} keeps an Xcode variable in its entitlements")
        if path == app and wanted.get(KEYCHAIN) != [f"{TEAM_ID}.{BUNDLE_ID}"]:
            problems.append(f"{rel} has keychain group {wanted.get(KEYCHAIN)}, not ['{TEAM_ID}.{BUNDLE_ID}']")
        if not unsigned and signer_of is not None and signer_of(path) != TEAM_ID:
            problems.append(f"{rel} isn't signed by team {TEAM_ID}")
    if problems:
        raise Refused("\n".join(problems))


def codesign_entitlements(path):
    out = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", path],
        capture_output=True,
    )
    if out.returncode != 0:
        raise Refused(f"{path} isn't signed: {out.stderr.decode().strip()}")
    return plistlib.loads(out.stdout) if out.stdout.strip() else {}


def codesign_team(path):
    out = subprocess.run(["codesign", "-dv", path], capture_output=True, text=True)
    for line in out.stderr.splitlines():
        if line.startswith("TeamIdentifier="):
            return line.split("=", 1)[1]
    return None


def installs_into(expanded):
    """The install-location of each component in an expanded package."""
    import re
    found = set()
    for root, _, files in os.walk(expanded):
        if "PackageInfo" in files:
            with open(os.path.join(root, "PackageInfo")) as f:
                found.update(re.findall(r'install-location="([^"]*)"', f.read()))
    return found


def check_package(pkg, unsigned):
    if not unsigned:
        sig = subprocess.run(["pkgutil", "--check-signature", pkg],
                             capture_output=True, text=True)
        said = sig.stdout
        if sig.returncode != 0 or not any(
                name in said for name in ("3rd Party Mac Developer Installer",
                                          "Mac Installer Distribution",
                                          "Apple Distribution")):
            raise Refused(f"{pkg} isn't signed for the Mac App Store:\n{said}")
    with tempfile.TemporaryDirectory() as tmp:
        expanded = os.path.join(tmp, "pkg")
        subprocess.run(["pkgutil", "--expand-full", pkg, expanded], check=True)
        apps = []
        for root, dirs, _ in os.walk(expanded):
            for name in list(dirs):
                if name.endswith(".app"):
                    apps.append(os.path.join(root, name))
                    dirs.remove(name)
        if [os.path.basename(a) for a in apps] != [APP_NAME]:
            raise Refused(f"{pkg} installs {apps or 'no app'}, not one {APP_NAME}")
        locations = installs_into(expanded)
        if locations != {"/Applications"}:
            raise Refused(f"{pkg} installs into {sorted(locations)}, not /Applications")
        check_app(apps[0], codesign_entitlements, unsigned, codesign_team)


def main(argv):
    unsigned = "--unsigned" in argv
    args = [a for a in argv if a != "--unsigned"]
    try:
        if args[:1] == ["--app"] and len(args) == 2:
            check_app(args[1], codesign_entitlements, unsigned, codesign_team)
        elif len(args) == 1:
            check_package(args[0], unsigned)
        else:
            print(__doc__ or "usage: mac_store_check.py <pkg> [--unsigned]", file=sys.stderr)
            return 2
    except Refused as refused:
        print(f"error: the Mac App Store package is refused:\n{refused}", file=sys.stderr)
        return 1
    print("The Mac App Store package passes: no Sparkle, no helper, no SU key, "
          "no mach-lookup exception, and everything that runs is sandboxed.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
