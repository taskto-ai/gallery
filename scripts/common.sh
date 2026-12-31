#!/usr/bin/env bash

replaced_by=""

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
data=(manifest.json catalog.json catalog.json.sig apps skills)

git() {
  command git -C "$root" "$@"
}

refuse() {
  echo "Refused: $*" >&2
  exit 1
}

hash_of() {
  openssl dgst -sha256 -r "$1" | cut -d ' ' -f 1
}

need_programs() {
  local version
  command -v jq >/dev/null 2>&1 || refuse "this needs jq, which is not installed"
  version=$(openssl version 2>&1) || version="not installed"
  [[ $version =~ ^OpenSSL\ ([0-9]+)\. && ${BASH_REMATCH[1]} -ge 3 ]] ||
    refuse "this needs OpenSSL 3 or later, and openssl here is: $version"
}

check_tree() {
  local problems
  problems=$(git ls-tree -r --full-tree HEAD | awk -F '\t' '
    { mode = substr($1, 1, 6) }
    tolower($2) ~ /(^|\/)\.gitattributes"?$/ { print $2 " can make a checkout differ from the commit"; next }
    mode == "160000" { print $2 " is a submodule"; next }
    $2 !~ /^"?(manifest\.json|catalog\.json|catalog\.json\.sig|public-keys\.txt|apps|skills)("|\/|$)/ { next }
    mode != "100644" { print $2 " is a link or executable, not a plain file"; next }
    $2 !~ /^((manifest|catalog)\.json|catalog\.json\.sig|public-keys\.txt|apps\/[a-z0-9-]+\.json|skills\/[a-z0-9-]+\.md)$/ {
      print $2 " has no place there" }') || refuse "the commit can't be read"
  [ -z "$problems" ] || refuse "$problems"
}

extract() {
  local commit=$1 folder=$2 entries type object path
  shift 2
  rm -rf "${folder:?}"
  mkdir -p "$folder/apps" "$folder/skills"
  entries=$(git ls-tree --full-tree "$commit" "$@") || refuse "commit $commit can't be read"
  while read -r _ type object path; do
    [ "$type" = blob ] || continue
    git cat-file blob "$object" >"$folder/$path" || refuse "$path of commit $commit can't be read"
  done <<<"$entries"
}

valid_keys() {
  local key='[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]='
  [ -e "$1" ] && [ "$(wc -c <"$1")" -eq 90 ] && [[ $(tr -d '\0' <"$1") =~ ^($key)$'\n'($key)$ ]] &&
    [ "${BASH_REMATCH[1]}" != "${BASH_REMATCH[2]}" ]
}

