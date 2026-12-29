#!/usr/bin/env bash
#
# Packs the snap from the portable tarball packaging/linux/package.sh built:
#
#   packaging/linux/snap/build.sh <KapyNotes-<version>-linux-<arch>.tar.gz> <out-dir>
#
# → <out-dir>/kapy-notes_<version>_<amd64|arm64>.snap
#
# The tarball's arch picks the snap's, and only that arch's machine can pack
# it. Its version, the store description in description.txt and the icon from
# the tarball fill in snapcraft.yaml, in a project folder of its own under
# build/snap/<arch>/ with shared-notes, source_notice.py and
# ../bundled_sources.txt beside it, then `snapcraft pack` builds it, in an
# LXD container unless SNAPCRAFT_BUILD_ENVIRONMENT says otherwise.

set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <KapyNotes-<version>-linux-<arch>.tar.gz> <out-dir>" >&2
  exit 1
fi

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
TARBALL="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
OUT="$2"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

name="$(basename "$TARBALL")"
[[ "$name" =~ ^KapyNotes-([0-9]+\.[0-9]+\.[0-9]+)-linux-(x86_64|aarch64)\.tar\.gz$ ]] ||
  { echo "error: $name is not a KapyNotes-<version>-linux-<arch>.tar.gz" >&2; exit 1; }
VERSION="${BASH_REMATCH[1]}"
ARCH="${BASH_REMATCH[2]}"
case "$ARCH" in
  x86_64) SNAPARCH=amd64 ;;
  aarch64) SNAPARCH=arm64 ;;
esac

PROJECT="$ROOT/build/snap/$ARCH"
rm -rf "$PROJECT"
mkdir -p "$PROJECT"
cp "$TARBALL" "$PROJECT/kapynotes-linux.tar.gz"
tar -xzOf "$TARBALL" kapynotes/share/icons/hicolor/256x256/apps/com.kapybara.kapynotes.png >"$PROJECT/icon.png"
mkdir -p "$PROJECT/launcher/bin"
cp "$HERE/shared-notes" "$PROJECT/launcher/bin/shared-notes"
cp "$HERE/source_notice.py" "$HERE/../bundled_sources.txt" "$PROJECT/"

# The description, indented under the block scalar it fills.
description="$(sed 's/^/  /; s/^  $//' "$HERE/description.txt")"
awk -v version="$VERSION" -v arch="$SNAPARCH" -v description="$description" '
  { gsub(/@VERSION@/, version); gsub(/@SNAPARCH@/, arch) }
  /^  @DESCRIPTION@$/ { print description; next }
  { print }
' "$HERE/snapcraft.yaml" >"$PROJECT/snapcraft.yaml"
! grep -q '@[A-Z]*@' "$PROJECT/snapcraft.yaml" || { echo "error: snapcraft.yaml still has a placeholder" >&2; exit 1; }

# snapcraft writes only inside its project folder.
SNAP="kapy-notes_${VERSION}_${SNAPARCH}.snap"
(cd "$PROJECT" && snapcraft pack --output "$SNAP")
mv "$PROJECT/$SNAP" "$OUT/$SNAP"
echo "  → $OUT/$SNAP"
