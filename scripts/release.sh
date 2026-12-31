#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Checks a signed release and copies it to a new folder.

  scripts/release.sh <source> <site>

<source> holds catalog.json, catalog.json.sig, public-keys.txt, apps/ and skills/.
<site> must not exist. It gets the catalog, its signature and the listed files, and nothing else.

Exit status: 0 the release is in <site>; 3 there is no signature, so there is nothing to
publish; 1 the release is refused.
TEXT
}

refuse() {
  echo "Refused: $*" >&2
  exit 1
}

size_of() {
  wc -c <"$1" | tr -d ' '
}

if [ $# -ne 2 ]; then
  usage >&2
  exit 1
fi
source=$1
site=$2
[ ! -e "$site" ] || refuse "$site already exists"
catalog=$source/catalog.json
signature=$source/catalog.json.sig
keys=$source/public-keys.txt

plain() {
  [ -f "$1" ] && [ ! -L "$1" ]
}

plain "$catalog" || refuse "catalog.json is missing"
if [ ! -e "$signature" ] && [ ! -L "$signature" ]; then
  echo "Nothing to publish: catalog.json has no signature (catalog.json.sig)." >&2
  exit 3
fi
plain "$signature" || refuse "catalog.json.sig is not a plain file"
plain "$keys" || refuse "there is a signature but no public key (public-keys.txt)"

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
release=$work/release
mkdir -p "$release/apps" "$release/skills" "$work/signed"
cp "$catalog" "$signature" "$keys" "$work/signed/"
catalog=$work/signed/catalog.json
signer=$("$here/signed.sh" "$work/signed") || exit 1
cp "$catalog" "$work/signed/catalog.json.sig" "$release/"

jq -e -s 'length == 1 and (.[0] | type == "object" and .format == 2
  and (.sequence | type == "number" and . >= 1 and . == floor)
  and (.apps | type == "array") and (.skills | type == "array"))' "$catalog" >/dev/null 2>&1 ||
  refuse "catalog.json is not a format 2 catalog"
expires=$(jq -er '.expires_at | fromdateiso8601' "$catalog" 2>/dev/null) ||
  refuse "expires_at is not a UTC time such as 2027-03-31T00:00:00Z"
now=$(date -u +%s)
[ "$now" -lt "$expires" ] || refuse "the catalog expired on $(jq -r .expires_at "$catalog")"

jq -r '(.apps[] | ["apps", .id, .version, "json", .path, .sha256, .size]),
  (.skills[] | ["skills", .id, .version, "md", .path, .sha256, .size]) | @tsv' "$catalog" >"$work/files" ||
  refuse "the catalog's entries can't be read"
listed=0
while IFS=$'\t' read -r folder id version extension path sha size; do
  [[ $id =~ ^[a-z][a-z0-9-]{0,39}$ && $version =~ ^[1-9][0-9]*$ ]] || refuse "an entry has a bad id or version"
  [ "$path" = "$folder/$id-$version.$extension" ] || refuse "the path of $id is not $folder/$id-$version.$extension"
  plain "$source/$path" && [ ! -L "$source/$folder" ] || refuse "$path is missing or not a plain file"
  cp "$source/$path" "$release/$path"
  [ "$(size_of "$release/$path")" = "$size" ] || refuse "$path is not the size the signed catalog says"
  [ "$(openssl dgst -sha256 -r "$release/$path" | cut -d ' ' -f 1)" = "$sha" ] ||
    refuse "$path is not the file the signed catalog names"
  listed=$((listed + 1))
done <"$work/files"
[ "$listed" -gt 0 ] || refuse "the catalog lists nothing"

mkdir -p "$(dirname "$site")"
cp -R "$release" "$site"
echo "Verified: sequence $(jq -r .sequence "$catalog"), expires $(jq -r .expires_at "$catalog"), $listed files"
echo "SHA-256 of catalog.json: $(openssl dgst -sha256 -r "$catalog" | cut -d ' ' -f 1)"
echo "Signed with: $signer"
