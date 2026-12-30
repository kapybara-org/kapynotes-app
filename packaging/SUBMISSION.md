# Shipping Kapy Notes

One codebase, bundle ID `com.kapybara.kapynotes`, team `96V66447C6` (Kapybara LLC).

Store status as of 18 Nov 2026. Read the live state from the stores before
relying on it: `packaging/upload_ios.sh confirm` and `packaging/upload_play.py confirm`.

| Artifact | Channel | Status | Command |
|---|---|---|---|
| `KapyNotes-<version>.dmg` | Direct, kapynotes.com | **current plan** | `packaging/release.sh mac-direct` |
| `kapy-ios.ipa` | iOS App Store | **live, 1.29.0**; 1.32.0 (38) in review, phased release | `packaging/release.sh ios` |
| `kapy-android.aab` | Google Play | **live, 1.29.0**; 1.32.0 (38) in review, staged at 20% | `packaging/release.sh android` |

The product is called **Kapy Notes** in the Dock, on the Home Screen, in the
bundle (`Kapy Notes.app`), and in the in-app wordmark. The App Store listing
uses **Kapy Notes - Memo & Calculator**, which is exactly 30 characters.

Two deliberate exceptions:

- The **bundle ID** stays lowercase reverse-DNS, `com.kapybara.kapynotes`.
- The **DMG filename** has no space, `KapyNotes-1.0.0.dmg`, so the download URL
  needs no `%20`. The volume and the app inside it are both `Kapy Notes`.

Every one of these builds is obfuscated with its Dart symbols split out, so a
stack trace from a shipped build is unreadable on its own. `release.sh` keeps
the symbols under `build/release/symbols/<version>/<target>/`; the desktop
release workflow attaches them to the GitHub release as
`KapyNotes-<version>-symbols-<target>.zip`. Keep them with the release, and read
a trace with `flutter symbolize -d <that directory> -i <trace file>`.

---

## The Mac DMG

Everything but notarisation is wired up and verified. The exported app is signed
by `Developer ID Application: Kapybara LLC`, runs hardened, carries only
`app-sandbox` and `network.client`, and has no `get-task-allow`. `release.sh`
fails the build if that entitlement ever reappears.

The one remaining step is a notarisation credential, stored once:

    xcrun notarytool store-credentials kapynotes-notary \
      --apple-id <your-apple-id> --team-id 96V66447C6 \
      --password <app-specific-password>

The password is an app-specific one generated at appleid.apple.com, not the
account password. Then:

    packaging/release.sh mac-direct

That archives, exports, builds and signs the DMG, submits it to Apple, waits,
and staples the ticket. Confirm the result before publishing:

    spctl -a -vvv -t open --context context:primary-signature build/release/KapyNotes-1.0.0.dmg

You want `source=Notarized Developer ID`. Without the ticket it reads
`rejected / source=Unnotarized Developer ID`, which is what an unnotarised
build shows on every machine but the one that built it.

`SKIP_NOTARIZE=1` builds the DMG without contacting Apple, for local testing.

Bump `version:` in `pubspec.yaml` for each public build so the DMG filename and
the in-app version track the release.

### The installer window

The image opens onto Kapy's own artwork: the app on the left, Applications on
the right, and a dashed arrow between them. `packaging/dmg/` holds the pieces —
`background.tiff` (1x and 2x in one file) and `VolumeIcon.icns`. Both are
committed, so a release build only copies them in. Redraw them after a brand
change with:

    swift tool/generate_dmg_background.swift

`release.sh` positions the icons by scripting Finder, which macOS gates behind
Automation permission. **Run it from Terminal the first time** and approve the
prompt for "Terminal wants to control Finder"; permission cannot be granted
from a background process, and until it is the layout step is skipped with a
warning. The image it produces is still complete and installable — it just
opens as a plain Finder window, so check the window before publishing.

The window geometry lives in `release.sh` (`WINDOW_W`, `ICON_Y`, and friends)
and is duplicated in the drawing tool. They have to agree, or the icons land
off their cards.

---

## iOS App Store v1.0.0 — live

### App record values

Enter these values verbatim.

| Field | Value |
|---|---|
| App name | `Kapy Notes - Memo & Calculator` |
| Primary language | English (U.S.) |
| Bundle ID | `com.kapybara.kapynotes` |
| SKU | `kapynotes-ios` |
| Team | Kapybara LLC (`96V66447C6`) |
| Version | `1.0.0` |
| Build | `1` |
| Primary category | Productivity |
| Secondary category | Utilities, optional |
| Copyright | `2026 Kapybara LLC` (App Store Connect adds the © symbol) |
| Support URL | https://kapynotes.com/support |
| Marketing URL | https://kapynotes.com |
| Privacy Policy URL | https://kapynotes.com/privacy |
| Price | **Free at launch.** Paid is the eventual intent, but v1.0.0 ships free so the first submission does not wait on the Paid Apps Agreement. See *Going paid later* below. |

### English (U.S.) listing copy

All of the copy below, plus the subtitle, categories, privacy policy URL and
both screenshot sets, is already live on the record, with one exception:
the review notes, which are called out under **Review notes**. Re-push any
field with the same values if it is ever cleared.

**Subtitle** (28 of 30 characters)

> Notes with a live calculator

**Promotional text** (132 of 170 characters)

> Turn everyday notes into instant answers. Write calculations, conversions, budgets, plans, and lists in one calm, private workspace.

**Description** (727 of 4,000 characters)

> Kapy Notes is a fast, private notebook with a live calculator built into every line.
>
> Write a thought, type a calculation, and see the result right beside it. There is no mode switching, formula setup, or separate calculator required.
>
> USE IT FOR
> • Everyday notes and lists
> • Budgets and expense estimates
> • Currency, unit, and percentage calculations
> • Planning, journaling, and quick scratch work
>
> BUILT FOR FOCUS
> • Instant, editable calculations as you type
> • A clean layout for iPhone and iPad
> • Light and dark appearance
> • Notes stored locally on your device
> • No account, login, ads, or tracking
>
> Kapy Notes works offline for notes and calculations. An internet connection is used only to refresh currency exchange rates.

**Keywords** (97 of 100 bytes)

    notepad,math,budget,currency,converter,percent,lists,offline,private,productivity,journal,planner

**Review notes**

> This build has no in-app purchases, subscriptions, external purchase links,
> account, or login. All functionality is available immediately after launch.
> Notes and calculations are stored only on the device. The only network
> activity is an HTTPS refresh of public currency rates from Frankfurter, with
> ExchangeRate-API as a fallback; no note content is included. To test, enter
> `1250 + 8%` or `100 km / 2 h` on any line and the result appears beside it.

The copy above is **not yet on the record**. App Store Connect refuses a PATCH
to the review detail unless the four contact fields are sent with it, so the
notes still open with the old "This paid App Store build is the Pro Lifetime
edition" sentence. Paste the corrected text when you fill in the App Review
contact details, or the reviewer is told the app is paid while the listing
shows it as free.

### Repo-verified release settings

- [x] Bundle ID `com.kapybara.kapynotes`
- [x] Team `96V66447C6`
- [x] Version and build `1.0.0+1`
- [x] Automatic App Store signing export options
- [x] Universal iPhone and iPad target (`TARGETED_DEVICE_FAMILY = "1,2"`)
- [x] `ITSAppUsesNonExemptEncryption = false`
- [x] App privacy manifest is a Runner target resource
- [x] 1024 by 1024 marketing icon is present and opaque
- [x] Adaptive light/dark launch screen uses the canonical Kapy mark on iPhone and iPad
- [x] No analytics, crash-reporting, advertising, or IDFA SDK is in the iOS dependency graph
- [x] Privacy policy source exists at `/privacy`
- [x] Real two-pane iPad layout, not a stretched phone layout
- [x] Source-aware exchange-rate attribution and fallback link
- [x] `url_launcher_ios` ships an empty privacy manifest, so it adds no disclosures

