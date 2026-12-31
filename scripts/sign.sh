#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat <<'TEXT'
Makes the gallery's keys and signs its catalog. Run it on your own computer, never in CI.
It needs OpenSSL 3 or later and uses no network.

  scripts/sign.sh keys <private folder>
      Makes gallery-current.key and gallery-next.key there, each with a passphrase you type,
      and prints their public keys.
  scripts/sign.sh public <private key>
      Prints the public key of a private key.
  scripts/sign.sh hash
      Prints the SHA-256 of catalog.json.
  scripts/sign.sh sign <private key> <SHA-256>
      Signs catalog.json if that is its SHA-256, writes catalog.json.sig and verifies it.
  scripts/sign.sh verify
      Verifies the signature, the dates and every listed file, as publishing does.

A private key or its folder inside a git repository is refused.
TEXT
}

refuse() {
  echo "Refused: $*" >&2
  exit 1
}

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)

outside_a_repository() {
  local folder
  folder=$(cd "$1" && pwd -P)
  while :; do
    [ ! -e "$folder/.git" ] || refuse "$1 is inside the git repository $folder: keep private keys elsewhere"
    [ "$folder" != / ] || break
    folder=$(dirname "$folder")
  done
}

public_of() {
  openssl pkey -in "$1" -pubout -outform DER -out "$2" || refuse "$1 can't be read as a private key"
  [ "$(openssl base64 -A -in "$2" | cut -c 1-16)" = MCowBQYDK2VwAyEA ] || refuse "$1 is not an Ed25519 key"
  tail -c 32 "$2" | openssl base64 -A
  echo
}

hash_of() {
  openssl dgst -sha256 -r "$1" | cut -d ' ' -f 1
}

version=$(openssl version)
[[ $version =~ ^OpenSSL\ ([0-9]+)\. && ${BASH_REMATCH[1]} -ge 3 ]] ||
  refuse "this needs OpenSSL 3 or later, and openssl here is: $version"

command=${1:-}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

case "$command:$#" in
  keys:2)
    [ -d "$2" ] || refuse "$2 is not a folder: make it first, outside every repository"
    outside_a_repository "$2"
    for name in gallery-current gallery-next; do
      [ ! -e "$2/$name.key" ] || refuse "$2/$name.key already exists"
    done
    for name in gallery-current gallery-next; do
      echo "Choose a passphrase for $name.key" >&2
      openssl genpkey -algorithm ed25519 -aes-256-cbc -out "$work/$name.key"
    done
    for name in gallery-current gallery-next; do
      echo "Type the passphrase of $name.key again, to read its public key" >&2
      public_of "$work/$name.key" "$work/$name.der" >"$work/$name.pub"
    done
    for name in gallery-current gallery-next; do
      cp -n "$work/$name.key" "$2/$name.key"
      cmp -s "$work/$name.key" "$2/$name.key" || refuse "$2/$name.key could not be written"
    done
    echo "Public keys, for public-keys.txt, the current one first:" >&2
    cat "$work/gallery-current.pub" "$work/gallery-next.pub"
    ;;
  public:2)
    outside_a_repository "$(dirname "$2")"
    public_of "$2" "$work/public.der"
    ;;
  hash:1)
    hash_of "$root/catalog.json"
    ;;
  sign:3)
    [ -f "$2" ] || refuse "$2 is not a file"
    outside_a_repository "$(dirname "$2")"
    [ ! -L "$2" ] || refuse "$2 is a link: name the key itself"
    cp "$root/catalog.json" "$work/catalog.json"
    [ "$(hash_of "$work/catalog.json")" = "$3" ] ||
      refuse "catalog.json has the SHA-256 $(hash_of "$work/catalog.json"), not $3"
    [ -f "$root/public-keys.txt" ] || refuse "public-keys.txt is missing: commit the public keys first"
    cp "$root/public-keys.txt" "$work/public-keys.txt"
    openssl pkeyutl -sign -rawin -inkey "$2" -in "$work/catalog.json" -out "$work/signature"
    openssl base64 -A -in "$work/signature" -out "$work/catalog.json.sig"
    signer=$("$here/signed.sh" "$work") || refuse "nothing was written"
    (umask 022 && cat "$work/catalog.json.sig" >"$root/catalog.json.sig")
    echo "Wrote catalog.json.sig, verified with the public key $signer"
    ;;
  verify:1)
    "$here/release.sh" "$root" "$work/site"
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