signer_of() {
  local folder=$1 key
  [ "$(wc -c <"$folder/catalog.json.sig")" -eq 88 ] &&
    [[ $(tr -d '\0' <"$folder/catalog.json.sig") =~ ^[A-Za-z0-9+/]{85}[AQgw]==$ ]] ||
    refuse "catalog.json.sig is not 64 bytes in base64 on one line with no newline after it"
  openssl base64 -d -A -in "$folder/catalog.json.sig" -out "$work/signature"
  while read -r key; do
    { printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00' && openssl base64 -d -A <<<"$key"; } >"$work/key.der"
    if openssl pkeyutl -verify -rawin -pubin -keyform DER -inkey "$work/key.der" \
      -in "$folder/catalog.json" -sigfile "$work/signature" >/dev/null 2>&1; then
      echo "$key"
      return
    fi
  done <"$keys"
  refuse "the signature does not verify over these exact bytes of catalog.json with a trusted public key"
}

same_release() {
  [ -e "$last" ] && cmp -s "$last/catalog.json" "$1/catalog.json" && cmp -s "$last/catalog.json.sig" "$1/catalog.json.sig"
}

higher_sequence() {
  local before=0
  [ ! -e "$last" ] || before=$(jq .sequence "$last/catalog.json")
  jq -e --argjson before "$before" '.sequence | type == "number" and . > $before' "$1/catalog.json" >/dev/null 2>&1
}

read_history() {
  local commits commit then=$work/then count=0
  commits=$(git log --first-parent --reverse --format=%H "$1" -- catalog.json catalog.json.sig public-keys.txt) ||
    refuse "the history can't be read"
  for commit in $commits; do
    extract "$commit" "$then" catalog.json catalog.json.sig public-keys.txt
    if valid_keys "$then/public-keys.txt"; then
      if [ ! -e "$keys" ] || [[ " $replaced_by " == *" $(hash_of "$then/public-keys.txt") "* ]]; then
        cp "$then/public-keys.txt" "$keys"
      fi
    fi
    [ -e "$keys" ] && [ -e "$then/catalog.json" ] && [ -e "$then/catalog.json.sig" ] || continue
    if (signer_of "$then") >/dev/null 2>&1 && higher_sequence "$then"; then
      count=$((count + 1))
      cp "$then/catalog.json" "$work/releases/$count.json"
      rm -rf "${last:?}"
      mv "$then" "$last"
      echo "$commit" >"$work/since"
    fi
  done
}

pin_of() {
  git show "$1:scripts/common.sh" 2>/dev/null | grep '^replaced_by=' || echo 'replaced_by=""'
}

untouched_since() {
  git diff --quiet "$1" HEAD -- "${data[@]}"
}

check_keys() {
  local list=$now/public-keys.txt
  [ "$(pin_of "$1")" = "$(pin_of HEAD)" ] || untouched_since "$1" ||
    refuse "replaced_by changed together with the catalog: replace the keys in a pull request of their own"
  if [ -n "$replaced_by" ]; then
    valid_keys "$list" && [ "$(hash_of "$list")" = "${replaced_by##* }" ] ||
      refuse "public-keys.txt is not the list that replaced_by in scripts/common.sh names"
    cp "$list" "$keys"
  elif [ -e "$keys" ]; then
    cmp -s "$keys" "$list" || refuse "public-keys.txt is not what it was when it was first merged"
  elif [ -e "$list" ]; then
    valid_keys "$list" || refuse "public-keys.txt is not two different base64 Ed25519 public keys, each on a line"
  fi
}

check_catalog() {
  local problem
  problem=$(jq -rs '
    def time: type == "string" and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z");
    def bad($folder; $extension): (.id | type != "string" or (test("\\A[a-z][a-z0-9-]*\\z") | not))
      or (.version | type != "number" or . < 1 or . != floor) or .path != "\($folder)/\(.id)-\(.version).\($extension)";
    if length != 1 or (.[0] | .format != 2 or (.sequence | type != "number" or . < 1 or . != floor)) then "is not a format 2 catalog"
    else .[0] |
      if ([.published_at, .expires_at] | all(time)) | not then "has a date that is not like 2027-03-31T00:00:00Z"
      elif [.apps, .skills] | any(map(.id) | length != (unique | length)) then "lists an id twice"
      elif any(.apps[]; bad("apps"; "json")) or any(.skills[]; bad("skills"; "md")) then "has an entry with a bad id or version, or under another path than they give"
      else "" end
    end' "$now/catalog.json" 2>/dev/null) || problem="is not a format 2 catalog"
  [ -z "$problem" ] || refuse "catalog.json $problem"
}

check_dates() {
  local published expires left
  read -r published expires left < <(jq -r '(.expires_at | fromdateiso8601) as $end
    | [(.published_at | fromdateiso8601), $end, ($end - now | floor)] | @tsv' "$now/catalog.json") ||
    refuse "catalog.json has a date that doesn't exist"
  [ "$left" -gt 0 ] || refuse "the catalog expired on $(jq -r .expires_at "$now/catalog.json")"
  [ $((expires - published)) -le 8640000 ] || refuse "the catalog is valid for more than 100 days"
  [ "$left" -le 8640000 ] || refuse "the catalog expires more than 100 days from now"
}

check_signature() {
  if same_release "$now"; then
    echo "a trusted key, as before" >"$work/signer"
    return
  fi
  [ -e "$keys" ] || refuse "there is a signature but no trusted public key: merge public-keys.txt first, on its own"
  signer_of "$now" >"$work/signer"
  higher_sequence "$now" || refuse "the sequence is not higher than the last signed release's"
}

prepare() {
  need_programs
  work=$(mktemp -d)
  trap 'rm -rf "${work:?}"' EXIT
}

start() {
  prepare
  now=$work/now last=$work/last keys=$work/keys
  mkdir "$work/releases"
  git rev-parse --verify --quiet "$1^{commit}" >/dev/null || refuse "$1 is not a commit here"
  [ "$(git rev-parse --is-shallow-repository)" = false ] ||
    refuse "this clone has only part of the history: run git fetch --unshallow"
  check_tree
  extract HEAD "$now" -r -- "${data[@]}" public-keys.txt
  [ -e "$now/catalog.json" ] || refuse "catalog.json is missing"
  check_catalog
  read_history "$1"
  check_keys "$1"
}
