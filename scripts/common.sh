#!/usr/bin/env bash

refuse() {
  echo "Refused: $*" >&2
  exit 1
}

size_of() {
  wc -c <"$1" | tr -d ' '
}

hash_of() {
  openssl dgst -sha256 -r "$1" | cut -d ' ' -f 1
}

plain() {
  [ -f "$1" ] && [ ! -L "$1" ]
}

need_programs() {
  local version
  command -v jq >/dev/null 2>&1 || refuse "this needs jq, which is not installed"
  command -v git >/dev/null 2>&1 || refuse "this needs git, which is not installed"
  version=$(openssl version 2>&1) || version="not installed"
  [[ $version =~ ^OpenSSL\ ([0-9]+)\. && ${BASH_REMATCH[1]} -ge 3 ]] ||
    refuse "this needs OpenSSL 3 or later, and openssl here is: $version"
}

keys_in() {
  grep -v '^$' "$1" || true
}

keys_problem() {
  local count=0 key
  while IFS= read -r key; do
    count=$((count + 1))
    [[ $key =~ ^[A-Za-z0-9+/]{43}=$ ]] || {
      echo "key $count of public-keys.txt is not a base64 Ed25519 public key"
      return
    }
  done < <(keys_in "$1")
  [ "$count" -gt 0 ] || echo "public-keys.txt lists no key"
  [ "$count" -le 2 ] || echo "public-keys.txt lists more than two keys"
}

common_keys() {
  keys_in "$1" | grep -Fx -f <(keys_in "$2") || true
}

check_keys() {
  local state=$1 keys=$2 problem
  if [ ! -e "$keys" ]; then
    [ ! -e "$state/trusted" ] || refuse "public-keys.txt was removed"
    return 0
  fi
  problem=$(keys_problem "$keys")
  [ -z "$problem" ] || refuse "$problem"
  [ -e "$state/trusted" ] || return 0
  [ -n "$(common_keys "$keys" "$state/trusted")" ] ||
    refuse "public-keys.txt keeps none of the keys trusted so far: a change must keep at least one"
}

check_dates() {
  local published expires now
  published=$(jq -er '.published_at | fromdateiso8601' "$1" 2>/dev/null) ||
    refuse "published_at is not a UTC time such as 2027-01-01T00:00:00Z"
  expires=$(jq -er '.expires_at | fromdateiso8601' "$1" 2>/dev/null) ||
    refuse "expires_at is not a UTC time such as 2027-03-31T00:00:00Z"
  now=$(date -u +%s)
  [ "$now" -lt "$expires" ] || refuse "the catalog expired on $(jq -r .expires_at "$1")"
  [ $((expires - published)) -le 8640000 ] || refuse "the catalog is valid for more than 100 days"
  [ $((expires - now)) -le 8640000 ] || refuse "the catalog expires more than 100 days from now"
}

same_release() {
  [ -e "$1/last" ] && cmp -s "$1/last/catalog.json" "$2/catalog.json" &&
    cmp -s "$1/last/catalog.json.sig" "$2/catalog.json.sig"
}

check_sequence() {
  jq -e -s 'length == 1 and (.[0] | type == "object" and .format == 2
    and (.sequence | type == "number" and . >= 1 and . == floor)
    and (.apps | type == "array") and (.skills | type == "array"))' "$2" >/dev/null 2>&1 ||
    refuse "catalog.json is not a format 2 catalog"
  [ -e "$1/last" ] || return 0
  cmp -s "$1/last/catalog.json" "$2" ||
    jq -e -n --slurpfile old "$1/last/catalog.json" --slurpfile new "$2" \
      '$new[0].sequence > $old[0].sequence' >/dev/null ||
    refuse "the sequence is not higher than $(jq -r .sequence "$1/last/catalog.json"), the last signed release's"
}

check_signature() {
  local state=$1 folder=$2 scripts=$3 signer
  [ -e "$folder/public-keys.txt" ] || refuse "there is a signature but no public key (public-keys.txt)"
  [ -e "$state/now/public-keys.txt" ] ||
    refuse "the public keys and a signature came together: merge public-keys.txt first, on its own"
  cmp -s "$state/now/public-keys.txt" "$folder/public-keys.txt" ||
    refuse "public-keys.txt changed together with a signature: change the keys in a pull request of their own"
  check_sequence "$state" "$folder/catalog.json"
  signer=$("$scripts/signed.sh" "$folder") || exit 1
  [ -e "$state/trusted" ] && [ -n "$(common_keys "$state/trusted" <(echo "$signer"))" ] ||
    refuse "the signature is by $signer, which is listed but was not when the last release was signed: sign with a key that was"
  echo "$signer"
}

