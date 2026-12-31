#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat <<'TEXT'
Makes the gallery's keys and signs its catalog. Run it on your own computer, never in CI.
It needs OpenSSL 3 or later, jq and git, and uses no network.

  scripts/sign.sh keys <private folder>
      Makes gallery-current.key and gallery-next.key there, each with a passphrase you type,
      and prints their public keys.
  scripts/sign.sh key <new private key>
      Makes one new spare key in that file and prints its public key.
  scripts/sign.sh public <private key>
      Prints the public key of a private key.
  scripts/sign.sh hash
      Prints the SHA-256 of catalog.json.
  scripts/sign.sh sign <private key> <SHA-256>
      Shows what changed since the last signed release, signs catalog.json if that is its
      SHA-256, writes catalog.json.sig and verifies it.
  scripts/sign.sh verify
      Verifies the signature, the dates and every listed file, as publishing does.

A private key or its folder inside a git repository is refused.
TEXT
}

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$here/common.sh"

outside_a_repository() {
  local folder
  folder=$(cd "$1" && pwd -P) || refuse "$1 is not a folder"
  while :; do
    [ ! -e "$folder/.git" ] || refuse "$1 is inside the git repository $folder: keep private keys elsewhere"
    [ "$folder" != / ] || break
    folder=$(dirname "$folder")
  done
}

with_key() {
  local key=$1 first=
  shift
  if "$@" 2>"$work/openssl"; then
    return
  fi
  read -r first <"$key" || true
  if [ "$first" = "-----BEGIN ENCRYPTED PRIVATE KEY-----" ]; then
    refuse "wrong passphrase for $key, or the file is damaged. Nothing was written"
  fi
  refuse "$key can't be used as a private key. Nothing was written"
}

public_of() {
  with_key "$1" openssl pkey -in "$1" -pubout -outform DER -out "$2"
  [ "$(openssl base64 -A -in "$2" | cut -c 1-16)" = MCowBQYDK2VwAyEA ] || refuse "$1 is not an Ed25519 key"
  tail -c 32 "$2" | openssl base64 -A
  echo
}

make_key() {
  echo "Choose a passphrase for $(basename "$1")" >&2
  openssl pkcs8 -topk8 -v2 aes-256-cbc -scrypt -scrypt_N 16384 -scrypt_r 8 -scrypt_p 16 \
    -in <(openssl genpkey -algorithm ed25519) -out "$1" || refuse "no key was made"
  echo "Type the passphrase of $(basename "$1") again, to read its public key" >&2
  public_of "$1" "$work/made.der" >"$1.pub"
}

keep_key() {
  cp -n "$1" "$2" || true
  cmp -s "$1" "$2" || refuse "$2 could not be written"
}

show_release() {
  local catalog=$1 state=$2 since keys changes
  echo "About to sign:"
  jq -r '"  sequence   \(.sequence)", "  published  \(.published_at)", "  expires    \(.expires_at)"' "$catalog"
  if [ -e "$state/last" ]; then
    since=$(cat "$state/commit")
    echo "Since the last signed release, sequence $(jq -r .sequence "$state/last/catalog.json") in commit $since:"
    changes=$(entry_changes "$state/last/catalog.json" "$catalog")
    if git -C "$root" diff --quiet "$since" -- scripts .github; then
      echo "  scripts and workflows: unchanged"
    else
      echo "  scripts and workflows: CHANGED. Read them: git diff $since -- scripts .github"
    fi
  else
    echo "This is the first signed release:"
    changes=$(entry_changes <(echo '{}') "$catalog")
  fi
  echo "${changes:-  no entry changed}"
  keys=$(key_changes "$state" "$root/public-keys.txt")
  [ -n "$keys" ] || return 0
  echo "PUBLIC KEYS CHANGED. Signing this makes the new list trusted for later releases:"
  echo "$keys"
  printf 'Did you make this change yourself? Type yes to go on: '
  local answer=
  read -r answer || true
  [ "$answer" = yes ] || refuse "the change of keys was not confirmed. Nothing was written"
}

need_programs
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
      make_key "$work/$name.key"
    done
    for name in gallery-current gallery-next; do
      keep_key "$work/$name.key" "$2/$name.key"
    done
    echo "Public keys, for public-keys.txt, the current one first:" >&2
    cat "$work/gallery-current.key.pub" "$work/gallery-next.key.pub"
    ;;
  key:2)
    outside_a_repository "$(dirname "$2")"
    [ ! -e "$2" ] && [ ! -L "$2" ] || refuse "$2 already exists"
    make_key "$work/new.key"
    keep_key "$work/new.key" "$2"
    echo "Public key of $2:" >&2
    cat "$work/new.key.pub"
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
    signed=$work/signed
    state=$work/state
    candidate "$root" "$signed"
    [ "$(hash_of "$signed/catalog.json")" = "$3" ] ||
      refuse "catalog.json has the SHA-256 $(hash_of "$signed/catalog.json"), not $3"
    [ -e "$signed/public-keys.txt" ] || refuse "public-keys.txt is missing: merge the public keys first"
    read_history "$root" HEAD "$state" "$here"
    check_keys "$state" "$signed/public-keys.txt"
    [ ! -e "$state/last" ] || ! cmp -s "$state/last/catalog.json" "$signed/catalog.json" ||
      refuse "this catalog is already signed, in commit $(cat "$state/commit")"
    check_sequence "$state" "$signed/catalog.json"
    check_dates "$signed/catalog.json"
    show_release "$signed/catalog.json" "$state"
    with_key "$2" openssl pkeyutl -sign -rawin -inkey "$2" -in "$signed/catalog.json" -out "$work/signature"
    openssl base64 -A -in "$work/signature" -out "$signed/catalog.json.sig"
    signer=$(check_signature "$state" "$signed" "$here") || refuse "nothing was written"
    (umask 022 && cat "$signed/catalog.json.sig" >"$root/catalog.json.sig")
    echo "Wrote catalog.json.sig, verified with the public key $signer"
    ;;
  verify:1)
    "$here/release.sh" "$root" "$work/site" HEAD
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