### The iPad layout

A Universal app is reviewed on iPad, and until this release the app forced the
compact phone layout there: one column, a hamburger drawer, and most of a
13-inch display left empty. That is the shape of a Guideline 4.0 rejection.

The compact/wide switch is now decided by width alone, so iPad gets the same
sidebar and editor the desktop build uses. Two insets come
with that, because the wide layout is its own chrome rather than a `Scaffold`:
it takes the bottom safe area so the running total clears the home indicator,
and it lifts both panes over the software keyboard. Both are covered by tests
in `test/app_test.dart` under `window chrome`.

The compact layout still applies to every iPhone, and to an iPad in a narrow
Split View.

### Exchange-rate sources and attribution

Frankfurter is the primary source, using its public v2 USD rates endpoint. If
that request times out, returns an error, or produces an incomplete snapshot,
the app requests the existing ExchangeRate-API open endpoint instead. The two
datasets are never merged, and a failed refresh never replaces cached rates.

The source is persisted with each snapshot. Settings shows **Rates by
Frankfurter** for primary data, or the fallback's required **Rates By Exchange
Rate API** credit when that source is active, with the corresponding link and
the date the app refreshed the snapshot. Legacy source-less caches are credited
to ExchangeRate-API because that was the only provider used by those builds.
The labels, links, primary-only path, failover path, and cache preservation are
pinned by tests.

This source link is the app's only outbound link and the reason `url_launcher`
is a dependency.

### Apple-account and publishing checklist

- [x] Create an Apple Distribution certificate. Present as of September 2, 2026: `Apple Distribution: Kapybara LLC (96V66447C6)`.
- [x] Register the explicit App ID `com.kapybara.kapynotes` with no special capabilities. The exported IPA embeds `iOS Team Store Provisioning Profile: com.kapybara.kapynotes`, resolving `96V66447C6.com.kapybara.kapynotes`.
- [x] Create the App Store Connect app record using the settled values above. Created as app id `6807810082`. The version record was renamed `1.0` to `1.0.0` so it matches `CFBundleShortVersionString`.
- [x] Deploy the website. The homepage, privacy policy, support page, and terms all return HTTP 200 as of September 2, 2026.
- [x] App Privacy. **Was** *Data Not Collected*, which was true of 1.0.0 and
  false from 1.5.0 onward. Corrected and published on 2026-09-07, before the
  1.14.0 submission, to four types — account email, account id, note content
  and the pictures in a note — each **App Functionality** and **Linked to
  You**. All four are ciphertext to us and none is used to track, but "we
  cannot read it" is not a category Apple offers: uploading it is collecting
  it, and it is stored per account, so it is linked. The rate sources still
  receive only the connection metadata inherent to an HTTPS request, which the
  privacy policy discloses.

  **Updated again on 2026-09-08, before the 1.14.0 submission**, to add a
  fifth type: **Audio Data**, App Functionality, Linked to You. Voice notes
  record audio and — only for accounts that turned transcription on — send it
  to our server, which passes it to the selected transcription provider. It is
  the one thing in this app that leaves the device readable, so the same rule
  the four above were corrected under applies to it: uploading it is collecting
  it. The server does not retain the uploaded recording. Soniox files and jobs
  are deleted after processing, while OpenRouter requests require a
  zero-data-retention endpoint, but "kept by nobody" is not a category Apple
  offers either.

  `packaging/preflight_ios.sh` now derives the expected list from
  `packaging/privacy.json` instead of spelling it out, so an added type is one
  declaration edit plus its manifest mapping, and a category the script has
  never heard of fails loudly instead of passing.

  **Official launch update, 2026-09-13.** The published 1.24.0 record and the
  build 29 privacy manifest contain eight types: Audio, Device ID, Email
  Address, Name, Other User Content, Photos or Videos, Purchase History, and
  User ID. Each is App Functionality, Linked to You, and not used for tracking.

  It is **not in the public API** — `asc capabilities` classifies it
  `web-session`. Drive it with a web session and the canonical file:

      asc web auth login --apple-id hello@kapybara.company   # password + 2FA, once
      asc web privacy pull  --app 6807810082 --out packaging/privacy.json
      asc web privacy plan  --app 6807810082 --file packaging/privacy.json
      asc web privacy apply --app 6807810082 --file packaging/privacy.json --allow-deletes --confirm
      asc web privacy publish --app 6807810082 --confirm

  An app-specific password does **not** work for that login; it is the real
  Apple ID password plus a 2FA code. `--allow-deletes` is what removes the old
  `DATA_NOT_COLLECTED` tuple — without it you publish "collects nothing"
  alongside four collected types.
- [x] Complete the updated age-rating questionnaire. The repo audit supports **4+**: no in-app controls, messaging, user-generated network content, advertising, violence, sexual content, substances, gambling, loot boxes, or unrestricted web access. Submitted through the API; the record now reads `FOUR_PLUS` and Brazil `L`.
- [x] Content Rights is **Yes, rights are secured** (`USES_THIRD_PARTY_CONTENT`) because the app displays third-party exchange-rate data.
- [x] Export compliance answered itself. Build 1 processed `VALID` and reports
  `usesNonExemptEncryption = false`, picked up from `Info.plist`.
- [ ] Answer IDFA **No** when the submission flow asks. No advertising or IDFA
  SDK is in the dependency graph.
- [x] DSA trader status is **Active** across 27 EU countries, last updated
  14 June 2026. It lives at App Store Connect → Business → Agreements →
  Compliance, not on the app record.
- [x] Availability is set to 174 of 175 territories, with new territories opted
  in. **China mainland is excluded**: mainland distribution has required an ICP
  filing number for new apps since 1 September 2023, and Apple already reports
  `CANNOT_SELL` for that storefront. Re-enable it only alongside a filing.
- [x] Price is set to **Free** (USA base territory, price point `10000`). A free
  price schedule needs no Paid Apps Agreement, which is what unblocked the
  first submission.
- [ ] Accept the Paid Apps Agreement and finish banking and tax details before
  the app can ever be sold. Not required to ship v1.0.0 free.
- [x] Review notes are set on version 1.0.0, with `demoAccountRequired` false.
- [x] App Review contact details are filled in, and the review notes no longer
  describe the build as paid.
- [x] Release type is `MANUAL`. Note that it reverted to `AFTER_APPROVAL` once
  after a UI save, so re-check it just before submitting.
- [ ] **1.15.0 review notes need a paragraph about voice notes.** (1.14.0
  shipped widgets and went live without them, so the paragraph belongs to the
  version that actually carries the microphone.) A reviewer
  who taps the microphone gets a permission prompt and a recording, and that
  much needs no account. Transcription does: it is off until the account holder
  turns it on, behind a sheet that names Soniox and OpenRouter and says what is
  sent. Say that plainly, because a reviewer who does not find the transcript will
  otherwise report the feature as broken, and one who does find it will want to
  know where the audio went.
- [ ] **App Privacy must be published before the build is submitted**, not
  after. It is a separate record from the version, and a build that ships
  ahead of it is a build whose declaration is wrong for as long as the gap
  lasts. `asc web auth login` needs the real Apple ID password plus a 2FA
  code — an app-specific password is refused — so this step cannot be
  automated.

### The two gates

Both are read-only, so neither can damage a record:

    packaging/preflight_ios.sh --submission    the repo and the toolchain
    packaging/audit_ios.py                     the live App Store Connect record

