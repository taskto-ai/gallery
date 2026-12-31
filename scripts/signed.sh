#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Checks catalog.json.sig over the exact bytes of catalog.json against public-keys.txt.

  scripts/signed.sh <folder with the three files>

It prints the public key that signed. It doesn't look at dates or at the listed files.
TEXT
}

refuse() {
  echo "Refused: $*" >&2
  exit 1
}

size_of() {
  wc -c <"$1" | tr -d ' '
}

if [ $# -ne 1 ]; then
  usage >&2
  exit 1
fi
catalog=$1/catalog.json
signature=$1/catalog.json.sig
keys=$1/public-keys.txt
for file in "$catalog" "$signature" "$keys"; do
  [ -f "$file" ] && [ ! -L "$file" ] || refuse "$(basename "$file") is missing or not a plain file"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

[ "$(size_of "$catalog")" -le 1048576 ] || refuse "catalog.json is larger than 1 MiB"
text=$(head -c 1025 "$signature" | tr -d '\0')
[[ $text =~ ^[A-Za-z0-9+/]{86}==$ ]] || refuse "catalog.json.sig is not the base64 of 64 bytes on one line"
printf '%s\n' "$text" | openssl base64 -d -A >"$work/signature"
[ "$(size_of "$work/signature")" = 64 ] || refuse "catalog.json.sig is not 64 bytes"

count=0
signer=
while IFS= read -r key || [ -n "$key" ]; do
  [ -n "$key" ] || continue
  count=$((count + 1))
  [ "$count" -le 2 ] || refuse "public-keys.txt lists more than two keys"
  [[ $key =~ ^[A-Za-z0-9+/]{43}=$ ]] || refuse "key $count of public-keys.txt is not a base64 Ed25519 public key"
  {
    printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'
    printf '%s\n' "$key" | openssl base64 -d -A
  } >"$work/key.der"
  [ "$(size_of "$work/key.der")" = 44 ] || refuse "key $count of public-keys.txt is not 32 bytes"
  if openssl pkeyutl -verify -rawin -pubin -keyform DER -inkey "$work/key.der" \
    -in "$catalog" -sigfile "$work/signature" >/dev/null 2>&1; then
    signer=${signer:-$key}
  fi
done <"$keys"
[ "$count" -gt 0 ] || refuse "public-keys.txt lists no key"
[ -n "$signer" ] || refuse "the signature does not verify over these exact bytes of catalog.json with a listed public key"
echo "$signer"
