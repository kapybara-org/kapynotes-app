#!/usr/bin/env bash
#
# Builds Kapy Notes' apt repository, the one the .deb adds (apt/postinst),
# from a release's two .debs:
#
#   packaging/linux/apt_repo.sh <dist-dir> <version> <out-dir>
#
# with the archive's secret key, armored, in APT_SIGNING_KEY. It needs
# apt-ftparchive (apt-utils) and gpg.
#
# The repository's root is https://dl.kapynotes.com, the bucket the .debs
# already live in under downloads/ with a one-year immutable cache, so each
# Filename points at the published .deb and no second copy exists. out-dir
# gets only the indexes:
#
#   dists/stable/InRelease                                five-minute cache
#   dists/stable/main/binary-<arch>/Packages{,.gz}        five-minute cache
#   dists/stable/main/binary-<arch>/by-hash/SHA256/<sum>  immutable
#
# InRelease says Acquire-By-Hash, so apt fetches each Packages by its hash: a
# cached InRelease up to five minutes old still names files that exist, and
# nobody sees "Hash Sum mismatch". Upload in that order, InRelease last.
#
# It lists only this version; an older one stays in downloads/ for anyone who
# wants it. Release has no Valid-Until and the key never expires, so an index
# years old is still accepted, only out of date. InRelease is signed with
# SHA-512 and checked here against the key the .deb ships, so a secret that no
# longer matches fails the release, not apt on people's computers.

set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "Usage: $0 <dist-dir> <version> <out-dir>" >&2
  exit 1
fi

HERE="$(cd "$(dirname "$0")" && pwd)"
DIST="$(cd "$1" && pwd)"
VERSION="$2"
OUT="$3"
KEY="$HERE/apt/kapynotes-archive-keyring.asc"

die() { echo "error: $*" >&2; exit 1; }
[[ -n "${APT_SIGNING_KEY:-}" ]] || die "APT_SIGNING_KEY is not set"
[[ -s "$KEY" ]] || die "no $KEY"
command -v apt-ftparchive >/dev/null || die "apt-ftparchive is missing: install apt-utils"
[[ ! -e "$OUT" ]] || die "$OUT already exists"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SUITE="$OUT/dists/stable"
hashes=(-o APT::FTPArchive::MD5=false -o APT::FTPArchive::SHA1=false -o APT::FTPArchive::SHA512=false)

for debarch in amd64 arm64; do
  deb="KapyNotes-$VERSION-$debarch.deb"
  [[ -f "$DIST/$deb" ]] || die "no $DIST/$deb"
  rm -rf "$WORK/downloads"
  mkdir -p "$WORK/downloads" "$SUITE/main/binary-$debarch"
  ln -s "$DIST/$deb" "$WORK/downloads/$deb"
  index="$SUITE/main/binary-$debarch/Packages"
  (cd "$WORK" && apt-ftparchive "${hashes[@]}" packages downloads) >"$index"
  [[ "$(grep -c '^Package: kapynotes$' "$index")" -eq 1 ]] &&
    grep -qx "Version: $VERSION" "$index" &&
    grep -qx "Architecture: $debarch" "$index" &&
    grep -qx "Filename: downloads/$deb" "$index" ||
    die "the $debarch index does not describe $deb"
  gzip -9nk "$index"
done

(cd "$SUITE" && apt-ftparchive "${hashes[@]}" \
  -o APT::FTPArchive::DoByHash=true \
  -o APT::FTPArchive::Release::Origin="Kapy Notes" \
  -o APT::FTPArchive::Release::Label="Kapy Notes" \
  -o APT::FTPArchive::Release::Suite=stable \
  -o APT::FTPArchive::Release::Codename=stable \
  -o APT::FTPArchive::Release::Architectures="amd64 arm64" \
  -o APT::FTPArchive::Release::Components=main \
  -o APT::FTPArchive::Release::Description="Kapy Notes" \
  release .) >"$WORK/Release"
grep -qx 'Acquire-By-Hash: yes' "$WORK/Release" || die "Release does not say Acquire-By-Hash"
! grep -q '^Valid-Until:' "$WORK/Release" || die "Release must not expire"
for debarch in amd64 arm64; do
  for file in Packages Packages.gz; do
    sum="$(sha256sum "$SUITE/main/binary-$debarch/$file" | cut -d' ' -f1)"
    [[ -f "$SUITE/main/binary-$debarch/by-hash/SHA256/$sum" ]] || die "no by-hash copy of $debarch/$file"
  done
done

export GNUPGHOME="$WORK/gnupg"
(umask 077 && mkdir "$GNUPGHOME")
printf '%s\n' "$APT_SIGNING_KEY" | gpg --batch --quiet --import
gpg --batch --quiet --digest-algo SHA512 --clearsign --output "$SUITE/InRelease" "$WORK/Release"
gpg --batch --quiet --dearmor --output "$WORK/shipped.gpg" "$KEY"
gpgv --quiet --keyring "$WORK/shipped.gpg" "$SUITE/InRelease" 2>"$WORK/gpgv.log" ||
  { cat "$WORK/gpgv.log" >&2; die "InRelease does not verify against the key the .deb ships"; }

echo "apt repository for $VERSION in $OUT"