Run the first before archiving. Run the second before opening App Store
Connect, and again just before submitting: it exits non-zero on a blocker, and
it re-reads the record rather than trusting what was set earlier. That matters,
because `releaseType` has silently reverted from `MANUAL` to `AFTER_APPROVAL`
after a UI save at least once.

`audit_ios.py` also compares the store's version string against `pubspec.yaml`.
The record was originally created as `1.0` while the build declared `1.0.0`,
which is the classic reason a processed build never appears in the version
dropdown.

**App Privacy is the one thing neither gate can check.** The apps resource
exposes no data-usage relationship of any kind, so *Data Not Collected* has to
be confirmed by eye in the UI. Everything else is read from the live record.

Three API shapes worth recording, because the obvious form returns 404 and
reads as "not configured" when the resource is really there:

- availability is `GET /v1/apps/{id}/appAvailabilityV2`, not
  `/v2/apps/{id}/appAvailability`
- a single territory toggles through `PATCH /v1/territoryAvailabilities/{id}`,
  while the `/v2/` form of that same path returns `NOT_FOUND`
- the age-rating questionnaire only accepts a complete payload; patching one
  attribute at a time always fails with `ENTITY_ERROR.ATTRIBUTE.REQUIRED`

### Screenshots

Both sets are required because the app is Universal. The approved sets live in
`packaging/store-assets/app-store/`, exported from Paper (see
`packaging/store-assets/README.md`):

- `iphone-6.9/` — 1320 × 2868, ten shots in upload order
- `ipad-13/` — 2752 × 2064, five shots in upload order

Apple files these two sizes under the older display-type enums,
`APP_IPHONE_67` and `APP_IPAD_PRO_3GEN_129`; the 6.9-inch and 13-inch enums do
not exist in the API. Screenshots, like the description and keywords, change
only with a new version, and each new version starts with the previous
version's set, so a set is uploaded once and then carries over.

### Pushing the listing

The Store listing workflow (`.github/workflows/store-listing.yml`) writes the
listing from the repository, so nothing is pasted by hand. It runs on Linux in
the store-release environment, and every part reads back what it wrote:

- `app_store_promo` sets the promotional text from `metadata/version/<version>`
  on the live version. Apple allows that at any time, without a review.
- `app_store_version` writes the name and subtitle (`metadata/app-info/`), the
  description and keywords (`metadata/version/<version>/`) and the screenshot
  sets above to App Store version `<version>`. It refuses unless that version
  is in Prepare for Submission, so run it after a held Store release
  (`ios_hold_submit`) has created the version and before it is submitted.
  What's New stays the release's.
- `play` is `upload_play.py listing` (see the Play section).
- `pictures_only` makes `app_store_version` and `play` send the pictures and
  nothing else, with no `metadata/version` folder needed.
- `dry_run`, on by default, prints what each part would change and writes
  nothing.

`packaging/asc_listing.py check` checks the copy's limits and the art's sizes
with no network.

The Store products workflow (`.github/workflows/store-products.yml`) creates
the talk time in-app products in one store per run with
`packaging/talk_products.py`; `packaging/talk_products.py plan` prints their
ids, names and prices with no network.

### Sending a version before the website names it

A version can go to App Review while kapynotes.com still names only the one
before it, and go out only when it's released by hand. Store release
(`.github/workflows/store-release.yml`) does it in three runs, all from the
release branch:

1. **Submit, released by hand.** Stores `ios`, `ios_manual_release` and
   `ios_review_notes_file` set to `packaging/store-notes/<version>/review-notes.txt`
   (with `ios_submit_only` if the build is already uploaded, and
   `ios_hold_submit` first if the listing is edited by hand). The changelog
   check is skipped. `prepare` sets `releaseType` to `MANUAL` however it got the
   version (created, found, or swapped in for one waiting for review) and reads
   it back; `submit` refuses to send a version that doesn't read `MANUAL`; and
   `status` reads it again after sending, because it has gone back to
   `AFTER_APPROVAL` by itself before. Approved, the version waits in Pending
   Developer Release and nobody gets it.
2. **Deploy the website's entry** for the version, then any download pieces.
3. **Release.** Stores `ios` and `ios_release_approved`, nothing else. It
   builds nothing and runs on Linux. If the version is in
   `PENDING_DEVELOPER_RELEASE` with this build attached, it checks
   changelog.json, asks Apple to release it and waits until App Store Connect
   says it's out. In any other state it changes nothing and fails, naming the
   state it found.

A swap with `ios_manual_release` renames the earlier version to the new one with
`releaseType` `MANUAL`, checks it, writes the review notes and only then sends
it. If any step after the cancel fails, the rollback puts the earlier version
back with the `releaseType` it had (`AFTER_APPROVAL` for every version so far)
and its own review notes and sign-in, and the read-back checks both.

**App Review notes and the demo sign-in** come from the file, never from a
paste. `[password]` and `[passphrase]` are filled from the
`STORE_REVIEW_PASSWORD` and `STORE_REVIEW_PASSPHRASE` secrets on the
store-release environment; the sign-in is `review@kapynotes.com`, marked as
required. The run refuses before changing anything when a secret is empty, a
placeholder is left or the notes pass 4,000 characters with the secrets in.
App Store Connect refuses the notes unless the four contact fields go with
them, so they're sent back as they are, or carried over from the newest earlier
version when a new version has no review details yet. Everything is read back,
and the log says only whether the notes, the sign-in and the contact fields
match: the logs are public, so neither secret, the notes nor a contact field is
ever printed, not even in an error.

### Build and upload

From `app/`:

    flutter build ipa --release \
      --export-options-plist=packaging/ExportOptions-ios-appstore.plist

The equivalent repository wrapper is:

    packaging/release.sh ios

Then confirm the record and deliver the build:

    packaging/upload_ios.sh

That looks the app record up by bundle ID, prints the build numbers App Store
Connect already holds, runs Apple's validation, and only then uploads. It needs
an App Store Connect API key; the script header explains the one-time setup.
Every upload needs a build number higher than the previous upload.

Transporter.app and Xcode Organizer deliver the same package if you would
rather click through it. The app record itself has to be created in the App
Store Connect UI either way, because Apple's API rejects CREATE on the apps
resource.

After processing, install the build through TestFlight on a real iPhone and
iPad. Attach the processed build to version 1.0.0, complete every required
metadata section, choose the release mode, and submit for review.

### Going paid later

This section is about the **App Store only**. Play works the opposite way and
a published free app can never be made paid there; see *Pricing* under Google
Play before applying any of this to Android.

On the App Store, free to paid is allowed at any time and needs no review. The
catch is that it is a one-way door for everyone who already downloaded: an App
Store purchase is permanent, so every free download keeps the app forever,
including every future update. Flipping the price to 19.99 later only affects
new users.

Two consequences worth deciding on before the free window gets long:

- Keep the free window deliberate and short if the plan is really a paid app.
  The giveaway is small at launch and grows with every download.
- When the time comes, a non-consumable **Pro Lifetime** in-app purchase is
  usually the better instrument than flipping the app price. It keeps free
  installs as the acquisition funnel and puts the paywall where you control
  it, rather than trading the whole funnel for a cold-start 19.99 listing.
  It does mean StoreKit work and a new App Privacy review, and the review
  notes above would have to stop saying there are no in-app purchases.

The website still sells the Mac build as Pro Lifetime at USD 19.99. That is
fine alongside a free iOS app, but do not add a purchase link for it inside
the iOS app: buying digital content used in the app has to go through Apple.
The app's only outbound link is the exchange-rate attribution, and it should
stay that way.

---

## iOS App Store 1.7.0

