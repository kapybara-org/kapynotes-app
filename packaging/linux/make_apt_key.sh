#!/usr/bin/env bash
#
# Makes the signing key of Kapy Notes' apt repository (apt_repo.sh), once:
#
#   packaging/linux/make_apt_key.sh <store-command…>
#
# The secret half goes straight into the release environment's
# APT_SIGNING_KEY secret, through gh, and into the password store, through
# the command given, which reads it on its standard input: for example
#
#   packaging/linux/make_apt_key.sh pass insert -m kapynotes/apt-signing-key
#
# It is never written to a file, a log or the terminal. It is made by sq in a
# throwaway container with no network and a read-only file system, which
# holds it only in memory, and reaches the two stores through pipes.
#
# What it prints is the public half, which goes into
# packaging/linux/apt/kapynotes-archive-keyring.asc as it is, and the
# fingerprint.
#
# The key is Ed25519 in an OpenPGP v4 key, which gpgv on Ubuntu 22.04 and
# Debian 12 checks as well as sqv on newer apt. It never expires, so a system
# that last updated years ago still accepts the repository.

set -euo pipefail

SECRET=APT_SIGNING_KEY
REPO=kapybara-org/kapynotes-app
ENVIRONMENT=release
USERID="Kapy Notes archive <apt@kapynotes.com>"

die() { echo "error: $*" >&2; exit 1; }
[[ $# -ge 1 ]] || die "usage: $0 <store-command…>, which reads the secret key on stdin"
command -v docker >/dev/null || die "docker is missing"
command -v gh >/dev/null || die "gh is missing"
if gh secret list --repo "$REPO" --env "$ENVIRONMENT" --json name --jq '.[].name' | grep -qx "$SECRET"; then
  die "$SECRET is already set in the $ENVIRONMENT environment; delete it first if a new key is meant"
fi

image=kapynotes-make-apt-key
docker build --quiet --tag "$image" - >/dev/null <<'DOCKERFILE'
FROM debian:13
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends sq >/dev/null && rm -rf /var/lib/apt/lists/*
DOCKERFILE
in_memory() {
  docker run --rm -i --log-driver none --network none --read-only --tmpfs /k:mode=0700 \
    --env HOME=/k --workdir /k "$image" sh -c "$1"
}

secret="$(in_memory "sq key generate --own-key --without-password \
  --userid '$USERID' --expiration never --profile rfc4880 --cipher-suite cv25519 \
  --can-sign --cannot-encrypt --cannot-authenticate \
  --output key --rev-cert revocation >/dev/null 2>&1 && cat key revocation")"
end="-----END PGP PRIVATE KEY BLOCK-----"
[[ "$secret" == "-----BEGIN PGP PRIVATE KEY BLOCK-----"*"$end"*"Revocation certificate"* ]] || die "sq made no key"
# The password store keeps the revocation certificate with the key, for the
# day the key has to be withdrawn.
both="$secret"
secret="${secret%%"$end"*}$end"

printf '%s\n' "$secret" | gh secret set "$SECRET" --repo "$REPO" --env "$ENVIRONMENT"
printf '%s\n' "$both" | "$@" || die "the store command failed; $SECRET is set, so delete it before running this again"
unset both

public="$(printf '%s\n' "$secret" | in_memory "cat >key && sq key delete --cert-file key --output - 2>/dev/null")"
fingerprint="$(printf '%s\n' "$secret" | in_memory "cat >key && sq inspect key" | sed -n 's/^ *Fingerprint: //p' | head -1)"
unset secret
[[ "$public" == "-----BEGIN PGP PUBLIC KEY BLOCK-----"* ]] || die "sq gave no public key"

echo "$SECRET is set in the $ENVIRONMENT environment of $REPO and in the password store."
echo "Fingerprint: $fingerprint"
echo
echo "$public"
