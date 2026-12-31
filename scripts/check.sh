#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Checks this repository's catalog against its source and every signed release.

  scripts/check.sh <taskto-gallery> <commit>

<taskto-gallery> is the built tool. <commit> is where to look for the signed releases:
the commit a change goes on top of, such as origin/main.
TEXT
}

if [ $# -ne 2 ]; then
  usage >&2
  exit 1
fi
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$here/common.sh"
need_programs
tool=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
cd "$root"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
state=$work/state
signed=$work/signed
candidate . "$signed"
read_history . "$2" "$state" "$here"
check_keys "$state" "$signed/public-keys.txt"
if [ -e "$state/last" ]; then
  echo "Last signed release: sequence $(jq -r .sequence "$state/last/catalog.json"), from commit $(cat "$state/commit")"
else
  echo "No signed release yet: this is the first catalog."
fi
keys=$(key_changes "$state" "$signed/public-keys.txt")
if [ -n "$keys" ]; then
  printf 'The public keys differ from those trusted so far:\n%s\n' "$keys"
fi

unlisted=$(
  jq -r '(.apps[], .skills[]).path' catalog.json | sort >"$work/listed"
  find apps skills ! -type d | sort | comm -23 - "$work/listed"
)
[ -z "$unlisted" ] || refuse "these files are not in the catalog, so remove them:"$'\n'"$unlisted"

parts=(manifest.json catalog.json catalog.json.sig apps skills)
touched=true
if git diff --quiet "$2" -- "${parts[@]}" && [ -z "$(git ls-files --others -- "${parts[@]}")" ]; then
  touched=false
fi
expired=$(jq -r 'if (.expires_at | fromdateiso8601) <= now then "yes" else "no" end' catalog.json)
if [ "$touched" = false ] && [ "$expired" = yes ]; then
  if [ -e "$signed/catalog.json.sig" ]; then
    candidate_signer "$state" "$signed" "$here" >/dev/null
  fi
  echo "The catalog expired on $(jq -r .expires_at catalog.json). This change doesn't touch it, so that is no reason to refuse it."
  echo "Nothing is published until the catalog is renewed and signed."
  exit 0
fi

check_dates catalog.json
if [ ! -e "$state/last" ]; then
  "$tool" -dir . -first -check
elif cmp -s "$state/last/catalog.json" catalog.json; then
  echo "The catalog is the last signed release, unchanged."
  "$tool" -dir . -first -check
else
  "$tool" -dir . -previous "$state/last/catalog.json" -check
fi
jq -r '(.apps[], .skills[]) | [.path, .sha256] | @tsv' catalog.json >"$work/now"
changed=$(awk -F '\t' 'NR == FNR { now[$1] = $2; next } ($1 in now) && now[$1] != $2 { print $1 }' \
  "$work/now" "$state/published" | sort -u)
[ -z "$changed" ] ||
  refuse "published files changed under the same version. Add a new version instead:"$'\n'"$changed"
jq -r '(.apps[] | ["apps/\(.id)", .version]), (.skills[] | ["skills/\(.id)", .version]) | @tsv' catalog.json >"$work/versions"
older=$(awk -F '\t' 'NR == FNR { now[$1] = $2; next } ($1 in now) && now[$1] + 0 < $2 + 0 { print $1 }' \
  "$work/versions" "$state/versions" | sort -u)
[ -z "$older" ] || refuse "these entries went back to an older version:"$'\n'"$older"
echo "catalog.json is byte for byte what the source builds."

status=0
"$here/release.sh" . "$work/site" "$2" || status=$?
case $status in
  0) echo "The signature is good: merging this to main publishes it." ;;
  3) echo "Merging this to main publishes nothing until the owner signs it." ;;
  *) exit 1 ;;
esac
echo "Sequence $(jq -r .sequence catalog.json), expires $(jq -r .expires_at catalog.json)"
echo "SHA-256 of catalog.json, to compare before signing: $(hash_of catalog.json)"