1.0.0 went live on 2026-09-05, released manually from `PENDING_DEVELOPER_RELEASE`
once review passed. The store record now sits seven minor versions behind the
app, so the next iOS submission is a 1.0.0 → 1.7.0 jump and the listing has to
catch up with it before the build does.

### The version needs no Xcode change

`ios/Runner/Info.plist` reads `CFBundleShortVersionString` from
`$(FLUTTER_BUILD_NAME)` and `CFBundleVersion` from `$(FLUTTER_BUILD_NUMBER)`, so
bumping `version:` in `pubspec.yaml` is the whole job — an iOS archive built
today is 1.7.0 (8). The `MARKETING_VERSION = 1.0` entries in
`Runner.xcodeproj/project.pbxproj` belong to the **RunnerTests** target only and
never reach the shipped bundle. Do not "fix" them to match; they are inert.

### Three listing fields are now wrong, and one of them fails review

Sync landed in 1.5.0 and the record still describes a 1.0.0 app that had none.
All three must be corrected **before** 1.7.0 is submitted:

1. **Description.** It says `• Notes stored locally on your device` and
   `• No account, login, ads, or tracking`. Accounts and an optional server
   copy both exist now. Suggested replacement for those two lines:

   > • Notes stay on your device unless you turn on sync
   > • Optional account for sync — no ads, no tracking

2. **Review notes.** They still open with "This build has no in-app purchases,
   subscriptions, external purchase links, account, or login." A reviewer who
   reads that and then finds a sign-in screen has been told the app does
   something it does not. This is the field most likely to cost a rejection.
   Note that the corrected 1.0.0 text in the section above was never pushed
   either — App Store Connect refuses a PATCH to the review detail unless the
   four contact fields go with it.

3. **App Privacy.** ~~Answered for an app that collected nothing.~~ Corrected
   on 2026-09-07 — see the checklist item above for what was published and how.
   The earlier plan here was *Other Data* with linking off; that was dropped for
   the more literal reading, because the ciphertext is stored per account and
   under-declaring is what gets an app removed rather than rejected.

   **The manifest in the binary has to agree with it.**
   `ios/Runner/PrivacyInfo.xcprivacy` declared an empty
   `NSPrivacyCollectedDataTypes` for the same eleven versions, and
   `preflight_ios.sh` asserted that emptiness as a PASS — so the gate agreed
   with the stale answer instead of catching it. Both are fixed; the preflight
   now checks the manifest against every declared type by name.

### What's New

Everything below is on iOS. Window pinning (1.6.0), the tray, the global
shortcuts and the self-updater are desktop-only and are deliberately absent.

> Sync, if you want it. Your notes on every device you own, encrypted on the
> device before they leave it — what reaches us is sealed, and we cannot read
> it. Signing in is your email and a six-digit code, with no password to invent.
> You pick an encryption passphrase that never leaves your device, and you are
> shown a recovery key once while you set up. Signing out leaves every note
> where it is.
>
> Export and import. Take every note out as a single .zip of markdown, readable
> in any editor, and read the same archive back later. The export lands in Files
> where you can move it anywhere. It is a copy you can take with you, not a
> scheduled backup, and the file is plain once it is saved.
>
> Links behave like links. Tap one to open or copy it, without changing the text
> you wrote.
>
> Kapy Notes opens on your latest note, ready for the next thought. Turn it off
> in Settings › General if you would rather keep your place.
>
> Copy Plain Text turns bullets and checkboxes into ordinary characters, so a
> list pasted into a message still reads as one.
>
> A line that counts something — 12 mangoes, 3 shirts — now totals like any
> other amount, and a labelled amount reads as its value.
>
> Kapy has moved into the header, and reacts to what you are doing.

### Build and upload

Unchanged from 1.0.0, and already scripted:

    packaging/preflight_ios.sh
    packaging/release.sh ios
    packaging/upload_ios.sh confirm     # record + the build numbers ASC holds
    packaging/upload_ios.sh upload      # validates, then delivers

`upload_ios.sh` reads `ASC_KEY_ID` and `ASC_ISSUER_ID` from
`packaging/.asc-credentials` and the key from
`~/.appstoreconnect/private_keys/`. That key carries App Manager, which is what
released 1.0.0 — so it is also enough to drive delivery from CI if an iOS
workflow is ever worth having. Export compliance still has to be answered on
each build before it can attach to a version.

---

## Google Play

**Live on the production track, serving version code 5 — that is 1.4.0.** The
three things this section used to call missing all exist now: the Play Console
listing, the upload keystore (`~/kapynotes-upload.jks`, with
`android/key.properties` pointing at it), and the service account. All of it is
reachable from this Mac, so `packaging/upload_play.py confirm` is the fastest
way to see what the Console actually holds:

    production   5                      completed
    beta         1                      completed
    alpha        no builds              draft
    internal     5                      completed

    packaging/preflight_android.sh --submission   repo, signing and listing art
    packaging/release.sh android                  signed AAB to build/release/
    packaging/upload_play.py                      confirm, validate, deliver

### App record values

Enter these verbatim. The app name matches the App Store record, and fits both
stores' 30-character limit exactly.

| Field | Value |
|---|---|
| App name | `Kapy Notes - Memo & Calculator` |
| Default language | English (United States) |
| Package name | `com.kapybara.kapynotes` (**permanent**, see below) |
| App or game | App |
| Free or paid | **Free.** Same reasoning as iOS: a paid listing needs a merchant account, and v1.0.0 should not wait on one. |
| Category | Productivity |
| Tags | Notes, Calculator, Productivity |
| Contact email | hello@kapybara.company |
| Website | https://kapynotes.com |
| Privacy policy | https://kapynotes.com/privacy |
| Support URL | https://kapynotes.com/support |

### English (U.S.) listing copy

`packaging/play_listing.json` holds this same text and is what
`upload_play.py listing` actually pushes. The version below is here to be read
and approved; if you change one, change the other. The character counts are
checked by the script before anything is sent, because Play truncates an
overlong field silently instead of refusing it.

Pushed to the record on 3 September 2026, along with all 17 graphics.

**App name** (30 of 30 characters)

> Kapy Notes - Memo & Calculator

**Short description** (78 of 80 characters)

> Notepad with a live calculator on every line. Budgets, units, currency, lists.

**Full description** (1,648 of 4,000 characters)

> Kapy Notes is a fast, private notepad with a live calculator built into every line.
>
> Write a thought, type a calculation, and the answer appears right beside it. There is no mode to switch, no formula to set up, and no separate calculator to open.
>
> WRITE THE WAY YOU THINK
> Start with a plain note and add numbers wherever they belong. Kapy Notes reads each line as you type and keeps a running total at the bottom, so a shopping list, a travel budget, and a project estimate can live in the same place as the rest of your writing.
>
> WHAT PEOPLE USE IT FOR
> • Notes - meeting notes, ideas, and everyday scratch work
> • Checklists - groceries, packing, and to-dos you can tick off
> • Journal - dated entries with automatic day separators
> • Math - budgets, splits, percentages, and estimates
> • Conversions - currency, length, weight, volume, and temperature
>
> CALCULATIONS THAT READ LIKE SENTENCES
> • 1250 + 8% for tax or a tip
> • 120 EUR to USD at refreshed exchange rates
> • 350 g to oz while scaling a recipe
> • 180 C to F
> • 100 km / 2 h
>
> PRIVATE BY DEFAULT
> • Notes are stored on your device, not on our servers
> • No account and no login
> • No ads, no analytics, and no tracking
> • Works offline; the internet is used only to refresh currency rates
>
> BUILT TO STAY OUT OF THE WAY
> • Light and dark themes that follow your system setting
> • A two-pane layout on tablets and a single column on phones
> • Search across every note
> • Bold, bullets, and headings when a note needs structure
> • Timestamps in the time zone you choose
>
> Kapy Notes is free to use and has no in-app purchases.
>
> Exchange rates are supplied by Frankfurter, with ExchangeRate-API as a fallback.

