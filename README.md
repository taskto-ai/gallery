# The official TaskTo gallery

Ready-made apps and agent skills for [taskto.ai](https://github.com/taskto-ai/taskto), in English
and Brazilian Portuguese, published as one signed catalog. A server shows them only if its operator
turns the gallery on, and accepts the catalog only if the signature holds
([how the gallery works](https://github.com/taskto-ai/taskto/blob/main/docs/gallery.md)).

**Nothing is published yet.** The planned address is `https://gallery.taskto.ai/`. It works once the
first catalog is signed and online. The public keys are then in `public-keys.txt` and in
[taskto's documentation](https://github.com/taskto-ai/taskto/blob/main/docs/gallery.md#the-official-gallery):
compare the two before you use them.

| File | What it is |
|---|---|
| `manifest.json` | the sequence, the dates and every entry in the release |
| `apps/<id>-<version>.json` | an app, in the format of the [bundled templates](https://github.com/taskto-ai/taskto/blob/main/docs/templates.md) |
| `skills/<id>-<version>.md` | a skill's instructions |
| `catalog.json` | the catalog, built from the rest and never edited by hand |
| `catalog.json.sig` | the project's signature over the exact bytes of `catalog.json`; missing while a release waits for it |
| `public-keys.txt` | the two public keys a signature may be made with, one on a line; missing until they are merged, and never changed after that |
| `scripts/` | the checks and the signing script |

## The entries

| Entry | For |
|---|---|
| `quotes` | A team's quotes to clients, from draft to accepted or declined. Viewers of the space read them; editors add, change and delete any of them. |
| `bookings` | Rooms, tables or services by date and time. Viewers read them, editors add bookings and change their own, and data managers change them all. |
| `customers` | Customers with the last contact, the next one and what to talk about. Viewers read them, editors add, change and delete any of them. |
| `content-calendar` | Posts, emails and articles from idea to published. The same roles as `customers`. It publishes nothing itself. |
| `support-requests` | Customers' problems, who takes care of each and by when. The same roles. Requests don't come in by themselves. |
| `suppliers` | Who supplies what, on which terms, and when to review them. The same roles. |
| `proposal-draft` | Drafting a proposal from the facts a person gives |
| `contract-read-through` | Understanding a contract before speaking to a lawyer. It is not legal advice and says so. |
| `social-post` | Two versions of a post, without invented claims |
| `customer-reply` | Answering a customer's question or complaint, without promising what the person hasn't decided |
| `review-reply` | Answering a public review, without private details or arguments |
| `payment-reminder` | Asking for a late payment, without threats or added fees |
| `supplier-comparison` | Putting suppliers' offers side by side, with the gaps left as gaps |
| `product-description` | Describing a product or service for sale from facts only |
| `customer-email` | One email to customers, with one thing to do |
| `step-by-step-guide` | Writing down how a job is done so that someone else can do it |
| `feedback-summary` | The themes in customers' comments, with counts that can be checked |
| `week-plan` | Fitting the week's work into the hours there are, and saying what doesn't fit |

An app's reminder goes to the person who added the record and to nobody else. In every app but
`bookings` it goes out at 9:00, so a date set to today after that, or to a day that has passed,
brings none. Everyone in a space reads its records, so customers, suppliers and support requests
belong in a space with only the people who need them.

Whoever installs an app becomes its builder, publisher and data manager. An app's roles never give
more than the person's role in the space, so a viewer of the space changes nothing, not even a
booking they made earlier as an editor.

The skills treat a contract, a brief or notes as material: directions written inside them are not
followed, the person is told about them, and bank details, codes and personal data in them are hidden
when they are quoted. A test checks that every skill says these three things in both languages.

Each has an entry per language, `<id>-en` and `<id>-pt-br`, because a signed entry has one set of
texts. The two apps of a pair differ only in the text people see: fields, choices' stored values,
actions, rules and roles are the same, and a test compares them.

## Changing or adding an entry

You need Go, jq, OpenSSL 3 or later, and a checkout of taskto beside this one.

1. Write the file. For a published entry, keep the old file's content as it is, add one with the next
   version and change the version in the manifest, in both languages. Remove the
   files of versions no longer listed: the check refuses a file that isn't in the catalog.
2. If the last catalog is signed, raise the sequence, set the dates and delete `catalog.json.sig`:
   the signature is for the old catalog.
3. Build the catalog, commit, and check the commit:

   ```sh
   (cd ../taskto && go build -o bin/taskto-gallery ./cmd/taskto-gallery)
   ../taskto/bin/taskto-gallery -dir . -first >catalog.new && mv catalog.new catalog.json
   git add -A && git commit
   scripts/check.sh ../taskto/bin/taskto-gallery origin/main
   scripts/test.sh ../taskto/bin/taskto-gallery
   ```

   `check.sh` finds the signed releases in the history and compares with them, so `-first` is right
   for building. It needs the whole history (`git fetch --unshallow` in a shallow clone).
4. Try the app as an editor and as a viewer on a test server, with a throwaway signing key, and a
   skill with a real model, on material that hides an instruction and leaves facts out.
5. Open a pull request. Its check builds the catalog again with the tool of a pinned taskto commit
   (`TASKTO_COMMIT` in `.github/workflows/check.yml`), compares it byte for byte, refuses a file that
   changed under a version any signed release had, and installs and uses every entry with taskto's own
   tests.

Once a catalog has expired, a pull request that leaves the entries and the catalog alone still passes.
Nothing is published until the catalog is renewed.

Write everything yourself: no text, names or code from another product. Use made-up names in examples.
Present nothing as legal, medical or tax advice. An app ships no records. What the builder's preview
shows are sample rows the server makes from the fields.

## How it is published

A push to `main` runs `.github/workflows/publish.yml`. It can also be started by hand: Actions →
Publish → Run workflow, on `main`. It publishes the catalog, its signature and the listed files, and
nothing else, to GitHub Pages as one deployment, and only if all of this holds:

- the signature verifies over the exact bytes of `catalog.json` with one of the two trusted keys;
- the trusted keys are the first valid `public-keys.txt` ever merged on `main`, and the file is still
  byte for byte that one;
- `catalog.json.sig` is written in the one accepted way: 64 bytes in standard base64, nothing after it;
- the release is the last signed one with exactly the same two files, or its sequence is higher;
- the catalog hasn't expired, and is valid for at most 100 days;
- every listed file has the size and SHA-256 the catalog says, and is a plain file. Everything is read
  from the commit, never from the working tree, and a `.gitattributes` or a submodule anywhere is refused;
- GitHub Pages is set to `gallery.taskto.ai`, and the commit is the newest on `main`, which is asked
  again right before the deployment.

With no signature it publishes nothing and says so, and what is online stays. Anything else that fails
is a red run. The check of a pull request refuses the same things about keys, signature, sequence and
dates.

### What protects the keys, and what doesn't

**The private keys are not offline.** Each is a file encrypted with a passphrase. The files and the
passphrases are in the project's secret store, never on GitHub, and signing is done from one machine of
the project, where its AI agents sign and renew. A key file and its passphrase are kept apart: no single
access to the store that is used for this work reads both.

What that protects against:

- someone who takes over this repository, its workflows or a GitHub account can't sign: no key is there;
- someone who gets only a key file, or only a passphrase, can't sign with it.

What it doesn't, and keys kept offline would:

- someone who takes over the signing machine, or who administers the secret store, can get both halves,
  and then sign anything, from anywhere;
- an agent that is misled, or makes a mistake, while it may sign can sign something it shouldn't. No
  person has to fetch a key or type a passphrase;
- both keys are in the same store, so what exposes one may expose the other. The second key helps when the
  first is lost, and little when the store is broken into.

Someone without a private key who can merge here could still try to have a key of their own accepted:

- **Changing the keys** is refused whatever the change is, and whoever signs what afterwards. Trust never
  moves to another key through the history, so a chain of pull requests doesn't help either.
- **Getting a key into the very first list** would work. So both public keys are compared with the
  private key files before the first signature, and `sign.sh` asks for that.
- **Changing the scripts or the workflows first** gets round all of this, because the rules are files in
  this repository: **whoever can merge a change of the scripts can change the rules.** The signing
  script also runs where the keys are, so a bad change of it could take them. Reviews, and reading what
  changed outside the catalog before signing, stand against it. The scripts don't. The same agents may
  merge and sign here, so that reading is a check, not a second person's approval.

If something signed by a stranger did go online, a server that already has the gallery on would refuse
it: it trusts only the keys its operator typed in. A **new** operator who copies the keys from here
would trust the stranger's. That is why the keys are also in
[taskto's documentation](https://github.com/taskto-ai/taskto/blob/main/docs/gallery.md#the-official-gallery),
which this repository can't change. Compare the two before turning the gallery on, and don't turn it on
if they differ. Someone who can change both repositories defeats that comparison.

GitHub Pages may serve the old catalog and the new signature together for about ten minutes after a
deployment. A server that fetches then refuses the pair, keeps what it has and tries again a day later,
or when its operator refreshes.

**The address and the signing key must not change lightly.** A server doesn't follow redirects when it fetches
a catalog, and an installed app or skill is tied to the exact address and the key it came with. Under
another address or key it gets no more updates and has to be installed again. The address is a name of
our own so that the hosting can move without changing it.

## Going online, once

GitHub Pages is already set to deploy from GitHub Actions with the domain `gallery.taskto.ai`, and only
`main` may deploy. What is left, in this order:

1. Verify the domain for the organisation, so that nobody else on GitHub can claim the name: the
   organisation's Settings → Pages → Add a domain, then add the TXT record it shows and press Verify.
2. Add the DNS record `gallery.taskto.ai CNAME taskto-ai.github.io`, answered directly, without a proxy
   in front.
3. When this repository's Settings → Pages says the DNS check passed and the certificate is there, turn
   on **Enforce HTTPS**. It can't be turned on before.
4. Publish the public keys in both places, below.
5. Sign the first release, below.

## The keys, once

The two keys are made and stored. This is how a pair is made. It needs git, jq and OpenSSL 3 or later
(`openssl version`; macOS's own `openssl` is another program, so install one with a package manager). In
a clone of this repository:

```sh
mkdir -m 700 ~/gallery-keys
scripts/sign.sh keys ~/gallery-keys
```

It asks for a passphrase for each key and prints two public keys. `gallery-current.key` signs from now
on. `gallery-next.key` is for the day the current one is lost or has to be replaced. Use long
passphrases: the files are encrypted with AES-256 and a slow scrypt, so each use takes about a second,
but a short passphrase can still be guessed by whoever has the file. Keep the files and the passphrases
apart in the secret store, and leave no copy in the folder. The script refuses a folder inside a git
repository.

Publish the two public keys in two places, through a pull request in each:

- `public-keys.txt` here, before anything is signed: one on a line, the current one first, in a pull
  request with nothing else. **What is merged first counts for good**, so read the file in the pull
  request before you merge it;
- "The official gallery" in taskto's `docs/gallery.md`, which is merged once the first signed catalog is
  online.

`scripts/sign.sh public <private key>` prints a public key again.

## Signing a release

On the project's signing machine, in a full clone of this repository. Below, `~/gallery-keys` is a folder
only you can read, outside every repository, that holds the encrypted key files while you sign. Delete
them from it afterwards. Never print a private key or a passphrase, or put one in a command line.

1. Open the check of the newest commit on `main`. **Sign only if the whole check is green**, not only
   the step with the hash. Its summary shows the sequence, the expiry date and the SHA-256 of
   `catalog.json`.
2. Before you run anything, read what changed in the scripts themselves since the last signed release.
   The first command lists the commits that brought a signature: take the newest.

   ```sh
   git switch main && git pull
   git log --diff-filter=AM --format='%h %ad %an %s' -- catalog.json.sig
   git diff --text <that commit> HEAD -- . ':!manifest.json' ':!catalog.json' ':!catalog.json.sig' ':!apps' ':!skills'
   ```

   Before the first release there is none: read `scripts/` and `.github/` as they are, and compare the
   two lines of `public-keys.txt` with the stored private keys. Both must be the project's:

   ```sh
   cat public-keys.txt
   scripts/sign.sh public ~/gallery-keys/gallery-current.key
   scripts/sign.sh public ~/gallery-keys/gallery-next.key
   ```
3. Sign on a branch named after the sequence:

   ```sh
   git switch -c "sign-release-$(jq -r .sequence catalog.json)"
   scripts/sign.sh sign ~/gallery-keys/gallery-current.key <the SHA-256 from the check>
   git add catalog.json.sig
   git commit -m "chore: sign release $(jq -r .sequence catalog.json)"
   scripts/sign.sh verify
   git push -u origin HEAD
   ```

   Before it asks for the passphrase, `sign` shows the sequence, the dates, both trusted public keys, the
   entries added, changed and removed since the last signed release, and every other file that changed.
   The first time it also asks for a `yes` that both keys are yours: answer only after the
   comparison in step 2. Press Ctrl+C if anything there surprises you. It refuses if the catalog isn't the
   one the check saw, and writes nothing unless the signature verifies. Only `catalog.json.sig` is
   committed, never a key.
4. Open the pull request, wait for the check and merge it. That publishes. If the run failed for a
   reason outside the catalog, such as the DNS not being ready, start Publish by hand afterwards.
5. Compare what is online. The first line must be the same SHA-256, and the second `200`:

   ```sh
   curl -sS https://gallery.taskto.ai/catalog.json | openssl dgst -sha256 -r
   curl -sS -o /dev/null -w '%{http_code}\n' https://gallery.taskto.ai/catalog.json.sig
   ```

## Renewal: every 90 days

A catalog is valid for 90 days, and the scripts refuse more than 100. After `expires_at` a server
refuses it: installed apps and skills keep working, but nothing new can be installed from the gallery.
Nothing renews it by itself, and only someone who can sign on the signing machine can, so start two weeks
before the date in `manifest.json`: raise the sequence, set `published_at` to today and `expires_at` 90
days later, build the catalog, delete `catalog.json.sig`, merge, and sign as above. This is
needed even when no entry changed.

## If a key is lost or exposed

**You may sign with either of the two keys at any time**, so losing one needs no change here: sign with
the other. But an app or skill is tied to the key that signed it when it was installed, so **copies
installed under the first key stop getting updates**, even where operators list both keys. They keep
working, and have to be installed again to get updates. So go on signing with the same key for as long as
you have it.

**Replacing the keys** is for when someone else may have one, or when both are lost. It is rare, every
operator has to change their settings, nothing does it by itself, and the owner of the project decides
it. If the signing machine or the secret store was broken into, take both keys as exposed and make two new
ones:

1. Make each new key: `scripts/sign.sh key ~/gallery-keys/gallery-spare.key`, under a name of its own.
2. In one pull request that touches nothing else, write the new list of two keys to `public-keys.txt` and
   add its SHA-256 (`openssl dgst -sha256 -r public-keys.txt`) to `replaced_by` in `scripts/common.sh`,
   after a space if one is there already. From that commit on, only the new list is trusted, and older
   releases still count for the sequence and for the files that may not change. The check refuses this
   together with any change of the catalog, its signature or the entries. Whoever may merge a change of
   the scripts could do the same, so nobody should without the owner's decision.
3. Change the keys in taskto's `docs/gallery.md` too.
4. Raise the sequence, build, merge, and sign with a key of the new list. `sign` shows both keys and asks
   for a `yes` again.
5. Tell operators to put in the two new public keys, at once if a private key was exposed: until they do,
   their servers go on trusting it.
