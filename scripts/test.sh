#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
tool=
if [ $# -eq 1 ]; then
  tool=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
fi

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
failed=0

day() {
  jq -rn --argjson days "$1" 'now + $days * 86400 | floor | todateiso8601'
}

public_of() {
  openssl pkey -in "$work/$1.key" -pubout -outform DER | tail -c 32 | openssl base64 -A
  echo
}

sign_with() {
  openssl pkeyutl -sign -rawin -inkey "$work/$1.key" -in "$2/catalog.json" | openssl base64 -A >"$2/catalog.json.sig"
}

unsign() {
  rm -f "${1:?}/catalog.json.sig"
}

list_keys() {
  local folder=$1 name
  shift
  for name in "$@"; do public_of "$name"; done >"$folder/public-keys.txt"
}

commit() {
  git -C "$1" add -A
  git -C "$1" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q --allow-empty -m "$2"
}

edit() {
  local file=$1
  shift
  jq "$@" "$file" >"$work/edited"
  cp "$work/edited" "$file"
}

outcome() {
  local name=$1 want=$2 says=$3
  shift 3
  local got=0
  "$@" >"$work/out" 2>&1 </dev/null || got=$?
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

for name in one two three other; do
  openssl genpkey -algorithm ed25519 -out "$work/$name.key" 2>/dev/null
done

start=$work/start
mkdir "$start"
cp -R "$root/scripts" "$root/apps" "$root/skills" "$start/"
jq --arg from "$(day -1)" --arg to "$(day 30)" '.sequence = 1 | .published_at = $from | .expires_at = $to' \
  "$root/catalog.json" >"$start/catalog.json"
git -C "$start" init -q -b main
commit "$start" "a catalog and no keys"
keyless=$work/keyless
cp -R "$start" "$keyless"
list_keys "$start" one two
commit "$start" "the public keys"

release=$work/release
site=$work/site

copy_of() {
  rm -rf "${release:?}" "${site:?}"
  cp -R "$1" "$release"
}

fresh() {
  copy_of "$start"
  sign_with one "$release"
}

released() {
  fresh
  commit "$release" "release 1"
}

next() {
  edit "$release/catalog.json" --argjson sequence "$1" '.sequence = $sequence'
  unsign "$release"
}

publish() {
  rm -rf "${site:?}"
  "$release/scripts/release.sh" "$release" "$site" HEAD
}

refused() {
  outcome "$1" "$2" "$3" publish
  unpublished "$site"
}

fresh
echo "not listed" >"$release/apps/extra-1.json"
outcome "a good signature is accepted" 0 "Verified: sequence" publish
diff <(cd "$site" && find . -type f | sort) \
  <(jq -r '(.apps[], .skills[]).path, "catalog.json", "catalog.json.sig" | "./" + .' "$root/catalog.json" | sort) ||
  { echo "FAILED: the site is not the listed files alone"; failed=1; }
cmp "$release/catalog.json" "$site/catalog.json"

fresh
sign_with two "$release"
outcome "the second listed key is accepted" 0 "$(public_of two)" publish

fresh
unsign "$release"
refused "no signature publishes nothing" 3 "Nothing to publish"

fresh
sign_with other "$release"
refused "a key that is not listed" 1 "does not verify"

copy_of "$keyless"
sign_with one "$release"
refused "no public key" 1 "no public key"

fresh
first=$(head -c 1 "$release/catalog.json.sig")
if [ "$first" = A ]; then other=B; else other=A; fi
printf '%s%s' "$other" "$(tail -c +2 "$release/catalog.json.sig")" >"$work/altered"
cp "$work/altered" "$release/catalog.json.sig"
refused "an altered signature" 1 "does not verify"

fresh
echo "not a signature" >"$release/catalog.json.sig"
refused "something that is not a signature" 1 "not the base64 of 64 bytes"

fresh
echo >>"$release/catalog.json"
refused "a catalog with one more byte" 1 "does not verify"

fresh
app=$(jq -r '.apps[0].path' "$release/catalog.json")
sed 's/a/b/' "$release/$app" >"$work/changed"
cp "$work/changed" "$release/$app"
refused "a changed app file" 1 "is not the file the signed catalog names"

fresh
echo >>"$release/$app"
refused "a longer app file" 1 "is not the size"

fresh
skill=$(jq -r '.skills[0].path' "$release/catalog.json")
mv "$release/$skill" "$work/taken-away"
refused "a missing skill file" 1 "is missing"
ln -s "$root/$skill" "$release/$skill"
refused "a link in place of a file" 1 "is missing or not a plain file"

fresh
edit "$release/catalog.json" --arg to "$(day -0.01)" '.expires_at = $to'
sign_with one "$release"
refused "an expired catalog, well signed" 1 "expired on"

fresh
edit "$release/catalog.json" --arg from "$(day -20)" --arg to "$(day 81)" '.published_at = $from | .expires_at = $to'
sign_with one "$release"
refused "a catalog valid for more than 100 days" 1 "valid for more than 100 days"

fresh
edit "$release/catalog.json" --arg from "$(day 50)" --arg to "$(day 140)" '.published_at = $from | .expires_at = $to'
sign_with one "$release"
refused "a catalog dated ahead to last longer" 1 "more than 100 days from now"

fresh
edit "$release/catalog.json" '.apps[0].path = "../public-keys.txt"'
sign_with one "$release"
refused "a path outside the entries" 1 "the path of"

copy_of "$keyless"
list_keys "$release" other
sign_with other "$release"
refused "the first keys together with a signature" 1 "came together"
commit "$release" "keys and a signature, merged all the same"
refused "the first keys together with a signature, one commit later" 1 "merged together with its keys"

fresh
unsign "$release"
list_keys "$release" one other
commit "$release" "another second key before the first release"
sign_with other "$release"
refused "the first release signed with a key added later" 1 "was not when the last release was signed"
sign_with one "$release"
outcome "the first release signed with a key kept from the start" 0 "Verified: sequence 1" publish

released
next 2
list_keys "$release" one other
sign_with other "$release"
refused "new keys and a signature by the new one" 1 "in a pull request of their own"
sign_with one "$release"
refused "new keys and a signature by the old one" 1 "in a pull request of their own"

released
list_keys "$release" other three
refused "a change of keys that keeps none" 1 "must keep at least one"
mv "$release/public-keys.txt" "$work/taken-away"
refused "removing the keys" 1 "was removed"

released
list_keys "$release" one other
outcome "a change of keys that keeps one leaves the release as it is" 0 "Verified: sequence 1" publish
commit "$release" "my key beside the old one"
next 2
sign_with other "$release"
refused "a key added after the last release, in a second pull request" 1 "was not when the last release was signed"
unsign "$release"
list_keys "$release" other three
refused "dropping the last old key in two steps" 1 "must keep at least one"

released
list_keys "$release" two three
commit "$release" "a new spare"
next 2
commit "$release" "catalog 2"
sign_with two "$release"
outcome "the spare key takes over" 0 "$(public_of two)" publish
commit "$release" "release 2"
next 3
sign_with one "$release"
refused "a key that was dropped" 1 "does not verify"
sign_with three "$release"
outcome "the new spare is trusted after a release with it listed" 0 "$(public_of three)" publish

released
cp "$release/catalog.json" "$release/catalog.json.sig" "$work/"
next 2
sign_with one "$release"
commit "$release" "release 2"
cp "$work/catalog.json" "$work/catalog.json.sig" "$release/"
refused "going back to an older signed release" 1 "sequence is not higher"
commit "$release" "the older release, merged all the same"
refused "going back to an older signed release, one commit later" 1 "sequence is not higher"

released
edit "$release/catalog.json" '.skills[0].title = "Another title"'
sign_with one "$release"
refused "another catalog at the same sequence" 1 "sequence is not higher"

released
git clone -q --depth 1 "file://$release" "$work/shallow"
copy_of "$work/shallow"
refused "a clone with part of the history" 1 "only part of the history"

mkdir "$work/old" "$work/bare"
printf '#!/bin/sh\necho "$SAYS"\n' >"$work/old/openssl"
chmod +x "$work/old/openssl"
for name in bash dirname git openssl; do
  ln -s "$(command -v "$name")" "$work/bare/$name"
done
released
for script in "release.sh $release $site HEAD" "check.sh $here/test.sh HEAD" "sign.sh hash" "signed.sh $release"; do
  read -ra words <<<"$script"
  for says in "OpenSSL 1.1.1w" "LibreSSL 3.3.6"; do
    outcome "${words[0]} with an openssl that is too old: $says" 1 "needs OpenSSL 3 or later" \
      env PATH="$work/old:$PATH" SAYS="$says" "$release/scripts/${words[0]}" "${words[@]:1}"
  done
  outcome "${words[0]} without jq" 1 "needs jq" \
    env PATH="$work/bare" "$BASH" "$release/scripts/${words[0]}" "${words[@]:1}"
done
unpublished "$site"

mkdir "$work/hub"
printf '#!/bin/sh\n[ -z "$FAILS" ] || exit 1\necho newest\n' >"$work/hub/gh"
chmod +x "$work/hub/gh"
newest() {
  env PATH="$work/hub:$PATH" GITHUB_REPOSITORY=some/gallery FAILS="${2:-}" GITHUB_SHA="$1" "$here/newest.sh"
}
outcome "a run of main's newest commit" 0 "is the newest commit" newest newest
outcome "a run started again for an older commit" 1 "main has moved on" newest older
outcome "a run that can't read main" 1 "can't be read" newest newest yes
outcome "deploying asks that first" 0 "scripts/newest.sh" \
  awk '/^  deploy:/ { on = 1 } on && /actions\/deploy-pages@/ { exit } on && /^      - run:/ { print }' \
  "$root/.github/workflows/publish.yml"

copy=$work/copy
private=$work/private
mkdir "$private"
cp "$work/one.key" "$work/two.key" "$work/other.key" "$private/"
fresh
unsign "$release"
mv "$release" "$copy"
owner() {
  "$copy/scripts/sign.sh" "$@"
}
sum() {
  owner hash
}
confirmed() {
  echo "$1" | owner sign "$2" "$(sum)"
}
outcome "signing another catalog than the one checked" 1 "has the SHA-256" \
  owner sign "$private/one.key" "$(sum | tr '0-9' '1-90')"
cp "$work/one.key" "$copy/inside.key"
outcome "a private key inside a repository" 1 "inside the git repository" owner sign "$copy/inside.key" "$(sum)"
mv "$copy/inside.key" "$work/taken-away"
outcome "making keys inside a repository" 1 "inside the git repository" owner keys "$copy/apps"
outcome "making a spare key inside a repository" 1 "inside the git repository" owner key "$copy/spare.key"
outcome "making a spare key over another" 1 "already exists" owner key "$private/one.key"
outcome "signing with a key that is not listed" 1 "nothing was written" owner sign "$private/other.key" "$(sum)"
unpublished "$copy/catalog.json.sig"

passphrase="a throwaway passphrase"
typed() {
  python3 "$here/typed.py" "$@"
}
outcome "a spare key is made" 0 "Public key of" typed "$passphrase" "$copy/scripts/sign.sh" key "$private/spare.key"
spare=$(tail -n 1 "$work/out")
[ "$(openssl asn1parse -in "$private/spare.key" | grep -c ':scrypt')" = 1 ] ||
  { echo "FAILED: the spare key is not encrypted with scrypt"; failed=1; }
outcome "its public key is printed again" 0 "$spare" typed "$passphrase" "$copy/scripts/sign.sh" public "$private/spare.key"
outcome "the wrong passphrase" 1 "wrong passphrase" typed "wrong words" "$copy/scripts/sign.sh" public "$private/spare.key"
outcome "signing with the wrong passphrase" 1 "wrong passphrase" \
  typed "wrong words" "$copy/scripts/sign.sh" sign "$private/spare.key" "$(sum)"
unpublished "$copy/catalog.json.sig"
mkdir "$private/pair"
outcome "a pair of keys is made" 0 "the current one first" typed "$passphrase" "$copy/scripts/sign.sh" keys "$private/pair"
[ "$(tail -n 2 "$work/out" | grep -cE '^[A-Za-z0-9+/]{43}=$')" = 2 ] ||
  { echo "FAILED: two public keys were not printed"; failed=1; }

outcome "the first signing says so" 0 "This is the first signed release" owner sign "$private/one.key" "$(sum)"
outcome "the signing script verifies" 0 "Verified: sequence 1" owner verify
commit "$copy" "release 1"
outcome "it verifies after the commit too" 0 "Verified: sequence 1" owner verify
outcome "signing the same catalog twice" 1 "already signed" owner sign "$private/one.key" "$(sum)"
edit "$copy/catalog.json" '.skills[0].title = "Another title"'
echo "not a key" >"$private/unread.key"
outcome "signing without a higher sequence stops before the key is read" 1 "sequence is not higher" \
  owner sign "$private/unread.key" "$(sum)"
edit "$copy/catalog.json" '.sequence = 2 | .skills[1].id = "brand-new" | .apps |= .[1:]'
unsign "$copy"
echo >>"$copy/scripts/release.sh"
outcome "signing shows the new sequence" 0 "sequence   2" owner sign "$private/one.key" "$(sum)"
cp "$work/out" "$work/shown"
for says in "changed  $(jq -r '"skills/\(.skills[0].id)"' "$copy/catalog.json") version 1 to 1" \
  "added    skills/brand-new version 1" "removed  $(jq -r '"apps/\(.apps[0].id)"' "$root/catalog.json") version 1" \
  "scripts and workflows: CHANGED" "expires    20"; do
  outcome "signing shows: $says" 0 "$says" cat "$work/shown"
done
unsign "$copy"
edit "$copy/catalog.json" --arg from "$(day -20)" --arg to "$(day 81)" '.published_at = $from | .expires_at = $to'
outcome "signing for more than 100 days" 1 "valid for more than 100 days" owner sign "$private/one.key" "$(sum)"
edit "$copy/catalog.json" --arg from "$(day -1)" --arg to "$(day 30)" '.published_at = $from | .expires_at = $to'
list_keys "$copy" one other
commit "$copy" "another key beside the old one"
outcome "signing shows a change of keys and stops without a yes" 1 "was not confirmed" confirmed no "$private/one.key"
cp "$work/out" "$work/shown"
outcome "it names the added key" 0 "added    $(public_of other)" cat "$work/shown"
unpublished "$copy/catalog.json.sig"
outcome "signing after a change of keys, confirmed" 0 "Wrote catalog.json.sig" confirmed yes "$private/one.key"

if [ -n "$tool" ]; then
  rm -rf "${copy:?}"
  cp -R "$keyless" "$copy"
  cp "$root/manifest.json" "$copy/"
  check() {
    "$copy/scripts/check.sh" "$tool" HEAD
  }
  dated() {
    edit "$copy/$1" --argjson sequence "$2" --arg from "$(day "${3:--1}")" --arg to "$(day "${4:-30}")" \
      '.sequence = $sequence | .published_at = $from | .expires_at = $to'
  }
  build() {
    unsign "$copy"
    "$tool" -dir "$copy" -first >"$work/built"
    cp "$work/built" "$copy/catalog.json"
  }
  dated manifest.json 1
  build
  list_keys "$copy" one two
  commit "$copy" "unsigned"
  outcome "an unsigned first catalog passes and says it publishes nothing" 0 "publishes nothing" check
  edit "$copy/catalog.json" '.sequence = 2'
  outcome "a catalog edited by hand" 1 "differs from the manifest" check
  build
  sign_with one "$copy"
  outcome "a signed catalog passes" 0 "publishes it" check
  commit "$copy" "release 1"
  outcome "an unchanged release passes" 0 "unchanged" check
  echo "not listed" >"$copy/apps/extra-1.json"
  outcome "a file that is not in the catalog" 1 "not in the catalog" check
  mv "$copy/apps/extra-1.json" "$work/taken-away"
  list_keys "$copy" one other
  outcome "the check shows a change of keys" 0 "added    $(public_of other)" check
  list_keys "$copy" other three
  outcome "the check refuses keys that keep none" 1 "must keep at least one" check
  list_keys "$copy" one two
  edit "$copy/manifest.json" '.skills[0].title = "Another title"'
  build
  outcome "a change without a higher sequence" 1 "lower sequence" check
  dated manifest.json 2 -20 81
  build
  outcome "the check refuses more than 100 days" 1 "valid for more than 100 days" check
  dated manifest.json 2
  build
  outcome "a change with a higher sequence" 0 "publishes nothing" check
  git -C "$copy" show HEAD:catalog.json.sig >"$copy/catalog.json.sig"
  outcome "a new catalog under the old signature" 1 "does not verify" check

  cp "$copy/manifest.json" "$work/manifest"
  id=$(jq -r '.skills[0].id' "$copy/manifest.json")
  edit "$copy/manifest.json" '.skills[0].version = 2'
  cp "$copy/skills/$id-1.md" "$work/skill-1.md"
  mv "$copy/skills/$id-1.md" "$copy/skills/$id-2.md"
  build
  sign_with one "$copy"
  commit "$copy" "release 2"
  dated manifest.json 3
  edit "$copy/manifest.json" '.skills |= .[1:]'
  mv "$copy/skills/$id-2.md" "$work/skill-2.md"
  build
  sign_with one "$copy"
  commit "$copy" "release 3"
  cp "$work/manifest" "$copy/manifest.json"
  dated manifest.json 4
  cp "$work/skill-1.md" "$copy/skills/$id-1.md"
  build
  outcome "an entry back in an older version than two releases ago" 1 "went back to an older version" check
  mv "$copy/skills/$id-1.md" "$work/taken-away"
  edit "$copy/manifest.json" '.skills[0].version = 2'
  cp "$work/skill-2.md" "$copy/skills/$id-2.md"
  build
  outcome "an entry back as it was" 0 "publishes nothing" check
  echo "One more line." >>"$copy/skills/$id-2.md"
  build
  outcome "a file published two releases ago changed under its version" 1 "under the same version" check

  dated manifest.json 4 -90 -1
  dated catalog.json 4 -90 -1
  sign_with one "$copy"
  commit "$copy" "a release that has expired since"
  echo "a note" >"$copy/notes.md"
  outcome "an expired catalog doesn't stop a change of the docs" 0 "no reason to refuse it" check
  list_keys "$copy" other three
  outcome "keys that keep none are refused beside an expired catalog too" 1 "must keep at least one" check
  list_keys "$copy" one two
  outcome "an expired catalog is still not published" 1 "expired on" \
    "$copy/scripts/release.sh" "$copy" "$work/late" HEAD
  edit "$copy/manifest.json" '.skills[0].title = "A later title"'
  outcome "an expired catalog stops a change of the entries" 1 "expired on" check
fi

exit "$failed"