Play rejects promotional decoration in the title and short description:
no emoji, no ALL CAPS words, no "#1", no "best", and no price claims. The copy
above is already clear of all of them. The section headers inside the full
description are allowed, because Play only restricts the title and the short
description.

### Listing graphics

The listing art is committed under `packaging/store-assets/play-store/`, which
is where `upload_play.py listing` and `preflight_android.sh --submission` read
it from:

| Asset | Spec | File |
|---|---|---|
| App icon | 512 x 512, 32-bit PNG, **alpha required**, under 1 MB | `icon-512.png` |
| Feature graphic | 1024 x 500, 24-bit PNG, **no alpha**, JPEG also accepted | `feature-graphic.png` |
| Phone screenshots | 8 at 1080 x 1920, 9:16, no alpha | `phone/` |
| 7-inch tablet | 4 at 1920 x 1080, 16:9, no alpha | `tablet-7/` |
| 10-inch tablet | 5 at 1920 x 1080, 16:9, no alpha | `tablet-10/` |

The alpha rule runs in opposite directions for the two graphics, which is the
easy thing to get wrong; `preflight_android.sh --submission` now checks the
dimensions, the alpha channel and the file size of both rather than only
counting screenshots.

`upload_play.py listing` replaces only the slots whose images differ from these
files, and leaves a tablet slot alone until its folder exists. It commits with
`changesInReviewBehavior=ERROR_IF_IN_REVIEW`, so a release still in Google's
review is never cancelled or resubmitted: the push stops and says so. Google
reviews a listing change as well, and until that review is done a release
commit is refused the same way, so push the listing when no Android release
is about to go. `--dry-run` prints what would change and writes nothing.

The icon keeps the cream frame around the coral squircle on purpose. That is
what `values/colors.xml` sets as the adaptive-icon background, so the store
tile and the icon on the home screen after install are the same drawing.

A promo video is optional and there is none. Leaving it out is fine; adding one
later overlays a play button on the centre of the feature graphic, which is why
the artwork keeps its centre clear.

### Data Safety

Play's Data Safety form is stricter than Apple's App Privacy: it asks about
each data type separately instead of accepting one "not collected". The answers
below follow from the repo, not from intent.

- **Does your app collect or share any of the required user data types?**
  **No.** Notes, calculations and preferences are written to the app's own
  private storage through `path_provider` and never leave the device. There is
  no account, no backend, and no analytics, crash-reporting or advertising SDK
  in the dependency graph.
- The follow-up questions about encryption in transit, deletion requests and
  data types only appear once collection is declared, so the form ends there.
- **Advertising ID:** **not used.** No dependency merges
  `com.google.android.gms.permission.AD_ID` into the manifest.
- **Photos, files, location, contacts:** none requested.

The two bullets above are the answers for **1.0.0**, and both of the
statements that followed them have since stopped being true. The release
build now declares `RECORD_AUDIO` beside `INTERNET`, and the microphone *is*
requested — at the moment a recording starts, never at launch. What the form
has to say now is below, under "When sync ships".

Storing data locally is not "collection" under Play's definition, which covers
data transmitted off the device. The rate refresh sends no note content: it is
an unauthenticated HTTPS GET for public USD rates, and the provider receives
only the connection metadata inherent to any HTTPS request, which
`https://kapynotes.com/privacy` discloses.

### Content rating and target audience

The IARC questionnaire, answered from the same audit that produced the App
Store 4+ rating:

- Category: **Utility, Productivity, Communication, or Other**
- Violence, sexuality, language, controlled substances, gambling: **No** to all
- Does the app let users interact or exchange content? **No**
- Does the app share the user's location? **No**
- Does the app allow the purchase of digital goods? **No**
- Does the app contain unrestricted internet browsing? **No.** The single
  attribution link opens the system browser; there is no in-app browser.

Expected result: **Everyone / PEGI 3**, matching 4+ on the App Store.

Target audience: select **13 and over**. Including an under-13 group pulls the
listing into the Families policy programme, with its own design and ads
requirements, for no benefit here. Answer **No** to "could your app's store
listing unintentionally appeal to children".

Other declarations: ads **No**, app access **all functionality available without
special access** (there is no login), and **No** to the government, financial,
health and news app categories.

### Repo-verified release settings

- [x] Package name `com.kapybara.kapynotes` pinned by preflight
- [x] Version `1.0.0`, version code `1`, from `pubspec.yaml`
- [x] `targetSdk` 36 and `compileSdk` 36, from Flutter 3.50.4
- [x] `INTERNET` declared in the release manifest
- [x] `ACTION_VIEW` / `https` query present for the attribution link
- [x] Release build type resolves a real signing config
- [x] Manifest does not force `debuggable`
- [x] Only `INTERNET` is requested; no `AD_ID`
- [x] All 5 screenshots present for phone, 7-inch and 10-inch
- [x] Store icon and feature graphic generated and spec-checked
- [ ] Upload keystore created and `android/key.properties` written

**The API 36 gate is already live.** Since 31 August 2026, a new app must
target Android 16 to be accepted at all. This build targets 36, so it clears
it, but that is the deadline that would silently reject the first upload if
Flutter were ever pinned back.

### The package name is permanent

`applicationId` is `com.kapybara.kapynotes`, matching the iOS bundle ID. It was
briefly Flutter's default `com.kapybara.kapy_notes`, and was corrected before
the first upload because **Play has no rename**. A wrong ID on the first upload
means abandoning the listing and starting again with no installs, ratings or
reviews. `preflight_android.sh` pins the value so it cannot drift.

### Two bugs the Android build shipped with

Both were found while wiring this up, and both only affect release builds,
which is exactly why neither showed up in development:

- **`INTERNET` was missing from `main/AndroidManifest.xml`.** Flutter adds it
  to the debug and profile manifests for its own tooling, so every rate refresh
  worked locally and would have failed silently in production.
- **No `ACTION_VIEW` / `https` entry under `<queries>`.** Android 11 package
  visibility means `url_launcher` cannot see a browser without one, so the
  exchange-rate attribution link would have done nothing.

Preflight now fails on either.

### Signing

Release signing is supplied out of tree through `android/key.properties`, which
is gitignored along with `*.jks`. One command creates both the keystore and the
properties file, prompting for a password it never echoes or stores in history:

    packaging/create_upload_keystore.sh

It writes `~/kapynotes-upload.jks`, refuses to overwrite an existing keystore,
and prints the SHA-1 and SHA-256 fingerprints that Play shows under **App
integrity**. To do it by hand instead, copy `android/key.properties.example`
and run:

    keytool -genkey -v -keystore ~/kapynotes-upload.jks \
      -keyalg RSA -keysize 2048 -validity 10000 -alias upload

**Back that keystore up somewhere durable.** Play App Signing re-signs for
distribution, but the upload key is how Play recognises you; losing it means a
key reset with Google before you can ship another update.

Without `key.properties`, Gradle falls back to the debug key so
`flutter run --release` still works. That build is not uploadable, so
`preflight_android.sh --bundle` checks the signer certificate and fails on
`CN=Android Debug` rather than let one reach Play.

### What only the Play Console can do

- Create the app. The API cannot, exactly as with App Store Connect.
- The **Data Safety** form, the content rating questionnaire, and the target
  audience declaration. Data Safety is stricter than Apple's App Privacy: it
  asks about each data type separately rather than accepting a single "not
  collected".
