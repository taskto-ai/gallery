#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Checks the commit checked out here (HEAD) against its source and every signed release.

  scripts/check.sh <taskto-gallery> <commit>

<taskto-gallery> is the built tool. <commit> is where to look for the keys and the signed
releases: the commit a change goes on top of, such as origin/main. Commit a change first.
TEXT
}

if [ $# -ne 2 ]; then
  usage >&2
  exit 1
fi
tool=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/common.sh"
start "$2"
[ -z "$(git status --porcelain)" ] || refuse "there are changes that are not committed: this checks the commit"
if [ -e "$last" ]; then
  echo "Last signed release: sequence $(jq .sequence "$last/catalog.json"), from commit $(cat "$work/since")"
else
  echo "No signed release yet: this is the first catalog."
fi
unlisted=$(cd "$now" && find apps skills -type f | sort | comm -23 - <(jq -r '(.apps[], .skills[]).path' catalog.json | sort))
[ -z "$unlisted" ] || refuse "these files are not in the catalog, so remove them:"$'\n'"$unlisted"
[ ! -e "$now/catalog.json.sig" ] || check_signature

if untouched_since "$2" && jq -e '.expires_at | fromdateiso8601 <= now' "$now/catalog.json" >/dev/null; then
  echo "The catalog expired on $(jq -r .expires_at "$now/catalog.json"). This change doesn't touch it, so that is no reason to refuse it."
  echo "Nothing is published until the catalog is renewed and signed."
  exit 0
fi
check_dates
if [ -e "$last" ] && ! cmp -s "$last/catalog.json" "$now/catalog.json"; then
  "$tool" -dir "$now" -previous "$last/catalog.json" -check
  problems=$(jq -rn --slurpfile now "$now/catalog.json" '
    def entries: (.apps[] | .key = "apps/\(.id)"), (.skills[] | .key = "skills/\(.id)");
    ([$now[0] | entries | {key, value: .}] | from_entries) as $new
    | [inputs | entries | . as $old | $new[.key] | values
      | if .version < $old.version then "\(.path) goes back from version \($old.version)"
        elif .version == $old.version and .sha256 != $old.sha256 then "\(.path) changed under the same version" else empty end]
    | unique[]' "$work"/releases/*.json)
  [ -z "$problems" ] || refuse "a published file never changes, add a new version:"$'\n'"$problems"
else
  "$tool" -dir "$now" -first -check
fi
echo "catalog.json is byte for byte what the source builds."

status=0
"$root/scripts/release.sh" "$work/site" "$2" || status=$?
case $status in
  0) echo "The signature is good: merging this to main publishes it." ;;
  3) echo "Merging this to main publishes nothing until the owner signs it." ;;
  *) exit 1 ;;
esac
jq -r '"Sequence \(.sequence), expires \(.expires_at)"' "$now/catalog.json"
echo "SHA-256 of catalog.json, to compare before signing: $(hash_of "$now/catalog.json")"
