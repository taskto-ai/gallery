#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tool=
if [ $# -eq 1 ]; then
  tool=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
fi
all=$(mktemp -d)
trap 'rm -rf "${all:?}"' EXIT

day() {
  jq -rn --argjson days "$1" 'now + $days * 86400 | floor | todateiso8601'
}

public_of() {
  openssl pkey -in "$all/$1.key" -pubout -outform DER | tail -c 32 | openssl base64 -A
  echo
}

sign_with() {
  openssl pkeyutl -sign -rawin -inkey "$all/$1.key" -in "$repo/catalog.json" | openssl base64 -A >"$repo/catalog.json.sig"
}

unsign() {
  rm -f "${repo:?}/catalog.json.sig"
}

list_keys() {
  local name
  for name in "$@"; do public_of "$name"; done >"$repo/public-keys.txt"
}

commit() {
  git -C "$repo" add -A
  git -C "$repo" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -q --allow-empty -m change
}

undo() {
  git -C "$repo" reset -q --hard "${1:-HEAD^}"
}

edit() {
  local file=$repo/$1
  shift
  jq "$@" "$file" >"$work/edited"
  cp "$work/edited" "$file"
}

next() {
  edit catalog.json --argjson sequence "$1" '.sequence = $sequence'
  unsign
}

dated() {
  edit "$1" --argjson sequence "$2" --arg from "$(day "${3:--1}")" --arg to "$(day "${4:-30}")" \
    '.sequence = $sequence | .published_at = $from | .expires_at = $to'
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
  fi
}

absent() {
  [ ! -e "$1" ] || echo "FAILED: $1 was made"
}

publish() {
  rm -rf "${site:?}"
  commit
  "$repo/scripts/release.sh" "$site" HEAD^
}

accepted() {
  outcome "$1" 0 "${2:-Verified: sequence}" publish
}

refused() {
  outcome "$1" "${3:-1}" "$2" publish
  absent "$site"
}

copy_of() {
  rm -rf "${repo:?}"
  cp -R "$all/$1" "$repo"
}

part() {
  work=$all/part-$1 repo=$all/part-$1/repo site=$all/part-$1/site
  mkdir "$work"
  "$1"
}

for name in one two three other; do
  openssl genpkey -algorithm ed25519 -out "$all/$name.key" 2>/dev/null
done
work=$all repo=$all/keyless
mkdir "$repo"
cp -R "$root/scripts" "$root/apps" "$root/skills" "$root/catalog.json" "$root/manifest.json" "$repo/"
dated catalog.json 1
git -C "$repo" init -q -b main
commit
cp -R "$all/keyless" "$all/listed"
repo=$all/listed
list_keys one two
commit
cp -R "$all/listed" "$all/released"
repo=$all/released
sign_with one
commit

files() {
  local app skill name
  copy_of listed
  refused "no signature publishes nothing" "Nothing to publish" 3
  sign_with one
  accepted "a good signature is accepted"
  diff <(cd "$site" && find . -type f | sort) \
    <(jq -r '(.apps[], .skills[]).path, "catalog.json", "catalog.json.sig" | "./" + .' "$repo/catalog.json" | sort) &&
    cmp "$repo/catalog.json" "$site/catalog.json" || echo "FAILED: the site is not the listed files alone"
  accepted "the same release again is accepted" "as before"
  undo HEAD^^
  sign_with two
  accepted "the second key signs without any change" "$(public_of two)"
  app=$(jq -r '.apps[0].path' "$repo/catalog.json") skill=$(jq -r '.skills[0].path' "$repo/catalog.json")

  copy_of released
  sed 's/a/b/' "$repo/$app" >"$work/changed"
  cp "$work/changed" "$repo/$app"
  refused "a changed file" "is not the file the signed catalog names"
  echo >>"$repo/$app"
  refused "a longer file" "is not the size"
  mv "$repo/$app" "$work/taken-away"
  refused "a missing file" "is missing"

  copy_of released
  mv "$repo/$skill" "$work/linked"
  ln -s "$work/linked" "$repo/$skill"
  refused "a link in place of a file" "is a link or executable"
  undo
  chmod +x "$repo/$skill"
  refused "an executable file" "is a link or executable"
  undo
  mkdir "$repo/skills/deeper"
  echo "text" >"$repo/skills/deeper/one.md"
  refused "a file in a folder below" "has no place there"
  undo
  git clone -q "$repo" "$repo/more" 2>/dev/null
  refused "a submodule" "is a submodule"

  copy_of listed
  sign_with one
  for name in .gitattributes docs/.gitattributes .GitAttributes; do
    mkdir -p "$repo/docs"
    echo "catalog.json -diff" >"$repo/$name"
    refused "attributes in $name" "can make a checkout differ"
    undo
    sign_with one
  done
  commit
  echo 'catalog.json working-tree-encoding=UTF-16LE' >"$repo/.git/info/attributes"
  outcome "attributes outside the commit change nothing" 0 "Verified: sequence" \
    "$repo/scripts/release.sh" "$site" HEAD^

  copy_of listed
  dated catalog.json 1 -30 -0.01
  sign_with one
  refused "an expired catalog, well signed" "expired on"
  undo
  dated catalog.json 1 -20 81
  sign_with one
  refused "a catalog valid for more than 100 days" "valid for more than 100 days"
  undo
  dated catalog.json 1 50 140
  sign_with one
  refused "a catalog dated ahead to last longer" "more than 100 days from now"
  undo
  edit catalog.json '.expires_at += "\n"'
  sign_with one
  refused "a date with a newline" "has a date that is not like"
  undo
  edit catalog.json '.apps[0].path = "public-keys.txt"'
  sign_with one
  refused "a path outside the entries" "under another path"
  undo
  edit catalog.json '.skills[1] = .skills[0]'
  sign_with one
  refused "an id listed twice" "lists an id twice"
}

signatures() {
  local good text spelling
  copy_of released
  good=$(cat "$repo/catalog.json.sig")
  text="is not 64 bytes in base64"
  printf '%s\n' "$good" >"$repo/catalog.json.sig"
  refused "a signature with a newline added" "$text"
  printf '%s\0' "$good" >"$repo/catalog.json.sig"
  refused "a signature with a NUL added" "$text"
  printf '%s\0%s' "${good:0:40}" "${good:41}" >"$repo/catalog.json.sig"
  refused "a signature with a NUL inside" "$text"
  spelling=$(tr 'AQgw' 'BRhx' <<<"${good:85:1}")
  printf '%s%s==' "${good:0:85}" "$spelling" >"$repo/catalog.json.sig"
  [ "$(openssl base64 -d -A <<<"$good" | openssl base64 -A)" = \
    "$(openssl base64 -d -A -in "$repo/catalog.json.sig" | openssl base64 -A)" ] || echo "FAILED: that is not the same signature"
  refused "a signature in another base64 spelling" "$text"
  echo "not a signature" >"$repo/catalog.json.sig"
  refused "something that is not a signature" "$text"
  printf '%s' "$(tr 'A-Za-y' 'B-ZAb-z' <<<"${good:0:10}")${good:10}" >"$repo/catalog.json.sig"
  refused "an altered signature" "does not verify"

  copy_of released
  sign_with two
  refused "the same catalog signed again with the other key" "sequence is not higher"
  sign_with other
  refused "a key that is not listed" "does not verify"
  sign_with one
  echo >>"$repo/catalog.json"
  refused "a catalog with one more byte" "does not verify"

  copy_of released
  edit catalog.json '.skills[0].title = "Another title"'
  sign_with one
  refused "another catalog at the same sequence" "sequence is not higher"

  copy_of released
  cp "$repo/catalog.json" "$repo/catalog.json.sig" "$work/"
  next 2
  sign_with two
  accepted "a higher sequence signed with the other key" "$(public_of two)"
  cp "$work/catalog.json" "$work/catalog.json.sig" "$repo/"
  refused "going back to an older signed release" "sequence is not higher"
  refused "going back to an older signed release that was merged all the same" "sequence is not higher"
  git clone -q --depth 2 "file://$repo" "$work/shallow"
  mv "$repo" "$work/whole"
  mv "$work/shallow" "$repo"
  refused "a clone with part of the history" "only part of the history"
}

keys() {
  local text="is not what it was when it was first merged" form="is not two different base64"
  copy_of keyless
  sign_with one
  refused "a signature before any key" "no trusted public key"
  unsign
  list_keys other two
  sign_with other
  refused "the first keys together with a signature" "no trusted public key"

  copy_of keyless
  for names in "one" "one two other" "one one"; do
    read -ra words <<<"$names"
    list_keys "${words[@]}"
    refused "a first list of: $names" "$form"
    undo
  done
  list_keys one two
  printf '\0' >>"$repo/public-keys.txt"
  refused "a first list with a NUL" "$form"
  undo
  { public_of one | sed 's/.=$/B=/'; public_of two; } >"$repo/public-keys.txt"
  refused "a first list in another base64 spelling" "$form"

  copy_of keyless
  git -C "$repo" switch -q -c first-keys
  list_keys one two
  commit
  list_keys one other
  commit
  git -C "$repo" switch -q main
  git -C "$repo" merge -q --squash first-keys >/dev/null 2>&1
  commit
  sign_with two
  refused "a key that a second commit of the first keys pull request replaced" "does not verify"
  undo
  sign_with other
  accepted "the list that was merged counts, so the owner has to read it" "$(public_of other)"

  for start in listed released; do
    copy_of "$start"
    list_keys one other
    refused "$start: another second key" "$text"
    sign_with other
    refused "$start: another second key, merged all the same, and its signature" "$text"
    sign_with one
    refused "$start: another second key and a signature by the owner" "$text"
    copy_of "$start"
    list_keys two one
    refused "$start: the keys in another order" "$text"
    undo
    echo >>"$repo/public-keys.txt"
    refused "$start: one more newline in the list" "$text"
    undo
    git -C "$repo" mv public-keys.txt keys.txt
    refused "$start: the list renamed" "$text"
    list_keys other three
    refused "$start: renamed, merged all the same, and another list added" "$text"
    git -C "$repo" rm -q -f public-keys.txt keys.txt
    refused "$start: the list deleted" "$text"
    list_keys one two
    commit
    next 2
    sign_with other
    refused "$start: changed, deleted and put back, a stranger's key is still not trusted" "does not verify"
    sign_with two
    accepted "$start: put back as it was, the owner's keys work"
  done

  copy_of released
  list_keys one other
  commit
  printf '%s\n' "$(cat "$repo/catalog.json.sig")" >"$repo/catalog.json.sig"
  commit
  list_keys one two
  next 2
  sign_with other
  refused "the three pull requests: a stranger's key, a respelled signature, a stranger's signature" "does not verify"

  copy_of listed
  sign_with one
  cp "$repo/catalog.json.sig" "$work/"
  unsign
  list_keys one other
  commit
  cp "$work/catalog.json.sig" "$repo/"
  refused "the owner's signature merged after the list was changed" "$text"
  list_keys one two
  commit
  next 2
  sign_with other
  refused "and the stranger's key is not trusted after it" "does not verify"

  copy_of released
  cp "$repo/catalog.json.sig" "$work/"
  next 2
  list_keys one other
  commit
  git -C "$repo" show HEAD^:catalog.json >"$repo/catalog.json"
  cp "$work/catalog.json.sig" "$repo/"
  refused "an old signature by the owner used again with another list" "$text"
}

replaced() {
  local pin
  copy_of released
  list_keys two three
  pin=$(openssl dgst -sha256 -r "$repo/public-keys.txt" | cut -d ' ' -f 1)
  sed "s/^replaced_by=.*/replaced_by=\"$pin\"/" "$repo/scripts/common.sh" >"$work/common.sh"
  cp "$work/common.sh" "$repo/scripts/common.sh"
  accepted "the owner replaces the keys in the scripts" "sequence 1"
  cp -R "$repo" "$work/replaced"
  next 2
  sign_with three
  accepted "then the new key signs" "$(public_of three)"
  cp -R "$repo" "$work/later"
  accepted "and its release is found in the history" "as before"
  undo HEAD^^
  next 2
  sign_with one
  refused "the replaced key no longer signs a new release" "does not verify"
  undo
  list_keys one two
  refused "going back to the replaced list" "is not the list that replaced_by"
  undo HEAD^^
  next 2
  cp "$work/common.sh" "$repo/scripts/common.sh"
  list_keys two three
  sign_with three
  refused "keys replaced together with a catalog and its signature" "changed together with the catalog"

  rm -rf "${repo:?}"
  mv "$work/later" "$repo"
  sed 's/^replaced_by=.*/replaced_by=""/' "$repo/scripts/common.sh" >"$work/common.sh"
  cp "$work/common.sh" "$repo/scripts/common.sh"
  refused "taking the replacement back" "is not what it was when it was first merged"

  rm -rf "${repo:?}"
  mv "$work/replaced" "$repo"
  next 2
  commit
  outcome "signing after a replacement asks about the keys again" 1 "were not confirmed" \
    "$repo/scripts/sign.sh" sign "$all/two.key" "$("$repo/scripts/sign.sh" hash)"
}

programs() {
  local name script says words
  copy_of released
  mkdir "$work/old" "$work/bare" "$work/hub"
  printf '#!/bin/sh\necho "$SAYS"\n' >"$work/old/openssl"
  printf '#!/bin/sh\n[ -z "$FAILS" ] || exit 1\necho newest\n' >"$work/hub/gh"
  chmod +x "$work/old/openssl" "$work/hub/gh"
  for name in bash basename dirname git openssl; do
    ln -s "$(command -v "$name")" "$work/bare/$name"
  done
  for script in "release.sh $site HEAD" "check.sh $root/scripts/test.sh HEAD" "sign.sh hash"; do
    read -ra words <<<"$script"
    for says in "OpenSSL 1.1.1w" "LibreSSL 3.3.6"; do
      outcome "${words[0]} with an openssl that is too old: $says" 1 "needs OpenSSL 3 or later" \
        env PATH="$work/old:$PATH" SAYS="$says" "$repo/scripts/${words[0]}" "${words[@]:1}"
    done
    outcome "${words[0]} without jq" 1 "needs jq" env PATH="$work/bare" "$BASH" "$repo/scripts/${words[0]}" "${words[@]:1}"
  done
  absent "$site"
  newest() {
    env PATH="$work/hub:$PATH" GITHUB_REPOSITORY=some/gallery FAILS="${2:-}" GITHUB_SHA="$1" "$root/scripts/newest.sh"
  }
  outcome "a run of main's newest commit" 0 "is the newest commit" newest newest
  outcome "a run started again for an older commit" 1 "main has moved on" newest older
  outcome "a run that can't read main" 1 "can't be read" newest newest yes
  outcome "deploying asks that first" 0 "scripts/newest.sh" \
    awk '/^  deploy:/ { on = 1 } on && /actions\/deploy-pages@/ { exit } on && /^      - run:/ { print }' \
    "$root/.github/workflows/publish.yml"
}

owner() {
  "$repo/scripts/sign.sh" "$@"
}

confirmed() {
  echo "$1" | owner sign "$2" "$(owner hash)"
}

typed() {
  python3 "$root/scripts/typed.py" "$@"
}

making() {
  local passphrase="a throwaway passphrase" private=$work/private spare
  copy_of listed
  mkdir -p "$private/pair"
  cp "$all/one.key" "$private/"
  outcome "making keys inside a repository" 1 "inside the git repository" owner keys "$repo/apps"
  outcome "making a spare key inside a repository" 1 "inside the git repository" owner key "$repo/spare.key"
  outcome "making a spare key over another" 1 "already exists" owner key "$private/one.key"
  outcome "a spare key is made" 0 "Public key of" typed "$passphrase" "$repo/scripts/sign.sh" key "$private/spare.key"
  spare=$(tail -n 1 "$work/out")
  [ "$(openssl asn1parse -in "$private/spare.key" | grep -c ':scrypt')" = 1 ] ||
    echo "FAILED: the spare key is not encrypted with scrypt"
  outcome "its public key is printed again" 0 "$spare" typed "$passphrase" "$repo/scripts/sign.sh" public "$private/spare.key"
  outcome "the wrong passphrase" 1 "wrong passphrase" typed "wrong words" "$repo/scripts/sign.sh" public "$private/spare.key"
  outcome "signing with the wrong passphrase" 1 "wrong passphrase" typed "wrong words" \
    "$BASH" -c 'echo yes | "$0" sign "$1" "$("$0" hash)"' "$repo/scripts/sign.sh" "$private/spare.key"
  absent "$repo/catalog.json.sig"
  outcome "a pair of keys is made" 0 "the current one first" typed "$passphrase" "$repo/scripts/sign.sh" keys "$private/pair"
  tail -n 2 "$work/out" | tr -d '\r' >"$repo/public-keys.txt"
  copy_of keyless
  tail -n 2 "$work/out" | tr -d '\r' >"$repo/public-keys.txt"
  refused "the printed pair is a valid list" "Nothing to publish" 3
}

signing() {
  local says shown=$work/shown
  copy_of listed
  outcome "signing another catalog than the one checked" 1 "has the SHA-256" \
    owner sign "$all/one.key" "$(owner hash | tr '0-9' '1-90')"
  cp "$all/one.key" "$repo/inside.key"
  outcome "a private key inside a repository" 1 "inside the git repository" owner sign "$repo/inside.key" "$(owner hash)"
  mv "$repo/inside.key" "$work/taken-away"
  outcome "signing with a key that is not listed" 1 "not a trusted one" confirmed yes "$all/other.key"
  outcome "the first signing stops without a yes" 1 "were not confirmed" confirmed no "$all/one.key"
  cp "$work/out" "$shown"
  for says in "$(public_of one)" "$(public_of two)" "This is the first signed release" "scripts/sign.sh public" "sequence   1"; do
    outcome "the first signing shows: $says" 0 "$says" cat "$shown"
  done
  absent "$repo/catalog.json.sig"
  outcome "the first signing, confirmed" 0 "Wrote catalog.json.sig" confirmed yes "$all/one.key"
  outcome "it is not verified before it is committed" 3 "Nothing to publish" owner verify
  commit
  outcome "it is verified after the commit" 0 "Verified: sequence 1" owner verify
  echo "not a key" >"$work/unread.key"
  outcome "signing without a higher sequence stops before the key is read" 1 "sequence is not higher" \
    owner sign "$work/unread.key" "$(owner hash)"
  edit catalog.json '.sequence = 2 | .skills[1] += {id: "brand-new", path: "skills/brand-new-1.md"} | .skills[0].title = "Another" | .apps |= .[1:]'
  unsign
  echo >>"$repo/scripts/release.sh"
  echo "a note" >"$repo/notes.md"
  commit
  outcome "a later signing asks nothing about the keys" 0 "sequence   2" owner sign "$all/two.key" "$(owner hash)"
  cp "$work/out" "$shown"
  for says in "changed  $(jq -r '"skills/\(.skills[0].id)"' "$repo/catalog.json") version 1" "added    skills/brand-new version 1" \
    "removed  $(jq -r '"apps/\(.apps[0].id)"' "$root/catalog.json") version 1" "outside the catalog: CHANGED" "scripts/release.sh" \
    "notes.md" "expires    20" "$(public_of one)"; do
    outcome "signing shows: $says" 0 "$says" cat "$shown"
  done
  unsign
  dated catalog.json 2 -20 81
  commit
  outcome "signing for more than 100 days" 1 "valid for more than 100 days" owner sign "$all/one.key" "$(owner hash)"
}

checking() {
  local id base
  copy_of keyless
  check() {
    commit
    "$repo/scripts/check.sh" "$tool" "${1:-HEAD^}"
  }
  build() {
    unsign
    "$tool" -dir "$repo" -first >"$work/built"
    cp "$work/built" "$repo/catalog.json"
  }
  dated manifest.json 1
  build
  outcome "an unsigned first catalog passes and says it publishes nothing" 0 "publishes nothing" check
  echo "a note" >"$repo/notes.md"
  outcome "a change that is not committed" 1 "not committed" "$repo/scripts/check.sh" "$tool" HEAD
  list_keys one two
  outcome "the first keys pass" 0 "publishes nothing" check
  edit catalog.json '.sequence = 2'
  outcome "a catalog edited by hand" 1 "differs from the manifest" check
  undo
  sign_with one
  outcome "a signed catalog passes" 0 "publishes it" check
  outcome "an unchanged release passes" 0 "from commit" check
  echo '{}' >"$repo/apps/extra-1.json"
  outcome "a file that is not in the catalog" 1 "not in the catalog" check
  undo
  list_keys one other
  outcome "the check refuses another key" 1 "when it was first merged" check
  undo
  printf '\n' >>"$repo/catalog.json.sig"
  outcome "the check refuses a respelled signature" 1 "is not 64 bytes in base64" check
  undo
  edit manifest.json '.skills[0].title = "Another title"'
  build
  outcome "a change without a higher sequence" 1 "lower sequence" check
  undo
  dated manifest.json 2 -20 81
  build
  outcome "the check refuses more than 100 days" 1 "valid for more than 100 days" check
  undo
  dated manifest.json 2
  build
  outcome "a change with a higher sequence" 0 "publishes nothing" check
  git -C "$repo" show HEAD^:catalog.json.sig >"$repo/catalog.json.sig"
  outcome "a new catalog under the old signature" 1 "does not verify" check
  undo

  cp "$repo/manifest.json" "$work/manifest"
  id=$(jq -r '.skills[0].id' "$repo/manifest.json")
  edit manifest.json '.skills[0].version = 2'
  cp "$repo/skills/$id-1.md" "$work/skill.md"
  mv "$repo/skills/$id-1.md" "$repo/skills/$id-2.md"
  build
  sign_with one
  commit
  dated manifest.json 3
  edit manifest.json '.skills |= .[1:]'
  mv "$repo/skills/$id-2.md" "$work/taken-away"
  build
  sign_with one
  commit
  base=$(git -C "$repo" rev-parse HEAD)
  cp "$work/manifest" "$repo/manifest.json"
  dated manifest.json 4
  cp "$work/skill.md" "$repo/skills/$id-1.md"
  build
  outcome "an entry back in an older version than two releases ago" 1 "goes back from version 2" check
  mv "$repo/skills/$id-1.md" "$repo/skills/$id-2.md"
  edit manifest.json '.skills[0].version = 2'
  build
  outcome "an entry back as it was" 0 "publishes nothing" check "$base"
  echo "One more line." >>"$repo/skills/$id-2.md"
  build
  outcome "a file published two releases ago changed under its version" 1 "changed under the same version" check "$base"

  dated manifest.json 4 -90 -1
  dated catalog.json 4 -90 -1
  sign_with one
  commit
  echo "another note" >"$repo/notes.md"
  outcome "an expired catalog doesn't stop a change of the docs" 0 "no reason to refuse it" check
  outcome "an expired catalog is still not published" 1 "expired on" "$repo/scripts/release.sh" "$site" HEAD^
  edit manifest.json '.skills[0].title = "A later title"'
  outcome "an expired catalog stops a change of the entries" 1 "expired on" check
}

parts=(files signatures keys replaced programs making signing)
[ -z "$tool" ] || parts+=(checking)
for name in "${parts[@]}"; do
  { part "$name" || echo "FAILED: $name stopped"; } >"$all/$name.txt" 2>&1 &
done
wait
for name in "${parts[@]}"; do
  cat "$all/$name.txt"
done
! grep -q '^FAILED' "$all"/*.txt