- Create the service account grant. `upload_play.py` needs a Google Cloud
  service account that has been invited under Users and permissions.

Set up on 3 September 2026 as
`kapynotes-play-publisher@kapynotes-play.iam.gserviceaccount.com`, with app-level
release permissions on Kapy Notes only and no account-level grants. Two things
cost time and will cost it again on the next Google Cloud project:

- The Play Console **API access** page could not be found from account
  settings. It was unnecessary: create the project, enable the Google Play
  Android Developer API on it, create the service account, then invite its
  email under **Users and permissions**. That path does not depend on where
  the Console has moved the shortcut.
- Key creation was blocked by the organisation policy
  `iam.disableServiceAccountKeyCreation`, which Google auto-enforces on new
  organisations under Secure by Default. The fix is an override scoped to the
  one project, not the organisation: set enforcement Off, create the key, then
  set the project back to inheriting. Existing keys keep working, so the
  exception does not need to stay open. If the override appears to take and
  key creation still fails, the newer managed constraint
  `iam.managed.disableServiceAccountKeyCreation` is enforced too and needs the
  same treatment.

A 401 means the key or the API; `The caller does not have permission` means the
service account has not been invited to the app yet.

### Account type: organization, so no closed-test gate

Confirmed on 3 September 2026: the Kapybara LLC Play account is an
**organization** account, so it can publish straight to production.

This is what it avoids. A **personal** account created after 13 November 2023
must run a closed test with **12 testers opted in for 14 continuous days**
before it can even apply for production access, and that application is
reviewed for up to a week. "Opted in" means installed, not invited, and the
14 days reset if the twelfth tester drops out on day seven. Organization
accounts are exempt from all of it.

Internal testing is still worth one pass to check the signed bundle on a real
device, but it is a choice here, not a gate.

### Pricing: free, and it cannot be undone

**Play is not the App Store on this point.** On the App Store a free app can be
flipped to paid at any time. On Play, once an app is published free, **it can
never become paid** — the only direction that stays open is paid to free. The
Console says as much on the pricing page, and that sentence is the whole
decision.

**Free is the only option that fits the product plan**, which is settled as of
3 September 2026: a free basic app, plus a **Pro Lifetime** unlock at USD 20
that adds sync and a raised page limit. Both features are still to be built.

A Paid listing charges for the download itself, so it cannot express that plan
at all — it would put the USD 20 in front of the basic version instead of in
front of Pro. Free plus a one-time in-app product is the shape that matches,
and it is also what iOS does, so the two stores stay coherent for anyone who
owns both devices.

The permanent free-to-paid door closing therefore costs nothing here. What it
does close is the option of ever charging for the download, which is not the
plan and would contradict the free basic tier.

Leave **automatic protection** on. It adds an installer check that nudges users
who obtained the app somewhere other than Play back to Play. That costs nothing
here because the website deliberately sends Android and iOS to the stores and
offers no direct download — see the note at the top of
`website/src/pages/index.astro`. Revisit the toggle only if a direct APK is
ever offered, because it would then nag those users.

### Delivery

`upload_play.py` defaults to the `internal` track, which is visible only to
named testers, so a first delivery cannot land in front of real users by
mistake. Promote from the Console after checking the build on a device.

    packaging/upload_play.py --track internal

The listing screenshots are committed under `packaging/store-assets/play-store/`,
from the same scenes as the App Store set.

### Shipping 1.7.0, the first Play build with sync

Production is on 1.4.0. Going to 1.7.0 crosses 1.5.0, where accounts and sync
shipped, and that is what makes this more than a version bump. The build itself
is the easy half:

    packaging/preflight_android.sh --submission
    packaging/release.sh android                        # signed AAB, 1.7.0 (8)
    packaging/upload_play.py upload --track internal
    packaging/upload_play.py promote --track production --rollout 0.2

Version code comes from the `+N` half of `pubspec.yaml`, so it is 8 and Play
has not seen it. `promote` reassigns the code that was tested rather than
rebuilding, so production installs the exact bytes internal did.

**Three listing obligations come with sync, and two of them are removal-grade.**
Play enforces these after publication, not at review, so getting them wrong is
a takedown rather than a rejection:

1. **Data Safety is now a real disclosure.** The current answer is "no data
   collected", which stops being true the moment a build with sync reaches
   production. Two data types, and the second is the one easily missed:

   - **Personal info → Email address.** Optional, App functionality and
     Account management.
   - **App activity → Other user-generated content**, for the note text sync
     uploads. Optional, App functionality *only* — note content plays no part
     in managing an account. Not "Files and docs", which is for user files and
     documents; Google's description of Other user-generated content gives
     "notes" as one of its examples.

   Declare the note content even though it is end-to-end encrypted. Play asks
   whether data is *collected*, not whether it is legible to us — we transmit
   and store it, so it is. Nothing is *shared*: R2 is our own storage, not a
   third-party recipient.

   **Voice notes add a third type and the first genuine third party.**

   - **Audio → Voice or sound recordings.** Optional, App functionality.
     Collected only for accounts that turn transcription on; a recording made
     without it never leaves the device.
   - The microphone permission is now declared, so the form's question about
     it has to be answered rather than skipped.
   - **This is the one to think about before answering "shared".** Everything
     else goes to R2, which is our own storage and not a recipient. A
     recording goes to Soniox or OpenRouter, which are different companies
     processing content on our behalf. Play's service-provider carve-out
     plausibly covers it, but that is a judgement rather than a fact, and it
     is the sort of judgement worth writing down with a date and a name
     against it before the form is submitted.

   **Photos and videos → Photos.** That day came: images shipped in 1.13.0,
   `lib/images/image_picker.dart` exists, and `lib/sync/image_sync.dart`
   uploads them through `createAttachment`. Optional, App functionality.

   **Personal info → User IDs**, for the account id a synced note is stored
   against. Optional, App functionality and Account management.

   Still do **not** declare Files and docs: that is for user files and
   documents, and nothing here collects one.

   The published iOS App Privacy record is the list to mirror, because it is
   the one that has been checked against the code and submitted. Read it with
   `asc web privacy pull --app 6807810082`; for the 1.24.0 launch it is eight
   types — Audio, Device ID, Email address, Name, Other user content, Photos or
   videos, Purchase history, and User ID — all App functionality, all linked
   to the user, and none used for tracking.
2. **In-app account deletion — done, as of the sync release.** Recorded here
   because the form asks and the answer used to be no.
   `lib/ui/account/sync_pane.dart` has a Delete account flow behind a typed
   confirmation, `DELETE /account` erases the user on the server (refused with
   `owned-spaces` while the caller still owns a shared space), and
   kapynotes.com/support carries both `#deleting-your-data` and
   `#delete-your-account`. The second is the URL Play's form wants: it asks for
   a route that does not require installing the app, which matters for someone
   who has lost the device.

   Both stores require it once an app can create accounts: Apple under review
   guideline 5.1.1(v), where it is a rejection, and Play under its User Data
   policy, which enforces after publication as well as before.
3. **The store description contradicts the build.** `play_listing.json` says
   "Notes are stored on your device, not on our servers" and "No account and no
   login" under PRIVATE BY DEFAULT. Both are accurate for the 1.4.0 that is
   live and wrong for 1.7.0. Do not push the listing before the build — the
   copy must not describe sync while production still serves 1.4.0. Replacement
   for that block:

       PRIVATE BY DEFAULT
       • Your notes stay on your device unless you turn on sync
       • Sync is end-to-end encrypted — we cannot read your notes
       • Optional account, used only for sync; no ads, analytics, or tracking
       • Works offline; the internet is used for sync and exchange rates

   `releaseNotes` still says "First release of Kapy Notes for Android" and
   needs the 1.5.0-to-1.7.0 story instead. The iOS *What's New* under
   **iOS App Store 1.7.0** covers the same ground and can be reused nearly
   verbatim, minus the App Store phrasing.

