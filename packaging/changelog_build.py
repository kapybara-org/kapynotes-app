#!/usr/bin/env python3
#
# Store release's check that kapynotes.com/changelog.json lists the release.
#
#   packaging/changelog_build.py <changelog.json> <version> <build> <stores>
#
# Android names the update Play offers by finding Play's version code among
# the changelog's builds (KAP-310), so an Android or both release needs the
# version listed with exactly this build. An iPhone finds its notes by version
# alone (lib/data/store_updates.dart, noteFor: the App Store's answer has no
# build), so an ios release only needs the version listed with this build or
# an earlier one. That lets the iPhone ship a version again under a higher
# build, as 1.35.54 did with 98 after 97 (KAP-982), without the site or the
# other platforms changing.

import json
import sys


def verdict(releases, version, build, stores):
    """(ok, message) for one release of version as build to stores."""
    listed = [r.get("build") for r in releases if r.get("version") == version]
    shown = " ".join(str(b) for b in listed) or "none"
    if listed == [build]:
        return True, f"lists {version} as build {build}"
    if stores == "ios" and len(listed) == 1 and isinstance(listed[0], int) and 0 < listed[0] < build:
        return True, (f"lists {version} as build {listed[0]}; an iPhone finds its notes by version, "
                      f"so build {build} may follow it")
    wanted = "this build or an earlier one" if stores == "ios" else "this build"
    return False, (f"lists {version} with build {shown}, not {build}" +
                   ("" if stores != "ios" else f" ({wanted})") +
                   ". Fix the entry in kapynotes' website/src/data/releases.ts and deploy the site before releasing.")


def main(argv):
    if len(argv) != 4 or not argv[2].isdigit() or argv[3] not in ("ios", "android", "both"):
        raise SystemExit("usage: packaging/changelog_build.py <changelog.json> <version> <build> <ios|android|both>")
    with open(argv[0], encoding="utf-8") as handle:
        releases = json.load(handle)["releases"]
    ok, message = verdict(releases, argv[1], int(argv[2]), argv[3])
    message = f"https://kapynotes.com/changelog.json {message}"
    print(message if ok else f"::error::{message}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
