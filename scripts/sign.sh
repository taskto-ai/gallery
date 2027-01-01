#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat <<'TEXT'
Makes the gallery's keys and signs its catalog. Run it where the private keys may be used, never in CI.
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
      Shows what changed since the last signed release, signs the committed catalog.json if
      that is its SHA-256, and writes catalog.json.sig, for you to commit.
  scripts/sign.sh verify
      Verifies the committed release, as publishing does.

A private key or its folder inside a git repository is refused.
TEXT
}

. "$(dirname "$0")/common.sh"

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
  local answer='' changed since=
  echo "About to sign:"
  jq -r '"  sequence   \(.sequence)", "  published  \(.published_at)", "  expires    \(.expires_at)"' "$now/catalog.json"
  echo "The trusted public keys:"
  sed 's/^/  /' "$keys"
  if [ -e "$last" ]; then
    since=$(cat "$work/since")
    echo "Since the last signed release, sequence $(jq .sequence "$last/catalog.json") in commit $since:"
    changed=$(git diff --name-only --no-renames "$since" HEAD -- . "${data[@]/#/:!}")
    echo "  files outside the catalog: ${changed:+CHANGED. Read them before you go on:$'\n'}${changed:-unchanged}"
  else
    echo '{"apps": [], "skills": []}' >"$work/none"
    echo "This is the first signed release:"
  fi
  jq -rn --slurpfile now "$now/catalog.json" '
    def entries: [(.apps[] | {key: "apps/\(.id)", value: .}), (.skills[] | {key: "skills/\(.id)", value: .})] | from_entries;
    (input | entries) as $old | ($now[0] | entries) as $new | ($old + $new | keys[])
    | select($old[.] != $new[.])
    | "  \(if $old[.] == null then "added  " elif $new[.] == null then "removed" else "changed" end)  \(.) version \($new[.].version // $old[.].version)"' \
    "$(if [ -e "$last" ]; then echo "$last/catalog.json"; else echo "$work/none"; fi)"
  if [ -e "$last" ] && [ "$(pin_of "$since")" = "$(pin_of HEAD)" ]; then
    return
  fi
  echo "These public keys have signed nothing yet. Compare both with: scripts/sign.sh public <private key>"
  printf 'Are both yours? Type yes to go on: '
  read -r answer || true
  [ "$answer" = yes ] || refuse "the public keys were not confirmed. Nothing was written"
}

command=${1:-}
case $command in
  sign | verify | hash) start HEAD ;;
  *) prepare ;;
esac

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
    hash_of "$now/catalog.json"
    ;;
  sign:3)
    [ -f "$2" ] || refuse "$2 is not a file"
    outside_a_repository "$(dirname "$2")"
    [ ! -L "$2" ] || refuse "$2 is a link: name the key itself"
    [ "$(hash_of "$now/catalog.json")" = "$3" ] ||
      refuse "catalog.json has the SHA-256 $(hash_of "$now/catalog.json"), not $3"
    [ -e "$keys" ] || refuse "public-keys.txt is missing: merge the public keys first"
    higher_sequence "$now" || refuse "the sequence is not higher than the last signed release's"
    check_dates
    show_release
    with_key "$2" openssl pkeyutl -sign -rawin -inkey "$2" -in "$now/catalog.json" -out "$work/signed"
    openssl base64 -A -in "$work/signed" -out "$now/catalog.json.sig"
    signer=$(signer_of "$now") || refuse "this key is not a trusted one. Nothing was written"
    (umask 022 && cat "$now/catalog.json.sig" >"$root/catalog.json.sig")
    echo "Wrote catalog.json.sig, verified with the public key $signer"
    ;;
  verify:1)
    "$root/scripts/release.sh" "$work/site" HEAD
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
