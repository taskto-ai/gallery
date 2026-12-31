# The official TaskTo gallery

Ready-made apps and agent skills for [taskto.ai](https://github.com/taskto-ai/taskto), in English
and Brazilian Portuguese, published as one signed catalog. A server shows them only if its operator
turns the gallery on, and accepts the catalog only if the signature holds
([how the gallery works](https://github.com/taskto-ai/taskto/blob/main/docs/gallery.md)).

**Nothing is published yet.** The planned address is `https://gallery.taskto.ai/`. It works once the
first catalog is signed and online, and the public keys are then in `public-keys.txt`.

| File | What it is |
|---|---|
| `manifest.json` | the sequence, the dates and every entry in the release |
| `apps/<id>-<version>.json` | an app, in the format of the [bundled templates](https://github.com/taskto-ai/taskto/blob/main/docs/templates.md) |
| `skills/<id>-<version>.md` | a skill's instructions |
| `catalog.json` | the catalog, built from the rest and never edited by hand |
| `catalog.json.sig` | the owner's signature over the exact bytes of `catalog.json`; missing while a release waits for it |
| `public-keys.txt` | the one or two public keys a signature may be made with, one on a line; missing until the owner makes them |
| `scripts/` | the checks and the owner's signing script |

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
   version and change the version in the manifest, in both languages. Files of versions no longer
   listed can go.
2. If the last catalog is signed, raise the sequence, set the dates and delete `catalog.json.sig`:
   the signature is for the old catalog.
3. Build the catalog and check everything:

   ```sh
   (cd ../taskto && go build -o bin/taskto-gallery ./cmd/taskto-gallery)
   ../taskto/bin/taskto-gallery -dir . -first >catalog.new && mv catalog.new catalog.json
   scripts/check.sh ../taskto/bin/taskto-gallery origin/main
   scripts/test.sh ../taskto/bin/taskto-gallery
   ```

   `check.sh` finds the last signed release in the history and compares with it, so `-first` is right
   for building.
4. Try the app as an editor and as a viewer on a test server, with a throwaway signing key, and a
   skill with a real model, on material that hides an instruction and leaves facts out.
5. Open a pull request. Its check builds the catalog again with the tool of a pinned taskto commit
   (`TASKTO_COMMIT` in `.github/workflows/check.yml`), compares it byte for byte, refuses a published
   file that changed under its version, and installs and uses every entry with taskto's own tests.

Write everything yourself: no text, names or code from another product. Use made-up names in examples.
Present nothing as legal, medical or tax advice. An app ships no records. What the builder's preview
shows are sample rows the server makes from the fields.

## How it is published

A push to `main` runs `.github/workflows/publish.yml`. It publishes the catalog, its signature and the
listed files, and nothing else, to GitHub Pages as one deployment, and only if all of this holds:

- the signature verifies over the exact bytes of `catalog.json` with a key in `public-keys.txt`;
- the catalog hasn't expired;
- every listed file has the size and SHA-256 the catalog says;
- GitHub Pages is set to `gallery.taskto.ai`, and the commit is the newest on `main`.

With no signature it publishes nothing and says so, and what is online stays. Anything else that fails
is a red run. The private keys are never on GitHub, so nothing there can sign a catalog. A changed
`public-keys.txt` gives nobody access to a server either: each server trusts only the keys its operator
typed in.

GitHub Pages may serve the old catalog and the new signature together for about ten minutes after a
deployment. A server that fetches then refuses the pair, keeps what it has and tries again a day later,
or when its operator refreshes.

**The address and the keys must not change lightly.** A server doesn't follow redirects when it fetches
a catalog, and an installed app or skill is tied to the exact address and the key it came with. Under
another address or key it gets no more updates and has to be installed again. The address is a name of
our own so that the hosting can move without changing it.

## For the owner: the keys, once

On your own computer, with OpenSSL 3 or later (`openssl version`; macOS's own `openssl` is another
program, so install one with a package manager). In a clone of this repository:

```sh
mkdir -m 700 ~/gallery-keys
scripts/sign.sh keys ~/gallery-keys
```

It asks for a passphrase for each key and prints two public keys. `gallery-current.key` signs from now
on. `gallery-next.key` is for the day the current one is lost or has to be replaced: operators list both
public keys from the start, so changing to it breaks nothing for them. Keep both files offline, on two
separate media, with the passphrases somewhere else. The script refuses a folder inside a git repository.

Put the two public keys in `public-keys.txt`, one on a line, the current one first, and merge that
through a pull request. `scripts/sign.sh public <private key>` prints a public key again.

## For the owner: signing a release

1. Read what changed since the last release, and open the check of the newest commit on `main`. Its
   summary shows the sequence, the expiry date and the SHA-256 of `catalog.json`.
2. In an up-to-date clone:

   ```sh
   git switch main && git pull
   scripts/sign.sh hash
   git switch -c sign-release
   scripts/sign.sh sign ~/gallery-keys/gallery-current.key <the SHA-256 from the check>
   scripts/sign.sh verify
   git add catalog.json.sig && git commit -m "chore: sign the catalog" && git push -u origin sign-release
   ```

   `sign` refuses if the catalog isn't the one the check saw, and writes nothing unless the signature
   verifies. The private key stays where it is: only `catalog.json.sig` is committed.
3. Open the pull request, wait for the check and merge it. That publishes.
4. Compare what is online. The first line must be the same SHA-256, and the second `200`:

   ```sh
   curl -sS https://gallery.taskto.ai/catalog.json | openssl dgst -sha256 -r
   curl -sS -o /dev/null -w '%{http_code}\n' https://gallery.taskto.ai/catalog.json.sig
   ```

## Renewal: every 90 days

A catalog is valid for 90 days. After `expires_at` a server refuses it: installed apps and skills keep
working, but nothing new can be installed from the gallery. **Only the owner can renew it**, so start two
weeks before the date in `manifest.json`: raise the sequence, set `published_at` to today and
`expires_at` 90 days later, build the catalog, delete `catalog.json.sig`, merge, and sign as above. This
is needed even when no entry changed.

To stop using a key, sign the next release with `gallery-next.key`, make a new spare, and give operators
the new pair of public keys. An app or skill installed under the old key has to be installed again to
get updates.
