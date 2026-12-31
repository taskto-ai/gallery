#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Checks the signed release in the commit checked out here (HEAD) and writes it to a new folder.

  scripts/release.sh <site> <commit>

<site> must not exist. It gets the catalog, its signature and the listed files, and nothing else.
<commit> is what the release goes on top of. The trusted keys and the signed releases are read
from its history. Files are read from the commits, never from the working tree.

Exit status: 0 the release is in <site>; 3 there is no signature, so there is nothing to
publish; 1 the release is refused.
TEXT
}

if [ $# -ne 2 ]; then
  usage >&2
  exit 1
fi
. "$(dirname "$0")/common.sh"
site=$1
[ ! -e "$site" ] || refuse "$site already exists"
start "$2"
if [ ! -e "$now/catalog.json.sig" ]; then
  echo "Nothing to publish: catalog.json has no signature (catalog.json.sig)." >&2
  exit 3
fi
check_signature
check_dates

release=$work/release
mkdir -p "$release/apps" "$release/skills"
cp "$now/catalog.json" "$now/catalog.json.sig" "$release/"
listed=0
while IFS=$'\t' read -r path sha size; do
  [ -e "$now/$path" ] || refuse "$path is missing"
  [ "$(wc -c <"$now/$path")" -eq "$size" ] || refuse "$path is not the size the signed catalog says"
  [ "$(hash_of "$now/$path")" = "$sha" ] || refuse "$path is not the file the signed catalog names"
  cp "$now/$path" "$release/$path"
  listed=$((listed + 1))
done < <(jq -r '(.apps[], .skills[]) | [.path, .sha256, .size] | @tsv' "$now/catalog.json")
[ "$listed" -gt 0 ] || refuse "the catalog lists nothing"
cp -R "$release" "$site"
echo "Verified: $(jq -r '"sequence \(.sequence), expires \(.expires_at)"' "$now/catalog.json"), $listed files"
echo "SHA-256 of catalog.json: $(hash_of "$now/catalog.json")"
echo "Signed with: $(cat "$work/signer")"
