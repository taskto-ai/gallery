#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Checks this repository's catalog against its source and the last signed release.

  scripts/check.sh <taskto-gallery> <commit>

<taskto-gallery> is the built tool. <commit> is where to look for the last signed release:
the commit a change goes on top of, such as origin/main.
TEXT
}

if [ $# -ne 2 ]; then
  usage >&2
  exit 1
fi
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
tool=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
cd "$root"
git rev-parse --verify --quiet "$2^{commit}" >/dev/null || {
  echo "Refused: $2 is not a commit here" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

signed_at() {
  local commit=$1
  rm -rf "$work/then"
  mkdir "$work/then"
  local name
  for name in catalog.json catalog.json.sig public-keys.txt; do
    git show "$commit:$name" >"$work/then/$name" 2>/dev/null || return 1
  done
  "$here/signed.sh" "$work/then" >/dev/null 2>&1
}

last=
for commit in $(git log --format=%H "$2" -- catalog.json catalog.json.sig public-keys.txt); do
  if signed_at "$commit"; then
    last=$work/last.json
    cp "$work/then/catalog.json" "$last"
    echo "Last signed release: sequence $(jq -r .sequence "$last"), from commit $commit"
    break
  fi
done

if [ -z "$last" ]; then
  echo "No signed release yet: this is the first catalog."
  "$tool" -dir . -first -check
elif cmp -s "$last" catalog.json; then
  echo "The catalog is the last signed release, unchanged."
  "$tool" -dir . -first -check
else
  "$tool" -dir . -previous "$last" -check
  changed=$(jq -rn --slurpfile old "$last" --slurpfile new catalog.json '
    ($new[0] | [.apps[], .skills[]] | map({key: .path, value: .sha256}) | from_entries) as $now
    | $old[0] | (.apps[], .skills[]) | select($now[.path] and $now[.path] != .sha256) | .path')
  if [ -n "$changed" ]; then
    printf 'Refused: published files changed under the same version. Add a new version instead:\n%s\n' "$changed" >&2
    exit 1
  fi
  older=$(jq -rn --slurpfile old "$last" --slurpfile new catalog.json '
    def versions: [(.apps[] | {key: "apps/\(.id)", value: .version}), (.skills[] | {key: "skills/\(.id)", value: .version})] | from_entries;
    ($new[0] | versions) as $now
    | $old[0] | versions | to_entries[] | select($now[.key] and $now[.key] < .value) | .key')
  if [ -n "$older" ]; then
    printf 'Refused: these entries went back to an older version:\n%s\n' "$older" >&2
    exit 1
  fi
fi
echo "catalog.json is byte for byte what the source builds."

status=0
"$here/release.sh" . "$work/site" || status=$?
case $status in
  0) echo "The signature is good: merging this to main publishes it." ;;
  3) echo "Merging this to main publishes nothing until the owner signs it." ;;
  *) exit 1 ;;
esac
echo "Sequence $(jq -r .sequence catalog.json), expires $(jq -r .expires_at catalog.json)"
echo "SHA-256 of catalog.json, to compare before signing: $(openssl dgst -sha256 -r catalog.json | cut -d ' ' -f 1)"