take() {
  local repo=$1 commit=$2 folder=$3 name object
  rm -rf "$folder"
  mkdir -p "$folder"
  for name in catalog.json catalog.json.sig public-keys.txt; do
    object=$(git -C "$repo" ls-tree --full-tree "$commit" -- "$name") || refuse "commit $commit can't be read"
    [ -n "$object" ] || continue
    [[ $object == 100*" blob "* ]] || {
      : >"$folder/$name"
      continue
    }
    git -C "$repo" cat-file blob "$commit:$name" >"$folder/$name" || refuse "$name of commit $commit can't be read"
  done
}

read_history() {
  local repo=$1 tip=$2 state=$3 scripts=$4 commits commit then=$3/then
  git -C "$repo" rev-parse --verify --quiet "$tip^{commit}" >/dev/null || refuse "$tip is not a commit here"
  [ "$(git -C "$repo" rev-parse --is-shallow-repository)" = false ] ||
    refuse "this clone has only part of the history, where the last signed release is: run git fetch --unshallow"
  mkdir -p "$state/now"
  : >"$state/published"
  : >"$state/versions"
  commits=$(git -C "$repo" log --first-parent --reverse --format=%H "$tip" -- \
    catalog.json catalog.json.sig public-keys.txt) || refuse "the history can't be read"
  for commit in $commits; do
    take "$repo" "$commit" "$then"
    if [ -e "$then/catalog.json" ] && [ -e "$then/catalog.json.sig" ] && ! same_release "$state" "$then"; then
      if (check_signature "$state" "$then" "$scripts") >/dev/null 2>"$state/why"; then
        rm -rf "$state/last"
        mkdir "$state/last"
        cp "$then/catalog.json" "$then/catalog.json.sig" "$state/last/"
        cp "$then/public-keys.txt" "$state/trusted"
        echo "$commit" >"$state/commit"
        jq -r '(.apps[], .skills[]) | [.path, .sha256] | @tsv' "$then/catalog.json" >>"$state/published"
        jq -r '(.apps[] | ["apps/\(.id)", .version]), (.skills[] | ["skills/\(.id)", .version]) | @tsv' \
          "$then/catalog.json" >>"$state/versions"
      else
        echo "Note: the signature in commit $commit is not accepted. $(head -n 1 "$state/why")" >&2
      fi
    fi
    if [ ! -e "$state/trusted" ] && [ -e "$then/public-keys.txt" ] && [ -z "$(keys_problem "$then/public-keys.txt")" ]; then
      cp "$then/public-keys.txt" "$state/trusted"
    fi
    rm -rf "$state/now"
    mv "$then" "$state/now"
  done
}

candidate() {
  local source=$1 folder=$2 name
  mkdir -p "$folder"
  plain "$source/catalog.json" || refuse "catalog.json is missing or not a plain file"
  for name in catalog.json catalog.json.sig public-keys.txt; do
    [ -e "$source/$name" ] || [ -L "$source/$name" ] || continue
    plain "$source/$name" || refuse "$name is not a plain file"
    cp "$source/$name" "$folder/$name"
  done
}

candidate_signer() {
  local state=$1 folder=$2 scripts=$3 signer name same=true
  if same_release "$state" "$folder"; then
    echo "the key of the last signed release, unchanged"
    return
  fi
  signer=$(check_signature "$state" "$folder" "$scripts") || exit 1
  for name in catalog.json catalog.json.sig public-keys.txt; do
    cmp -s "$state/now/$name" "$folder/$name" || same=false
  done
  [ "$same" = false ] || refuse "this signature was merged together with its keys: remove it and sign again"
  echo "$signer"
}

key_changes() {
  local state=$1 keys=$2 key
  [ -e "$state/trusted" ] && [ -e "$keys" ] || return 0
  while IFS= read -r key; do
    echo "  added    $key"
  done < <(keys_in "$keys" | grep -Fxv -f <(keys_in "$state/trusted"))
  while IFS= read -r key; do
    echo "  removed  $key"
  done < <(keys_in "$state/trusted" | grep -Fxv -f <(keys_in "$keys"))
}

entry_changes() {
  jq -rn --slurpfile old "$1" --slurpfile new "$2" '
    def entries: [(.apps[]? | {key: "apps/\(.id)", value: .}), (.skills[]? | {key: "skills/\(.id)", value: .})] | from_entries;
    def clean: gsub("[^a-z0-9/-]"; "?");
    ($old[0] | entries) as $a | ($new[0] | entries) as $b
    | ($b | keys[] | select($a[.] == null) | "  added    \(clean) version \($b[.].version | tojson)"),
      ($b | keys[] | select($a[.] != null and $a[.] != $b[.])
        | "  changed  \(clean) version \($a[.].version | tojson) to \($b[.].version | tojson)"),
      ($a | keys[] | select($b[.] == null) | "  removed  \(clean) version \($a[.].version | tojson)")'
}
