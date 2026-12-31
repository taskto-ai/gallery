#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'TEXT'
Checks a signed release and copies it to a new folder.

  scripts/release.sh <source> <site> <commit>

<source> is a clone of the gallery's repository with its whole history.
<site> must not exist. It gets the catalog, its signature and the listed files, and nothing else.
<commit> is what the release goes on top of. The last signed release and the keys trusted since
then are read from its history.

Exit status: 0 the release is in <site>; 3 there is no signature, so there is nothing to
publish; 1 the release is refused.
TEXT
}

if [ $# -ne 3 ]; then
  usage >&2
  exit 1
fi
here=$(cd "$(dirname "$0")" && pwd)
. "$here/common.sh"
need_programs
source=$1
site=$2
[ ! -e "$site" ] || refuse "$site already exists"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
signed=$work/signed
state=$work/state
candidate "$source" "$signed"
read_history "$source" "$3" "$state" "$here"
check_keys "$state" "$signed/public-keys.txt"
if [ ! -e "$signed/catalog.json.sig" ]; then
  echo "Nothing to publish: catalog.json has no signature (catalog.json.sig)." >&2
  exit 3
fi
signer=$(candidate_signer "$state" "$signed" "$here") || exit 1
catalog=$signed/catalog.json
check_dates "$catalog"

release=$work/release
mkdir -p "$release/apps" "$release/skills"
cp "$catalog" "$signed/catalog.json.sig" "$release/"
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
  [ "$(hash_of "$release/$path")" = "$sha" ] || refuse "$path is not the file the signed catalog names"
  listed=$((listed + 1))
done <"$work/files"
[ "$listed" -gt 0 ] || refuse "the catalog lists nothing"

mkdir -p "$(dirname "$site")"
cp -R "$release" "$site"
echo "Verified: sequence $(jq -r .sequence "$catalog"), expires $(jq -r .expires_at "$catalog"), $listed files"
echo "SHA-256 of catalog.json: $(hash_of "$catalog")"
echo "Signed with: $signer"