Order that respects all three: upload to internal → push the corrected listing
and Data Safety → promote to production. If a social login is ever added, Sign
in with Apple becomes mandatory on iOS; email codes alone do not trigger it.

### App access, and the demo accounts both stores need

The App content declaration says *all functionality is available without
special access*. That was true of 1.4.0 and has been false since sync. A
reviewer cannot reach sync or sharing, which now means they cannot reach the
blocking and reporting they are being told exists. Apple asks for the same
thing in the App Review notes.

**One pair of accounts serves both stores**, and the fields below are written
to be pasted into either. Two pairs would double what has to be kept alive to
buy protection against a case the instructions already handle: a reviewer who
leaves the shared space can build another, because the steps are in the same
field as the password.

Two things make handing over credentials harder here than in most apps, and
both are solved rather than worked around:

- **Signing in is a code we email.** A reviewer cannot receive it. So each
  account was given a password through the ordinary reset flow, which is
  reusable and does not expire — exactly what Play asks for.
- **Signing in is not enough, because the notes are encrypted.** An account
  with no key bundle lands on "choose a passphrase"; one whose passphrase we
  did not hand over lands on a locked app. Either reads as a broken build, so
  the passphrase goes in the *other information* field.

`test/sync/seed_review_accounts_test.dart` does the encrypted half and is
re-runnable: it signs in, creates or opens the key bundle, accepts the sharing
terms, and leaves a shared space with a note in it, so sharing can be reviewed
without the reviewer having to build one out of two accounts and four syncs.

The password and the passphrase live only in Infisical (project KapyNotes,
environment Production) as `STORE_REVIEW_PASSWORD` and
`STORE_REVIEW_PASSPHRASE`, with the two addresses beside them as
`STORE_REVIEW_EMAIL_A` and `STORE_REVIEW_EMAIL_B`. This repository is public,
so neither value is ever written here, in a test or in a script: copy them from
Infisical into each store's fields. Both accounts share one password and one
passphrase deliberately: one thing to paste, one thing to get wrong.

**Google Play → App content → Sign in details**, entry `Reviewer account
(sharing demo)`:

| Field | Value |
| --- | --- |
| Name | `Reviewer account (sharing demo)` |
| Username | `review@kapynotes.com` |
| Password | `STORE_REVIEW_PASSWORD` from Infisical |

The live text of that entry is in Play Console, and the values only in
Infisical. Play's field for the other information takes at most 500
characters, so its text is shorter than the steps below and not a copy of
them. The steps are the ones in 1.39.2's App Review notes
(`packaging/store-notes/1.39.2/review-notes.txt`), which match 1.39.2's
screens. There the release workflow fills `[password]` and `[passphrase]`
from the `STORE_REVIEW_PASSWORD` and `STORE_REVIEW_PASSPHRASE` secrets:

> Our sign-in emails won't reach you, so please use the password:
> 1. Open Settings (on an iPhone, the round button at the top right of Notes;
>    on an iPad, in the side bar) > Account & sync.
> 2. Tap Continue with email.
> 3. Enter review@kapynotes.com and [password], then tap Sign in. No code is
>    needed.
> 4. The notes are end-to-end encrypted, so you're asked to unlock them: enter
>    [passphrase] and tap Unlock.
>
> A shared space is already set up. Its other member, review-b@kapynotes.com,
> has the same password and passphrase.
>
> Block and report: Settings > Sharing (on any invitation), and a note's Share
> sheet (beside a member, and Report this note).

Apple's notes carry that base text plus a paragraph per release, because App
Review reads them against the build in front of them rather than against the
listing. **1.15.0 adds voice notes**, and two sentences in the 1.14.0 notes
become false the moment it ships:

> New in 1.15.0: voice notes. Tap the microphone in a note's footer and talk;
> the recording lands in the note as a chip you can play back. This needs no
> account and no network — the audio stays on the device, and the microphone
> prompt is the only thing you have to accept.
>
> Turning speech into text is a separate, opt-in step. It is off until the
> account holder turns it on in Settings > Voice notes, behind a sheet that
> names Soniox and OpenRouter as processors and says exactly what leaves the
> device.
> Nothing is transcribed before that consent is given, so a reviewer who
> records and never opens Settings will correctly see a recording with no
> transcript — that is the intended behaviour, not a failure. Audio sent for
> transcription is not stored by our server; Soniox data is deleted after
> processing and OpenRouter is restricted to zero-data-retention endpoints.
> It is used only to produce the text that comes back.
>
> Note that the wide widget's "Dictate" button now starts this recorder, where
> in 1.14.0 it only raised the keyboard for system dictation.

The second paragraph is the one that earns its place. A reviewer who records
and finds no transcript has found the feature working exactly as designed, and
without that sentence the obvious report is "transcription does not work". The
third matters because 1.14.0's notes state in as many words that *the app does
not record audio itself in this version* — a sentence that has to be retracted
in the same breath as the build that retracts it.

The first line is the one that is easy to leave out and expensive to. Signing
in normally means a code we email, and a reviewer who waits for one waits for
an email they will never get, which is indistinguishable from credentials
that do not work. The password, with no code, is the way in for them.

**Both addresses are on `kapynotes.com`**, so a reviewer reading them sees the
product they are reviewing rather than a company they have never heard of. A
reviewer never has to receive mail at either one: the password from Infisical
is what they sign in with, and it does not expire.

Getting them there took two codes each, and the two addresses are not equal.
`review@kapynotes.com` is redirected to a mailbox we read, so its codes arrive
by themselves. `review-b@kapynotes.com` is an alias: Google accepts mail for
it, but the redirect matches `review@` exactly, so its codes land in the
`review@` mailbox and have to be read there. Plus-addressing (`review+b@`)
does not survive the redirect either, which is why the second account is
hyphenated.

The way to tell "this address does not exist" from "it exists but is not
redirected" is to ask Google, since a code that never arrives looks the same
either way:

    python3 - <<'EOF'
    import smtplib
    s = smtplib.SMTP('smtp.google.com', 25, timeout=15)
    s.ehlo('kapynotes.com')
    s.docmd('MAIL FROM:', '<probe@kapynotes.com>')
    print(s.docmd('RCPT TO:', '<review-b@kapynotes.com>'))
    EOF

`250` means the address resolves and the silence is a redirect problem; `550`
means it was never created. There is no catch-all, so an address nobody made
answers `550`.

`test/sync/retire_old_review_accounts_test.dart` closes a superseded pair, and
exists because the order is not obvious: an account that owns a team space is
refused deletion, so the space is stopped first, which brings its notes home
to the owner's personal space rather than destroying them. Same gating as the
seed, and it deletes accounts in production, so it wants reading before it is
run.

### Shipping 1.11.0, the first build with sharing

**Internal already has it.** Version code 12 was uploaded to the internal
track on 6 September 2026, so the sharing build can be checked on a real
device against the live server. Production is still 1.4.0 and beta is still
1.0.0, which is why nothing below is urgent — but every item is required
before 12 is promoted anywhere users can reach.

The three obligations from the 1.7.0 section still apply, and account
deletion is no longer one of them: it shipped in 1.8.0, in the app and on the
server, with `/support#delete-your-account` describing the email route.
Sharing adds two more, and the first is the one that is easy to miss because
it is not about privacy at all.

