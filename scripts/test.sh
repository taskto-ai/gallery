#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
tool=
if [ $# -eq 1 ]; then
  tool=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

day() {
  jq -rn --argjson days "$1" 'now + $days * 86400 | floor | todateiso8601'
}

public_of() {
  openssl pkey -in "$1" -pubout -outform DER | tail -c 32 | openssl base64 -A
  echo
}

sign_with() {
  openssl pkeyutl -sign -rawin -inkey "$1" -in "$2/catalog.json" | openssl base64 -A >"$2/catalog.json.sig"
}

outcome() {
  local name=$1 want=$2 says=$3
  shift 3
  local got=0
  "$@" >"$work/out" 2>&1 || got=$?
  if [ "$got" = "$want" ] && grep -qF -- "$says" "$work/out"; then
    echo "ok: $name"
  else
    echo "FAILED: $name: status $got, want $want and \"$says\"; it said:"
    cat "$work/out"
    failed=1
  fi
}

unpublished() {
  if [ -e "$1" ]; then
    echo "FAILED: $1 was made"
    failed=1
  fi
}

for name in one two other; do
  openssl genpkey -algorithm ed25519 -out "$work/$name.key" 2>/dev/null
done

fresh() {
  rm -rf "$work/release" "$work/site"
  mkdir "$work/release"
  cp -R "$root/apps" "$root/skills" "$work/release/"
  jq --arg from "$(day -1)" --arg to "$(day 30)" '.published_at = $from | .expires_at = $to' \
    "$root/catalog.json" >"$work/release/catalog.json"
  { public_of "$work/one.key"; public_of "$work/two.key"; } >"$work/release/public-keys.txt"
  sign_with "$work/one.key" "$work/release"
}

publish() {
  "$here/release.sh" "$work/release" "$work/site"
}

refused() {
  outcome "$1" "$2" "$3" publish
  unpublished "$work/site"
}

fresh
echo "not listed" >"$work/release/apps/extra-1.json"
outcome "a good signature is accepted" 0 "Verified: sequence" publish
diff <(cd "$work/site" && find . -type f | sort) \
  <(jq -r '(.apps[], .skills[]).path, "catalog.json", "catalog.json.sig" | "./" + .' "$root/catalog.json" | sort) ||
  { echo "FAILED: the site is not the listed files alone"; failed=1; }
cmp "$work/release/catalog.json" "$work/site/catalog.json"

fresh
sign_with "$work/two.key" "$work/release"
outcome "the second listed key is accepted" 0 "$(public_of "$work/two.key")" publish

fresh
rm "$work/release/catalog.json.sig"
refused "no signature publishes nothing" 3 "Nothing to publish"

fresh
sign_with "$work/other.key" "$work/release"
refused "a key that is not listed" 1 "does not verify"

fresh
rm "$work/release/public-keys.txt"
refused "no public key" 1 "no public key"

fresh
first=$(head -c 1 "$work/release/catalog.json.sig")
if [ "$first" = A ]; then other=B; else other=A; fi
printf '%s%s' "$other" "$(tail -c +2 "$work/release/catalog.json.sig")" >"$work/altered"
cp "$work/altered" "$work/release/catalog.json.sig"
refused "an altered signature" 1 "does not verify"

fresh
echo "not a signature" >"$work/release/catalog.json.sig"
refused "something that is not a signature" 1 "not the base64 of 64 bytes"

fresh
echo >>"$work/release/catalog.json"
refused "a catalog with one more byte" 1 "does not verify"

fresh
app=$(jq -r '.apps[0].path' "$work/release/catalog.json")
sed 's/a/b/' "$work/release/$app" >"$work/changed"
cp "$work/changed" "$work/release/$app"
refused "a changed app file" 1 "is not the file the signed catalog names"

fresh
echo >>"$work/release/$app"
refused "a longer app file" 1 "is not the size"

fresh
skill=$(jq -r '.skills[0].path' "$work/release/catalog.json")
rm "$work/release/$skill"
refused "a missing skill file" 1 "is missing"
ln -s "$root/$skill" "$work/release/$skill"
refused "a link in place of a file" 1 "is missing or not a plain file"

fresh
jq --arg to "$(day -0.01)" '.expires_at = $to' "$work/release/catalog.json" >"$work/expired"
cp "$work/expired" "$work/release/catalog.json"
sign_with "$work/one.key" "$work/release"
refused "an expired catalog, well signed" 1 "expired on"

fresh
jq '.apps[0].path = "../public-keys.txt"' "$work/release/catalog.json" >"$work/outside"
cp "$work/outside" "$work/release/catalog.json"
sign_with "$work/one.key" "$work/release"
refused "a path outside the entries" 1 "the path of"

copy=$work/copy
mkdir "$copy" "$work/keys"
cp -R "$root/scripts" "$root/apps" "$root/skills" "$root/manifest.json" "$root/catalog.json" "$copy/"
git -C "$copy" init -q -b main
commit() {
  git -C "$copy" add -A
  git -C "$copy" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q --allow-empty -m "$1"
}
{ public_of "$work/one.key"; public_of "$work/two.key"; } >"$copy/public-keys.txt"
cp "$work/one.key" "$work/keys/one.key"
cp "$work/other.key" "$work/keys/other.key"
sum=$("$copy/scripts/sign.sh" hash)
outcome "signing another catalog than the one checked" 1 "has the SHA-256" \
  "$copy/scripts/sign.sh" sign "$work/keys/one.key" "${sum//[0-9]/0}"
cp "$work/one.key" "$copy/inside.key"
outcome "a private key inside a repository" 1 "inside the git repository" \
  "$copy/scripts/sign.sh" sign "$copy/inside.key" "$sum"
rm "$copy/inside.key"
outcome "making keys inside a repository" 1 "inside the git repository" "$copy/scripts/sign.sh" keys "$copy/apps"
outcome "signing with a key that is not listed" 1 "nothing was written" \
  "$copy/scripts/sign.sh" sign "$work/keys/other.key" "$sum"
unpublished "$copy/catalog.json.sig"

if [ -n "$tool" ]; then
  check() {
    "$copy/scripts/check.sh" "$tool" HEAD
  }
  dated() {
    jq --argjson sequence "$1" --arg from "$(day -1)" --arg to "$(day 30)" \
      '.sequence = $sequence | .published_at = $from | .expires_at = $to' "$copy/manifest.json" >"$work/manifest"
    cp "$work/manifest" "$copy/manifest.json"
  }
  build() {
    "$tool" -dir "$copy" -first >"$work/built"
    cp "$work/built" "$copy/catalog.json"
  }
  dated 1
  build
  commit "unsigned"
  outcome "an unsigned first catalog passes and says it publishes nothing" 0 "publishes nothing" check
  jq . "$copy/catalog.json" | sed 's/"sequence": 1/"sequence": 2/' >"$work/edited"
  cp "$work/edited" "$copy/catalog.json"
  outcome "a catalog edited by hand" 1 "differs from the manifest" check
  build
  outcome "the signing script signs" 0 "Wrote catalog.json.sig" \
    "$copy/scripts/sign.sh" sign "$work/keys/one.key" "$("$copy/scripts/sign.sh" hash)"
  outcome "the signing script verifies" 0 "Verified: sequence 1" "$copy/scripts/sign.sh" verify
  outcome "a signed catalog passes" 0 "publishes it" check
  commit "signed"
  outcome "an unchanged release passes" 0 "unchanged" check
  jq '.skills[0].title = "Another title"' "$copy/manifest.json" >"$work/manifest"
  cp "$work/manifest" "$copy/manifest.json"
  build
  rm "$copy/catalog.json.sig"
  outcome "a change without a higher sequence" 1 "lower sequence" check
  dated 2
  build
  outcome "a change with a higher sequence" 0 "publishes nothing" check
  git -C "$copy" show HEAD:catalog.json.sig >"$copy/catalog.json.sig"
  outcome "a new catalog under the old signature" 1 "does not verify" check
  rm "$copy/catalog.json.sig"
  echo "One more line." >>"$copy/$skill"
  build
  outcome "a published file changed under its version" 1 "under the same version" check
fi

exit "$failed"
