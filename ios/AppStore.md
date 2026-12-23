# Meridian on the App Store — release notes for P11

What the app needs before TestFlight and review: the owner's accounts and decisions, the metadata,
the review notes, the privacy answers, and the risks worth settling first. Engineering notes live in
`ios/CLAUDE.md`; the privacy manifest in `App/Resources/PrivacyInfo.xcprivacy`.

## Owner checklist (cannot be done from the repo)

1. **Apple Developer Program** membership (paid) — done: team `WK25TS8CXF` (`project.yml`).
2. **App Store Connect app record** — done: "Meridian: World News" (Apple ID 6816656398), bundle id
   `info.meridi.app` (registered through the API), SKU `meridian-ios`, English (U.S.). "Meridian"
   and "Meridian News" were taken; the home screen keeps "Meridian" (`CFBundleDisplayName`).
3. **App Store Connect API key** — done: a team key with the Admin role (xcodebuild's cloud-managed
   distribution certificate is refused to lower roles). On the release Mac the `.p8` lives in
   `~/.appstoreconnect/private_keys/` and its ids in `~/.appstoreconnect/meridian.env`
   (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH`, `DEVELOPMENT_TEAM`) — never in the repo.
   `scripts/archive.sh` signs and uploads with it; `node scripts/asc.mjs [METHOD] [route]` calls the
   App Store Connect API (reads freely, writes only with `--write`).
4. **Server**: deploy the moderation work (P4, commit 1562c5f and later) to meridi.info and set on
   Railway `ADMIN_TOKEN` (a long secret), `SUPPORT_EMAIL`, optionally `MODERATION_WEBHOOK_URL`. The
   app's comments, report, block and delete rely on those endpoints; App Review will try them.
5. **Moderation commitment**: reports reviewed within 24 hours (`scripts/moderate.mjs`), as the
   community rules promise.
6. **Decisions** below: full-text reading, age rating, screenshots.

Then: `ios/scripts/archive.sh` — the build lands in TestFlight after processing (internal testing
needs no review). Build 112 (1.0) went up on 2026-09-27; TestFlight's internal group "Internal" has
access to every build and holds the account holder only. The team has no registered devices, so the
archive is unsigned and the App Store export signs it (cloud-managed Apple Distribution certificate,
"iOS Team Store" profile). The API cannot create an app record: that one is made in App Store Connect (Apps ›
+ › New App: iOS, bundle id `info.meridi.app` once registered, SKU `meridian-ios`).

## Version 1.0 in App Store Connect (prepared 2026-09-27 through the API)

Description, keywords, promotional text, support and marketing URLs; subtitle and privacy policy
URL; primary category News; copyright "2026 Dmytro Bahrov"; release **manual** (nothing goes live
until someone presses Release); build **115** (the excerpt reader, the TestFlight fixes, the indigo
accent); 7 iPhone 6.9" (`APP_IPHONE_67`) and 7 iPad 13" (`APP_IPAD_PRO_3GEN_129`) screenshots —
`scripts/appstore-screenshots.sh` makes opaque JPEG copies in `screenshots/appstore-upload/`,
`scripts/asc-screenshots.mjs` replaces a set with them; free; 174 territories and new ones, **not
mainland China** (news apps need a licence there); review contact and notes; age rating answers
(App Store Connect computes **12+**); content rights: uses third-party content (feed headlines,
descriptions and images, credited and linked). The owner filled App Privacy and the EU trader
status in the web UI. **Submitted for review 2026-09-27 13:39 UTC** (review submission through the
API: `POST /v1/reviewSubmissions`, an item with the version, `submitted: true`) — Waiting for Review.
Release is manual: once approved, someone presses Release.

## 1.0 rejected → 1.0.1 (2026-09-28)

App Review stopped 1.0 (115) on 2026-09-27 with an automated "the app crashed on launch": no log,
no device, and nothing reproduced it on iOS 26 or 27 simulators. The owner's answer is **1.0.1
(120)**, built with **Xcode 27** (iOS 27 SDK; the app still runs on iOS 26.0 and later): the safety
pass (ios/CLAUDE.md "Nothing may end the app"), MetricKit crash reporting (`POST /api/diagnostics`,
deployed 2026-09-28) and what iOS 27 showed (the iPad Battle brief, the phone's story dock, iPad
search fields refusing taps). Done through the API on 2026-09-28: the rejected version record renamed
1.0 → 1.0.1 (`PATCH /v1/appStoreVersions/{id}` `versionString` — a version that was never released
can be; a second one cannot be created while it is open); build 120 attached (processed in two
minutes, export compliance from the Info.plist); the review notes open with a paragraph on the
rejection and ask for a crash log if it happens again; the owner published App Privacy with
*Diagnostics › Crash Data* and *Performance Data* (App Functionality, not linked, no tracking); the
same review submission sent back (`resolved: true` on the rejected item, then `submitted: true`) —
**Waiting for Review since 2026-09-28 12:52 UTC**. Release stays manual.

## 1.0.1 rejected under Guideline 1.2 → 1.0.2 (2026-10-06)

App Review (2026-10-06, iPad Air 11" (M3), 1.0.1 (120)) wanted all of Guideline 1.2's precautions for
anonymous posting. Added: age rating **18+** (`ageRatingOverrideV2 = EIGHTEEN_PLUS` on the app info's
age rating declaration), "Hide this comment" (at once, offline, for good), a report that hides at once,
and the support address in the app (Settings › Comments › Report abuse · contact, and the rules sheet).
The version record renamed 1.0.1 → 1.0.2, build **123** attached; the review notes open with an English
answer that cites the submission and maps the eight precautions to the app; the same submission sent
back — **Waiting for Review since 2026-10-06 13:24 UTC**.

## 1.0.3 — iPhone Duo (2026-12-23)

1.0.2 is on the App Store since 2026-10-16. **1.0.3** adapts the app to iPhone Duo (ios/CLAUDE.md "iPhone
Duo") and is built with Xcode 27.2. A new version record (1.0.2 was
released), build **125** attached; description, screenshots and review notes carried over from 1.0.2;
submission 90e586bc — **Waiting for Review since 2026-12-23 14:44 UTC** (edce3c20, sent at 12:18, was
withdrawn to add the iPhone Duo screenshots: they are locked while a version waits for review). Release is **automatic** after approval
(`releaseType` AFTER_APPROVAL, the owner's choice). What's New:

```
Made for iPhone Duo: open it and the feed and the story sit side by side, with nothing on the fold.
Fold or turn it while you read and your story stays with you.
```

## Creative assets and iPhone Duo (2026-10-06)

App Store Connect's "New Ways to Market Apps": a **product page header** (21:9, 3840 × 1646) and a
**search results asset** (3:2, up to 3840 × 2560), JPEG/PNG without alpha, uploaded in App Store
Connect › Manage your App Store assets — the web only: the API (OpenAPI 4.5) has no endpoint for them.
`scripts/creative-assets.sh` renders both from `scripts/creative/creative.html` (headless Chrome) over
the App Store captures into `screenshots/appstore/creative/` — one idea, "The world, sorted by
freshness", with Today on iPhone and iPad (Apple: one clear idea; show the interface in search).
**iPhone Duo** screenshots (outer 1398 × 2034, inner 2007 × 2853) are optional — without them the
6.9" set is scaled. 1.0.3 has ten (2026-12-23): one set of at most 10 holds both displays, uploaded on the
version page (App Previews and Screenshots › iPhone Duo) — the API (4.6.1) still has no Duo display type.
They were captured by hand on the newsroom with `duoctl` and `simctl io screenshot --display=1|3`, which give
the exact sizes; `appstore-screenshots.sh` has no Duo destination yet.

## Decisions to take before review

- **Full article text (Guideline 5.2) — decided (b), 2026-09-27:** the App Store build shows the
  headline, the feed's description and "Read the full story at …" (the publisher's page in the
  in-app browser); it never fetches, shows, summarizes or keeps the publisher's text
  (`ReaderPolicy.excerpt`). The reader stays in the code for publishers that allow it. Content
  rights: the app shows third-party content (feed headlines, descriptions and images, credited and
  linked).
- **Age rating.** User-generated comments (moderated) and news that reports violence: expect 13+ or
  16+ in Apple's current scale; answer "User-generated content: yes" and "Infrequent/mild violence
  (news)".
- **Screenshots** (ready, review them): `scripts/appstore-screenshots.sh` writes seven screens per
  device to `ios/screenshots/appstore/{iphone,ipad}/` — Today with the brief, a story with its key
  points, Bubble Battle, Ahead, Your Feed, the conversation, the feed further down in dark — on the
  6.9" iPhone 17 Pro Max (1320×2868) and the 13" iPad Pro in landscape (2752×2064), status bar at
  9:41 of the day they are taken (simctl cannot set the iPad's date, so the newsroom follows the
  day). The world is the App Store newsroom (`Tests/Newsroom`, generated by `scripts/newsroom.mjs`):
  invented outlets on `.example` domains, invented stories with no real people or brands,
  public-domain / CC0 photographs from Wikimedia Commons (`Tests/Newsroom/CREDITS.md`). The brief,
  key points and forecasts are scripted in the shape the on-device model writes and pass the app's
  own checks (`NewsroomIntegrationTests`). Captions or device frames are optional — App Store
  Connect takes the plain captures.

## Metadata (drafts)

- **Name** (≤ 30): `Meridian: World News` (the words of the name are indexed — keep them out of the
  keywords)
- **Subtitle** (≤ 30): `The world, sorted by freshness`
- **Promotional text**: `News from dozens of verified sources, newest first — with a daily brief,
  translation into your language and Bubble Battle: one story, every angle.`
- **Description**:
  ```
  Meridian gathers the news from dozens of verified sources and shows it the way it happens:
  newest first, from every side.

  • Today — the freshest stories as they break, with world clocks and a live "new stories" pill.
  • Brief — the key points of what is in view, written on your device with Apple Intelligence
    where it is available.
  • Translate — any story into your language, on your device when it can.
  • Your Feed — like or skip a few stories and Meridian learns your taste. Your preferences stay
    on this device.
  • Bubble Battle — the same story covered from the left, the center and the right, side by side,
    with how the coverage differs.
  • Ahead — a clearly labelled, speculative AI forecast of what may happen next, drafted on your
    device.
  • Comments — anonymous, moderated, with reporting and blocking.

  No account, no tracking. Saved stories read offline.
  ```
- **Keywords** (≤ 100, 98 used): `headlines,breaking,brief,digest,translate,bias,left,right,center,aggregator,summary,media,politics`
- **Category**: News. **Support URL** https://meridi.info/support · **Privacy policy**
  https://meridi.info/privacy · **Marketing URL** https://meridi.info

## App Review notes (draft)

```
No account is needed. The app shows news from public RSS feeds and news APIs, newest first: each
story shows the headline and the publisher's own summary from its feed, and "Read the full story
at …" opens the article on the publisher's site. The app does not reproduce articles.

User-generated content (Guideline 1.2): readers comment anonymously under a random ID. Before the
first comment they must accept the community rules (https://meridi.info/terms). A server-side
filter refuses slurs, threats and link spam. Every comment has a menu to report it (with a reason;
it disappears for the reporter at once and is hidden for everyone after three reports) and to
block its author (their comments disappear; unblock in Settings › Blocked commenters). Readers can
delete their own comments. Reports are reviewed within 24 hours; operators can hide, remove and ban.
To try it: open any story, scroll to Comments (or tap the comment button in the dock).

AI features run on the device with Apple Intelligence where available (the brief of the headlines in
view and the "Ahead" forecast — labelled SPECULATIVE / AI-GENERATED · NOT NEWS). Without Apple
Intelligence the brief is an extractive digest and the forecast button does not appear.

Translation uses Apple's Translation framework; language packs download only when the reader asks.
```

## Privacy answers (App Store Connect › App Privacy)

Matches the manifest: **no tracking**. Data collected, not linked to the user, for App Functionality
only: *User Content › Other User Content* (comments), *Identifiers › User ID* (the random anonymous
ID that signs comments, votes and reports; resettable in Settings), *Usage Data › Product
Interaction* (votes and reports), and — from the first build after 115 — *Diagnostics › Crash Data*
and *Diagnostics › Performance Data* (the MetricKit crash, hang, launch, CPU and disk reports iOS
hands the app on devices whose owners share analytics with developers; `POST /api/diagnostics`, no
identifier). **The owner must add the two Diagnostics types in App Store Connect before that build
is submitted.** Everything else — preferences, saved stories, the taste profile, translations done
on the device — stays on the device. Export compliance: the app uses only standard HTTPS
(`ITSAppUsesNonExemptEncryption = NO`).

## Still open in the repo

- `TestSupport` (the UI-test fakes, no fixture data) is embedded in Release builds as well; it is
  inert there (`#if DEBUG`), but could be split out of the shipped app.
- On a device with Apple Intelligence: the brief, key points and Ahead with the real model;
  Translation downloads; Instruments for a Release launch and scrolling hitches.