1. **The content rating questionnaire, and the policy that answering it
   honestly pulls us into.** Question 17 of 20 is *Online Interaction or
   Content Exchange*, and Google's test is whether "users can freely exchange
   content they have created". A shared note is exactly that, so it is **Yes**;
   the carve-out for "multiplayer functionality by itself (with no means for
   communication or sharing)" does not reach us.

   Answering Yes puts the app inside the **User Generated Content policy**,
   which defines UGC as "content that users contribute to an app, and which is
   visible to or accessible by at least a subset of the app's users". The
   tiers, and where we land:

   - one-to-one interaction with specific users -> **in-app blocking**
   - closed networks of identified users -> **in-app reporting** of content
     and users
   - public UGC -> both

   Plus a Terms of Use the person affirmatively accepts before taking part.
   In force since 15 April 2026, enforced after publication. There is **no
   exemption** for private sharing, for collaboration tools, or for content
   the developer cannot read.

   **All three are built**, as of the release that follows 1.11.0. Blocking is
   an address the server refuses to relay invitations from, offered on every
   invitation and on every member; reporting covers invitations, notes and
   people; the sharing rules are accepted once, and every door into sharing is
   closed until they are. The one that needed a decision rather than code was
   reporting a note, because we cannot read one: the app asks, in the moment,
   whether to send a copy of that single note, and files the report either way.

   So the questionnaire's User Content Sharing section reads:

   | Question | Answer |
   | --- | --- |
   | Natively allow users to interact or exchange content | **Yes** |
   | Is shared UGC the *primary* source of content | **No** |
   | Public sharing of nudity | No |
   | Public sharing of graphic violence | No |
   | Ability to block users or UGC | **Yes** |
   | Ability to report users or UGC | **Yes** |
   | Chat moderation | No (there is no chat) |
   | Interactions limited to invited friends only | **Yes** |

   The second row is the one worth getting right. This is a notepad; the
   content is the user's own writing, and most people will never share a note.
   Answering Yes there would describe a social platform, push the rating, and
   invite obligations that belong to a different product.

   **Apple asks for the same things in one guideline and one breath.** 1.2
   wants filtering, reporting, blocking, and published contact information.
   Three of those exist. Filtering is the one that cannot exist for note
   content, and the review notes should say so plainly rather than leave it to
   be discovered: we cannot filter what we cannot read, the surfaces we *can*
   see are space names and the addresses on invitations, and note content is
   covered by report plus block plus terms. That is the same answer every
   end-to-end encrypted messenger on the App Store gives.

   One thing that came out of building it and is worth recording, because it
   was a live bug rather than a policy question: the invitation email used to
   carry the space's name, which is sixty characters of free text. That made
   this server a machine for delivering a stranger's words to any address
   somebody named, over our domain. The name now appears in the app after the
   invitation is opened, and the email carries only the sender's verified
   address and the link.

2. **Data Safety gains the invitee's address, not just the account's.**
   The email address disclosure the 1.7.0 section already requires covers the
   signed-in user. Sharing also transmits an address the user *types about
   somebody else*, and the server emails that person an invitation. It is the
   same declared type — **Personal info -> Email address** — so the form does
   not change shape, but the purpose does: it is now App functionality and
   Account management for the account holder, and App functionality for the
   invitee.

   **Nothing moves to "shared".** Play defines sharing as transfer to a third
   party, and excludes transfer that the user themselves initiates and
   expects. A note reaching the person you deliberately invited is exactly
   that exclusion. R2 and the sync server remain our own storage. So the
   answer to "is any data shared" stays **No** — but write down *why*, because
   the intuitive reading of a feature called sharing is the opposite.

3. **The listing copy is updated in `play_listing.json` and must not be
   pushed yet.** It now describes sync and sharing, which is right for 12 and
   wrong for the 1.4.0 users still see. `upload_play.py listing` publishes
   immediately and to every track at once; the bundle upload sends only
   `releaseNotes`, which is why 12 could go to internal without touching it.

Order: build blocking, reporting and terms acceptance (**done**) -> upload
that build to internal -> re-answer the content rating questionnaire and Data
Safety in the Console -> push the listing -> promote to production with a
staged rollout.

Nothing here forces the last step to be soon. The desktop build has sharing
and owes none of it, so step 4 of `docs/collaboration.md` — ship it and watch
— can be watched there. What has changed is that the reason to wait is now
"we have not seen whether anyone uses this", rather than "we would be out of
compliance if anyone did".

### What changes when Pro Lifetime ships

Nothing below blocks v1.0.0. It is listed here because the free listing is
being published on the assumption that all of it is possible later, and it is.

- **Product type.** Pro Lifetime is a Play **one-time product**, configured as
  non-consumable so the entitlement is permanently owned and restores on a new
  device. It is not a subscription and not a listing price.
- **Play Billing is mandatory** for unlocking in-app features on Android. The
  Mac build sells the same Pro Lifetime for USD 19.99 direct from the website;
  honouring a licence bought there is fine, but the Android app must not gain
  a link or prompt that steers users to buy it outside Play. Anti-steering
  rules have been moving since the Epic litigation, so re-check them at
  implementation time rather than trusting this paragraph.
- **Start the payments profile early.** Selling anything needs a Play payments
  profile with bank and tax details, and verification is not instant. It is not
  needed to publish v1.0.0 free, so it is the thing most likely to be left
  until it is urgent.
- **Listing declarations change.** The store gains an "In-app purchases" badge
  and the price range. The iOS review notes and this document both currently
  state there are no in-app purchases; both have to stop saying that.
- **Data Safety changes with sync, not with billing.** Sync moves note content
  off the device, which turns the current "no data collected" answer into a
  real disclosure covering what is uploaded, that it is encrypted in transit,
  and that users can request deletion. That is the same release that owes Play
  in-app account deletion, above.

### Official launch 1.24.0 Data Safety declaration

The historical release notes above describe what each feature changed. The
package-wide declaration that replaces all of those snapshots for 1.24.0 is
`packaging/play_data_safety.csv`. It is generated from Google's current full
template and checked before upload:

    SSL_CERT_FILE=/etc/ssl/cert.pem python3 packaging/generate_play_data_safety.py
    python3 packaging/upload_play.py data-safety
    SSL_CERT_FILE=/etc/ssl/cert.pem python3 packaging/upload_play.py data-safety --confirm

The first upload command is deliberately a dry run. `--confirm` is required
because the API replaces the declaration for the whole package.

- Collection exists, all collection is encrypted in transit, and users can
  request deletion both in the app and through the published support route.
- Name, email address, user ID, purchase history, profile photos, other
  user-generated content, and the sync device identifier are optional,
  collected, retained, and not shared. They are used for app functionality;
  the first four account-related types also serve account management.
- Voice recordings are optional, collected for app functionality, processed
  ephemerally for cloud transcription, and not shared.
- Note text, note photos, note videos, and stored recordings are excluded from
  the declaration because the sync copies are end-to-end encrypted and cannot
  be read by Kapy Notes or an intermediary. Photos are still declared because
  the optional collaborator profile photo is intentionally readable.
- Soniox and OpenRouter process opted-in cloud speech; Cloudflare stores only
  end-to-end encrypted attachment objects in R2; RevenueCat handles purchases.
  They act as service providers, so transfers to them do not count as sharing
  under Play's service-provider exception. A collaborator
  receives content only through a specific user-initiated sharing action,
  which is also excluded from Play's sharing definition.
- There is no advertising, analytics SDK, location inference, contacts access,
  browsing-history collection, or crash-reporting service in the release.

These answers were re-audited against the 1.24.0 app and server, not copied
from the original local-only 1.0.0 declaration.
