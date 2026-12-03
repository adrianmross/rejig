#!/usr/bin/env bash
# Creates a self-signed "Rejig Local Code Signing" certificate in the login
# keychain. `make` signs with it when no Developer ID exists, keeping the
# Accessibility grant across rebuilds. Idempotent.
set -euo pipefail

NAME="Rejig Local Code Signing"

if security find-certificate -c "$NAME" >/dev/null 2>&1; then
  echo "$NAME already exists in the login keychain"
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

openssl req -x509 -newkey rsa:2048 -keyout "$tmp/key.pem" -out "$tmp/cert.pem" \
  -days 3650 -nodes -subj "/CN=$NAME" \
  -addext "extendedKeyUsage=codeSigning" -addext "keyUsage=digitalSignature"

# macOS's PKCS12 importer only accepts the legacy algorithms, not OpenSSL 3's
# defaults.
openssl pkcs12 -export -legacy -out "$tmp/id.p12" -inkey "$tmp/key.pem" \
  -in "$tmp/cert.pem" -password pass:rejig-local

security import "$tmp/id.p12" -k ~/Library/Keychains/login.keychain-db \
  -P rejig-local -T /usr/bin/codesign

echo "Created $NAME"
