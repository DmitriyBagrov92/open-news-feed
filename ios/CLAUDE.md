# Meridian for iOS — engineering notes

Native SwiftUI client of the Meridian API (docs/ARCHITECTURE.md is the contract; the Node server in
this repo is the single source of truth). iOS 26.0+, iPhone (iPhone Duo too) + iPad, real Liquid Glass. The plan and
phase status live in `~/.claude/plans/swirling-forging-tower.md`.

## Build & test

```bash
cd ios
xcodegen generate                 # Meridian.xcodeproj is generated, git-ignored, never hand-edited
scripts/test.sh unit              # Swift Testing, iPhone 17 / iOS 26.4
scripts/test.sh integration
scripts/test.sh contract          # boots server.js (FEED_FIXTURE) on :4174, live client against it
scripts/test.sh acceptance        # XCUITest on iPhone 17 + iPad Pro 13" (M5), iOS 26.4 then iOS 27.0
scripts/test.sh                   # all of the above (the gate)
TEST_RUNNER_PERF=1 xcodebuild test … -only-testing:MeridianUITests/PerformanceTests
                                  # launch + scrolling metrics (outside the gate; see "Performance")
scripts/screenshots.sh            # review captures on the fixtures (ios/screenshots/, git-ignored)
scripts/appstore-screenshots.sh   # App Store captures on the newsroom (ios/screenshots/appstore/)
scripts/archive.sh                # Release archive + App Store Connect upload (ios/AppStore.md)
node scripts/asc.mjs GET /v1/apps # the App Store Connect API (key from ~/.appstoreconnect/meridian.env)
```

Toolchain: **Xcode 27.2** (27B52, iOS 27.2 SDK, `/Applications/Xcode_27_2.app`; the iPhone Duo APIs need
the 27.1 SDK or later, and only apps built with it fill the Duo's screens) — the scripts
pin it through `DEVELOPER_DIR`; the app still runs on **iOS 26.0** and later (`deploymentTarget`), so the
gate runs every scheme on the iOS 26.4 simulator runtime and the acceptance suite once more on iOS 27.0
(what App Review uses). Builds up to 1.0 (115) came from Xcode 26.2 (`/Applications/Xcode.app`, 17C52).
iOS 27.0 simulators (runtime 24A434) have no Apple Intelligence model assets (generation fails, the brief
is the local digest), and on this macOS 26.6 host every NEW iOS 27 simulator's PosterBoard crashes once at
its first boot (`pf_posterPathInstanceURLForVersionsURL` assert, also without the app installed) — not
ours; reuse booted simulators. `SystemLanguageModel.tokenCount` is iOS 26.4 API: behind
`#available(iOS 26.4, *)` if it is ever used. Any web/server change also needs `npm test` green.

Generated data (commit the outputs; the gate fails on drift):
- `node ios/scripts/export-golden.mjs` — input→output vectors from the pure web modules
  (`Tests/Fixtures/golden/`). Swift ports must reproduce them.
- `node ios/scripts/capture-fixtures.mjs` — every endpoint captured from the real server in fixture
  mode, frozen clock `2026-09-26T12:00:00.000Z` (`Tests/Fixtures/api/`).
- `node ios/scripts/sync-strings.mjs` — `CoreModels/Resources/Localizable.xcstrings` from the web's
  English table (`public/js/i18n.js`) + `CoreModels/Strings/strings-ios.json` (iOS-only keys).
- `swift ios/scripts/app-icon.swift <appiconset>` — App Icon from the brand mark (no alpha).
- `node ios/scripts/newsroom.mjs [--images]` — the App Store newsroom (`Tests/Newsroom`): the
  fixtures' shape with invented outlets, stories and comments, `ai.json` for the scripted model,
  `CREDITS.md`; `--images` downloads its public-domain / CC0 photographs into `images/`
  (git-ignored). Real outlets, people and brands never appear in marketing captures.

## Modules (dependencies point downward)

| Module | Owns |
|---|---|
| CoreModels | Codable wire types (tolerant decoding), `Timestamp` (epoch ms like `Date.parse`), `RelativeTime`, `SourceHue`, `Provenance` + `CountryNames`, `L10n.t(key, vars)`, `Preferences`, `TasteProfile`, JS-compat helpers (`stableSorted`) |
| Networking | API client, `APIError`, request budget, Keychain author id, reachability |
| Persistence | `PreferencesStore`, SwiftData library (saved + onboarding likes; each keeps its extracted text so it reads offline — never fetched with the list) |
| Intelligence | `Translator` / `Summarizer` ladders (on-device → server → local; `contrast` for Battle), `LanguageModelClient` (the on-device model as a dependency), `Forecaster` + `ForecastKit` (ai.js forecast: prompts, pool order, sanitizer), `TasteEngine` (recommend.js), `BattleBrief` (battle-brief.js), local ports (brief digest, extractive) — no Apple AI imports |
| AppleAI | the only importer of FoundationModels + Translation: `LanguageModelClient.apple()` (+ `ModelGate`), `OnDeviceTranslation.apple(broker:)`, `TranslationHost` |
| DesignSystem | tokens, glass components, image pipeline, flags, avatars, ambient background |
| ArticleKit | `ArticleStateStore`, cards, `FeedLayout`, swipe, `StoryRoute` / `openStory` / `storyList`, `ExtractionCache` (the session's extractions, shared by the story view and saving) |
| Feed / Story / YourFeed / Battle / Settings features | screens; features never import each other |
| AppFeature | root tab view ⇄ sidebar, `AppRouter` (per-tab story paths / panes), `StoryStack` |
| TestSupport | fakes + `LaunchContract` (Tests/Shared) — test targets and the app's `#if DEBUG` UI-test root only |

## Rules

- **Parity first.** Behaviour comes from `public/js/*` (file:line refs in the plan). Pure logic is a
  port checked by golden vectors; deliberate deviations are listed in the plan and pinned by tests.
- **JS semantics in ports:** insertion-ordered maps → `OrderedDictionary`; `Array.sort` is stable →
  `stableSorted`; string lengths/limits are UTF-16 (`utf16.count`); JS regexes are not Swift regexes
  (ASCII `\d`, `\w`, `\b` unless the web uses the `u` flag); time math in integer milliseconds.
- **Untrusted content:** links only from `WebURL.http` (http(s)), images via `WebURL.image` (https,
  http upgraded), country codes via `Provenance(code:)`. Never render feed HTML.
- **Liquid Glass on chrome only** (tab bar, toolbars, chips, pills, brief/forecast cards, toasts,
  time chip/rail). Rows and posters are content — the photos are the material (HIG).
- Every user-facing string goes through `L10n.t` with a web key or an `ios.*` key in
  `strings-ios.json`; never a literal in a view.
- Features open stories through the `openStory` environment action with a `StoryRoute`; AppFeature
  owns navigation (push on compact, `.inspector` pane on regular). The surface puts its list in
  `storyList` (a `StoryListRef` to a source read only on tap — never the array itself).
- **Environment values must be `Equatable`, compared by identity where they hold a reference or a
  closure** (`OpenStoryAction(id:)`, `StoryListRef`, `CardActions(id:)`). SwiftUI counts a value it
  cannot compare as changed on every write and updates every reader: with each card reading one,
  iPad scrolling went from 28 s to 160 s+ and froze for 30 s in the UI tests (found in P3).
- No test ever calls the real on-device model or translator (unavailable/unreliable in the
  simulator); fakes are selected via `LaunchContract`.
- **The App Store build shows no publisher text** (`ReaderPolicy.liveValue = .excerpt`, Guideline
  5.2 — no licence for the publishers' full text): stories show the headline, the feed's description
  and "Read the full story at …". The reader (extraction, key points, offline text) stays in the
  code, tested with `.fullText`, for a licensed release.
- Commits, pushes and deploys only when the user asks.
- **Nothing may end the app** — a missing system feature switches that feature off, never the app:
  - stores come from the environment through `@EnvironmentStore` (DesignSystem), never
    `@Environment(Store.self)`: SwiftUI stops the app when an object is missing; the wrapper hands
    the view the store's `detached` instance (`DetachedFallback`, CoreModels) and logs a fault;
  - Apple's in-process frameworks (FoundationModels, Translation) run under `FeatureGuard`
    (Intelligence): a feature still marked as running at the next launch — the app ended inside it —
    stays off for 3 days or until an app / OS update, and the ladders fall through to the server and
    local rungs; availability is checked before every use;
  - floating → `Int` through `.clampedInt` (NaN / infinity trap in `Int(_:)`); no
    `Dictionary(uniqueKeysWithValues:)` over data (`uniquingKeysWith:`); no `try!`, no force unwraps,
    indices only after a bounds check; sizes from layout are checked `isFinite` before use;
  - system notifications (GameController) reach view state through `.receive(on: DispatchQueue.main)`;
    UIKit's column API only on column-style split views, only on an iPad (not an iPad app on a Mac).

## iPhone Duo

- Closed (466 × 678 pt) it is a compact phone; open (951 × 669 pt) both size classes are regular. In both
  the system stacks the bars in a column on the trailing edge: `\.hasVerticalBars` (DesignSystem). Then
  the category tabs stay out of the tab bar (they pushed Search into "More"; Today keeps its chips).
- `GeometryProxy.verticalFold` is the strip around the hinge (40 pt, centred, also reported while flat).
  `FeedColumns` puts the gap between two columns there and keeps posters in one of them; the story pane's
  edge sits on the hinge (`StoryStack`); Your Feed's deck has the card on one side and the buttons on the
  other. New screens: nothing to tap on the fold.
- Held tall (669 pt wide), like an iPad window under 700 pt, a pane does not fit beside the feed: stories
  are pushed. Ask `\.opensStoriesInPane`, not the size class, whether stories open beside the feed.
- Folding is a size-class change. The story moves between pane and stack 0.7 s after it
  (`AppRouter.windowChanged`): during the display switch iOS hides a new pane for good and lays a pushed
  story out for the display that is going away. `AppRouter.paged` makes it the story the reader paged to;
  `paneChanged` ignores a pane hidden only for a moment.
- The story pager is an exact `HStack` that builds only the pages near the current one: a `LazyHStack` kept
  the old widths of off-screen pages after a rotation, and stories rested half beside their place.
- Side bars are safe-area insets on ONE side: pages that ignore the safe area pad their text by
  `insets.leading` / `insets.trailing` separately.
- Tools (27.2): Apple has no command for the fold (Device Hub's buttons only; `XCUIHinge` is reported for
  Xcode 27.3). `duoctl` (github.com/skarol/duoctl, third party, private APIs) folds, rotates and taps the
  open display: `duoctl open|half|close`, `rotate portrait|landscape`, `tap x y`, `screenshot f.png`. The
  Xcode MCP's touches reach only the closed one. `simctl io screenshot` needs `--display=1` (closed) or `3`
  (open). Never `simctl io … screenConfig --display=3 power off|on`: SpringBoard then crashes on unfolding.
- Check a change with a story open through open → close → open → half, twice: the bugs were in the second
  unfold, and `devicectl device appResize` (size only, no hinge) did not show them.

## Crash and performance reports (MetricKit)

`MetricKitReporter` (AppFeature, started in `MeridianApp.init` — not in `-UITestMode`) subscribes to
Apple's MetricKit: at the next launch iOS hands the app the crash, hang, CPU / disk-write and slow-launch
diagnostics of earlier runs, only on devices whose owner shares analytics with app developers. Each goes
through `DiagnosticReport.envelope` into `DiagnosticsOutbox` (Networking: files under Application
Support, oldest first, 30 at most; kept on offline / 5xx / 404 / 429, dropped on other 4xx) and on to
`POST /api/diagnostics` (lib/diagnostics.js; no identifier; 90 days). Read them with
`node scripts/diagnostics.mjs list [kind]` and `show <id>` (repo root; ADMIN_TOKEN from the env or the
login keychain): frames of the app and its frameworks are symbolicated by `atos` with the build's dSYM,
found by UUID through Spotlight — `scripts/archive.sh` keeps every archive in
`~/Library/Developer/Xcode/Archives` (build 115's is there too). Apple's own channel still works on top:
Xcode › Organizer › Crashes for TestFlight / App Store users who share (symbols go up with each upload).
On a device, Xcode › Debug › Simulate MetricKit Payloads exercises the path end to end.

## UI tests (XCUITest) and the launch contract

`Tests/Shared/LaunchContract.swift` is compiled into TestSupport and the UI-test bundles. The app
builds the faked graph (`TestSupport.UITestConfiguration`) only in DEBUG with `-UITestMode`, and
**crashes** if the fixtures cannot load (a silent fallback once ran a "passing" test on live data).
Env keys: `FIXTURES_DIR` (use `LaunchContract.fixturesDirectory()`), `POLL_SECONDS`, `NEW_STORIES=1`
(polls find the three "Breaking:" stories), `OFFLINE=1`, `KEEP_STATE=1` (prefs survive a relaunch;
otherwise every launch starts clean), `SEED_PREFS` (JSON `Preferences`), `APPEARANCE`, `FIXED_NOW`,
`INITIAL_ROUTE` (`today` | `saved` | `search` | `story/<articleID>` — a Today story, opened once it loads),
`FAKE_TRANSLATION` (`installed`: the fake device translates every pair as "[on-device de] …";
`downloadable`: installed once the reader asks — the system sheet is simulated; unset: no on-device
translator, the fixture server answers "[de] …"), `FAKE_MODEL` (the fake Apple Intelligence: `points`
answers summaries with "On-device: …" lines, `slow` the same after 1.5 s, `refusal` refuses in prose,
`error` throws; its forecast shows the web's mock drafts, badge MOCK; unset: no model — no ✦, the
brief is the local digest, the fixture server's summarize answers 501; `showcase` answers from the
newsroom's `ai.json` as "on-device"), `FORCE_NO_AI=1` (no model even with `FAKE_MODEL`). With
`FIXTURES_DIR` at `Tests/Newsroom` (`LaunchContract.newsroomDirectory()`) photos load from its
`images/`; the fixtures have none (letter tiles). `FULL_TEXT=0` is the App Store build's excerpt
reader (`ReaderPolicy.excerpt`: headline, the feed's description, "Read the full story at …", no
extraction, no key points of a story, nothing kept for offline); otherwise UI tests run the full-text
reader the fixtures were captured for — unit/integration tests too (`ReaderPolicy.testValue`). `INITIAL_ROUTE=ahead` opens Today's forecast once the feed is in; `yourFeed` opens Your
Feed (the onboarding deck on a fresh profile; seed `{"taste":{"count":5,…}}` for the ranked feed — the
taste maps encode as `[key, value, …]` arrays); `battle` opens Bubble Battle (the arena on iPad, lanes on
iPhone; fixture cluster `36fe6a64a99a` "Supreme Court": left The Guardian `b52427f78777` …).
Fixture stories: the hero `825452304de0` is story-a (rich blocks), `b52427f78777` story-b (paragraphs),
`15eeca76f28c` story-c (paywall stub); every other extraction fails with 422 (the note). Story-a carries
the three captured comments (`cc…01` is the reader's own — the reader is the fixtures' "amber" author,
persona Solar Jetty; `cc…02` Lunar Tundra, liked; `cc…03` Mellow Kestrel). The fake server refuses a body
containing "kys" with 422 `objectionable`, only the author may delete, one report hides nothing.
Stable selectors: `card-<articleID>` (the headline block, a button), `card-<id>-{up,down,save,
translate,open}`, `chip-<category>`, `new-stories-pill`, `offline-banner`, `time-chip-label`,
`time-rail`, `brief`, `empty-{feed,search,saved}`, `language-menu`; the story: `story`, `story-<id>`
(a page), `story-<id>-{title,text}`, `story-{save,share,summarize,translate,source,up,down}`,
`story-{prev,next,close}` (the iPad pane), `story-{chip,note,summary,skeleton,comments}`; comments:
`comments`, `comments-{compose,sort,total,empty,more,rules}`, `comment-<id>` (+ `-menu`, `-up`,
`-down`, `-body`), the composer sheet `comments-{input,post,cancel}`, the rules `rules`, `rules-agree`;
the brief `brief` (+ `brief-toggle`); Your Feed: `onboard`, `onboard-card`, `onboard-progress` ("n / 5"),
`onboard-{like,skip,empty}`, `tune-more`; Battle: `battle-legend`, `battle-brief`, `battle-<battleID>` (a lane
section), `battle-arena`, `battle-lanes`, `battle-empty`, tiles `bubble-<articleID>`; Ahead: `forecast-open` (✦), the sheet `forecast`,
`forecast-{close,regenerate,status,badge,note,retry}`, cards `fcard` (+ `fcard-title`, `fcard-why`,
`fcard-basis-<articleID>`); Settings (`INITIAL_ROUTE=settings`): `settings`, `settings-{open,close,theme,
card-size,language,auto-translate,forecast,sources,blocked,rules,reset-identity,privacy,support,comments-footer}`,
sources `source-<sourceID>` (a switch), `unblock-<authorKey>`, `blocked-none`; `world-clocks`;
toasts `toast` (match the text on the label — `toast(app, text)`). Pages of the pager coexist: scope
queries to `story-<id>`.
Suites derive from `AcceptanceTestCase` (`@MainActor`: XCUI APIs are main-actor isolated).
Gotchas: after scrolling the iPhone tab bar is minimised — swipe down before tapping a tab; chips
off-screen are not hittable; wait with `XCTWaiter` + `XCTNSPredicateExpectation` (Swift 6 rejects
`waitForExpectations` in a non-isolated test); `#filePath` as a default argument names the caller; on a
phone the hero's headline sits under the tab bar at launch (`isHittable` still says true) — tap its photo;
selectable story text is not always a `staticText` — query by label predicate; new test files need
`xcodegen generate` before `build-for-testing`; a toast lives 3.5 s — assert it before any slow
`eventually`; an element with an identifier is not found by its label through `query["text"]`; a failed
assertion (`continueAfterFailure = false`) unwinds past the test's `defer`, so device state a test changes
(the orientation) is reset in `AcceptanceTestCase.setUp`. A UI test failing with "main thread busy for 30 s" is a
real hang: profile the simulator app while the test runs — `sample <pid> 2` (the pid from `ps -axo
pid,command | grep <device UDID> | grep Meridian.app/Meridian`) — and compare with the previous commit
built in a `git worktree` under the same two-simulator load. A forever-repeating animation that stays
on after nobody can see it (the brief's `ThinkingBars` under a pushed story) keeps XCUITest from ever
seeing the app idle: every query waits it out and a phone-only test fails at ~45 s (found in P7) —
end thinking states that wait off screen. UIKit keeps the split view's column state with the
scene session: a launch after an iPad story pane was left open could keep the pane's width (280 pt)
as a trailing safe-area inset of the feed — an empty strip on the right, the toolbar short of the edge
(a race, seen in App Store captures and in about one launch in three to ten).
`OrphanedInspector.repair` looks 0.25, 0.75 and 1.75 s after launch (built with the iOS 27 SDK the restore
landed after the first look in one launch of twelve); a new launch in a UI test is
exactly such a relaunch, so iPad captures that follow a story can show it without the repair.
`simctl status_bar … override --time` takes only UTC with milliseconds (`2026-09-27T06:41:00.000Z`)
and changes the time, not the iPad's date — scripts/appstore-screenshots.sh therefore generates the
newsroom as of today's 9:41 (`newsroom.mjs --captured-at … --out build/newsroom`). The world clocks
read the `date` dependency, so they stand still at FIXED_NOW in UI tests.

## Accessibility

`AccessibilityAuditTests` runs Xcode's audit on Today, the story, Settings, Your Feed and Battle on both
devices for hit regions, element descriptions and traits (the 26.2 SDK has no `.action` /
`.parentChild`). Contrast, Dynamic Type, clipped text and text detection are not run: the sampler reads
Liquid Glass and photographs as the colour behind the text (it flags black text on white glass),
measures tracked small caps as clipped, reads decorative tile initials and the feed dimmed behind an
iPad form sheet as unreachable text — and those screenshot checks time out with two simulators busy.
An audit that times out is retried once (a loaded machine, not a finding). Check
large text by eye: `xcrun simctl ui <udid> content_size accessibility-extra-extra-large`, then
`scripts/shot.sh`. Rules learned: a static element inside a tappable card needs a 30 pt footprint
*and* `contentShape` (the frame alone does not grow its accessibility frame); a lone bullet glyph is
`accessibilityHidden`; rows of small labels wrap (`FlowLayout`) or stack (`ViewThatFits`) instead of
truncating; XCUITest still lists SwiftUI views marked `accessibilityHidden(true)` — do not use the
tree to judge VoiceOver.

## Performance

`PerformanceTests` (UI tests, skipped unless `TEST_RUNNER_PERF=1`) measure launch-to-responsive and the
feed / Battle scrolling. Baseline (2026-09-27, Debug build, UI-test mode, iPhone 17 + iPad Pro 13"
simulators side by side): launch 7.4 s / 9.4 s — dominated by dyld and debug overhead; `sample` on
the launch shows the app's own main-thread work at ~0.2 s (fixture decoding 120 ms, test mode
only; the SwiftData container 40 ms). The simulator reports scroll duration but no hitch ratio:
hitches and Release launch are measured on a device (P11 checklist, Instruments).

## Verified API notes (iOS 26.4 and 27 SDKs)

- `Guardrails.permissiveContentTransformations` suppresses `guardrailViolation` **only for String
  generation**; `@Generable` output behaves like `.default`. Brief/summary/battle brief → String +
  `toBullets` (+ `Refusal.isRefusal` for prose refusals); only the forecast is `@Generable`
  (`@Guide(.count(6))` candidates, `.anyOf` timeframe / confidence), sanitized like the web's.
- The model's context is 4096 tokens for instructions + worked example + stories + schema + answer:
  the forecast trims its pool to `Forecaster.promptCharacterBudget` (8000 characters) and the
  summaries cut their input at 6000 UTF-16 units (the web's cut). The worked example rides in the
  instructions (a small model copies the shape it is shown).
- `SystemLanguageModel.default.availability` is `.unavailable(.modelNotReady)` while Apple
  Intelligence downloads: ✦ stays, the sheet says so (`ios.ahead.notReady`); any other
  unavailability hides ✦. `ModelGate` serialises generations and refuses in the background.
- The brief runs itself like the web's (300 ms after a load, 800 ms after new stories, 400 ms after
  a language change, 0 for ↻, 2 s after coming back to a screen it skipped while away).
- iOS 27 moves bottom-bar items that do not fit into a system "More" menu
  (`ToolbarOverflowBarButtonItem`): an iPhone 17 bar holds about four besides ✦. `.visibilityPriority`
  (iOS 27) picks what stays; `ToolbarContentBuilder` takes `if #available` (buildLimitedAvailability).
  The phone's story dock is ✦ · 🌐 · ▲ ▼ 💬 (high priority); "open the original" sits in the top bar.
- iPadOS 27: the split view behind a tab's `.inspector` never tells its content column that it appeared
  (`_appearState` 0 under an appeared split; iPadOS 26 tells it late after a tab switch). UISearchController
  then refuses every tap into a search field (`_searchBarShouldFinalizeBecomingFirstResponder`) — Saved's
  search never opened, the search tab only by its own activation. `InspectorAppearanceProbe` (AppFeature,
  in each tab's stack on iOS 27 wide windows) forwards the missing appearance with
  `beginAppearanceTransition`/`endAppearanceTransition` when it was not told 1.5 s after entering a window.
- iOS 27 opens the edit menu ("AutoFill") on a tap into a field that already has the focus, and the
  menu then takes the typing: UI tests tap a field only when it has no focus (`focus(_:)`).
- `onScrollGeometryChange` need not call its action before the first scroll, and `onAppear` can come
  after the first layout (built with the iOS 27 SDK — on iOS 26.4 too): the arena seeds its viewport
  from the `GeometryReader` and replays the clusters already in view when `onVisibility` is set —
  without both, an iPad's Battle brief sat at "Summarizing…" until the first scroll.
- Bubble Battle's arena (regular width, motion allowed) is a small position-based Verlet solver
  (`BattlePhysics`, unit-tested: no overlaps, sleeps, drag, fights) instead of the web's Matter.js;
  tiles are axis-aligned rounded squares. Rest is judged over a 30-step window (contacts and springs
  trade a tenth of a point forever); a resting contact must not bounce (restitution only above
  1 pt/step) or the cluster never settles. The display link runs only while a mounted cluster is
  awake. Phones and Reduce Motion get the lanes instead of the arena.
- `tabViewBottomAccessory(isEnabled:content:)` is iOS 26.1 (plain variant 26.0 shows on every tab).
- SwiftUI cancels a `.refreshable` action now and then; URLSession then fails with `cancelled`
  (the client maps it to `CancellationError`). Run the refresh in a task of its own
  (`FeedStore.refresh()`, `Task { … }.value`) and never leave a thinking state behind on
  cancellation — the brief sat as a skeleton for good in TestFlight.
- `/api/news` pages are offsets into a feed that grows at the top: after ~15 min a page can hold only
  stories already shown. `loadMore` keeps stories older than the last one shown and walks past
  empty pages at once (the end of the feed never asks twice by itself).
- A language download (`prepareTranslation`: the system sheet, then the download) can take minutes:
  never wait for it — `Translator` starts it and lets the server translate meanwhile; a cancelled
  translation (the story closed) shows no error.
- `OpenURLAction.Result.systemAction(_:prefersInApp:)` (26.0) opens links in the in-app browser.
- `TranslationSession(installedSource:target:)` (26.0) works outside SwiftUI for installed pairs only;
  downloads need `.translationTask` + `prepareTranslation()`. `TranslationSession` and
  `LanguageAvailability` are non-Sendable: create and use them inside one nonisolated async function.
  The `.translationTask` action formed in a view body is main-actor isolated and may not send the
  session anywhere: pass a nonisolated method of a Sendable struct instead (`TranslationHost`).
  Downloads only for what the reader asked (`Translator.translate(…, interactive: true)`, picking a
  language); auto-translation uses installed pairs or the server.
- Foundation region names differ from the web's ICU: CN "China mainland" (overridden to "China"),
  HK "Hong Kong" (kept). Pinned in `GoldenParityTests.country`.
- `.tabViewBottomAccessory` stays on screen over a pushed view even with `.toolbar(.hidden, for: .tabBar)`
  — switch it off while a story is pushed.
- An `.inspector` column draws `.bottomBar` toolbar items flat (no glass) and clips them; the story pane
  uses its own `safeAreaBar(edge: .bottom)` dock instead. Its top bar items render without glass too.
- A focused `.focusable()` view (the pager, for ←/→) makes iOS raise the **software keyboard whenever a
  menu opens** when no hardware keyboard is attached. The pager is focusable only in the iPad pane and
  only while `GCKeyboard.coalesced` reports a keyboard. In the simulator GameController sees the Mac's
  keyboard even when the device is in software-keyboard mode, so the phone path must not rely on it.
- A `@DependencyClient`'s memberwise init is not public: stub a client with `var c = MeridianAPIClient()`
  and assign endpoints (unset ones report an unimplemented call).
- A dependency whose live value uses another one (the ladders read `meridianAPI`) resolves it inside the
  endpoint closure, at call time — `withDependencies` then reaches it.
