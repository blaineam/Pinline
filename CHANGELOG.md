# Changelog

All notable changes to Pinline will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Security
- The app ships Apple's privacy manifest.
- Refunded plans and packs are recognised, and purchases are checked more strictly.
- Purchases count only from the App Store this copy came from.

### Changed
- Cleaner pictures on the plans screen.
- The gem that opens plans and packs now shows on every screen, and the note about optional paid features is translated again.
- **Packs and plans is one tap from the main screen.** Once you own something it becomes a small quiet icon in the same place.
- **The plans screen no longer waits forever** when the App Store does not answer: after a moment it says so and offers **Try again**, Restore stays usable, and prices are asked for before anything else.
- **A new screen for packs and plans**, drawn with the game's own pictures: the packs, the free pick, and Player Won or Ultimate with the price, terms, Restore and legal links always in view. The plans are offered by themselves after the first finished game, never over a result.
- **A Player Won or Ultimate plan bought in another of the apps now follows you** to your other devices through your own iCloud.

### Fixed
- Paywall support note no longer says "in his spare time" (matches the shared wording); the sellable-product tests count the Ultimate Lifetime id.

Ultimate Lifetime now has its own card in the pack sheet: one payment, no subscription, every app and game, with the price straight from the store. The card stays hidden until the store returns the product, and a Redeem offer code button opens Apple's own sheet for gifted codes. It no longer sits as a plain button above the subscription note.

## [1.4.0] - 2026-12-11

Pinline is now free to download. Optional one-time packs and the optional Player Won subscription are new; everything that existed before stays free.

### Added

- **Optional packs (one-time, $1.99 each).** Pinline stays fully playable for
  free: every mode, scene, target, vane colour and leaderboard it has today is
  still free. Six optional, non-consumable packs add looks and curated ranges:
  **Bow Finishes** (five riser finishes) and **Vanes** (five more vane
  colours), plus the ranges **Distance Ladder**, **Crosswind Course**,
  **Nightfall** and **3D Trail** (3D animal targets, adult-verified players
  only, like the 3D Animals mode). More packs can be added over time without
  an engine change. Nothing is consumable; no timers, ads or pay-to-win.
- **One free pick.** Every player may keep any one pack for free. The choice is
  made once, stored in the keychain and iCloud, and never changed.
- **Player Won.** A Player Won subscription (from the shared `MillerSuite`
  package) unlocks every pack while it lasts, including packs added later; packs
  bought outright stay. Re-verified from Apple's own signed transactions.
- **Paywall copy.** The pack sheet says plainly that everything paid is
  optional and what it funds (nine languages).
- **Range pick on the menu.** Solo round, Pass-and-play and Play with friends
  can use a curated range. A locked range opens the pack sheet and never blocks
  a round.

### Rules worth knowing

- Only the player who **starts** a game needs a pack. Anyone invited (iMessage,
  Game Center, a friend link) joins and plays it free; a rematch needs the pack
  only for the host.
- Pack ranges change distance and wind, so their scores are **never** sent to
  Game Center and never feed the cumulative stats; each range keeps its own
  personal best on the device. Gear is cosmetic: no effect on the arrow, the
  sight or the score. A random pass-and-play opponent never receives paid vanes.
- Pinline was a paid app; people who bought it keep everything that was in it
  (all of it is free for everyone now). Every new pack costs money for everyone.
  `PackAccess.firstPaidBuild` is set to build 27, the first freemium build.

## [1.3.7] - 2026-12-09

### Security

- **Untrusted match data is validated at decode time.** Matches from iMessage
  bubbles, `pinline://match` links, Game Center and cross-play are now rejected
  when `endIndex` / `arrowIndex` / shot count / shot `score` are out of range
  (a crafted payload could crash the app through integer overflow or negative
  indexing, or forge a score), and player names/ids are length-capped.
- **Cross-play shot scripts are bounded.** `ShotSegment(wire:)` range-checks
  every field (`Int(Double)` trapped on huge values), and replay caps segment
  count and total simulated steps so a peer cannot hang or crash the receiver.
- **Deep-link / bubble payload size cap** (128 KB) before base64/LZFSE decode.
- `.gitignore` now excludes `.env`, `*.p8`, `*.p12`, `*.mobileprovision`, keys.
- Added `SECURITY.md` and `SECURITY-AUDIT.md`.
- **Per-shot validation and animal-content gate (rescan).** A decoded match's
  shots are now range-checked (distance, wind, aim/hit, hold, pin, score <= 11)
  because the opponent-shot replay feeds them straight into trajectory, flight
  duration and scene placement. `Match.containsAnimalTargets` now also inspects
  each shot's station, so an Olympic-mode match carrying animal-target shots can
  no longer show animal content to a user who is not adult-verified.

## [1.3.5] - 2026-11-06

No more crash when the audio output changes while Pinline is in the background.

### Fixed

- **Crash on an audio configuration change with no output hardware.**
  Found through Ridgeshot's 1.3.6 crash report; Pinline carries the same audio code. When the audio engine's
  configuration changed while the app was backgrounded or mid route change
  (headphones, AirPlay, a display with audio), the output node reported a
  0 Hz / 0-channel format and the SFX player pool was reconnected with it —
  `AVAudioEngine.connect` raises an uncatchable
  `IsFormatSampleRateAndChannelCountValid` exception on such a format, so the
  app aborted. The SFX pool, the procedural music player and the iMessage SFX
  pool now check the format first (`AVAudioFormat.isUsableForConnection`),
  leave the audio graph alone while it is unusable, and rebuild on the next
  sound or the next foreground. Covered by `AudioManagerTests`.

- **iMessage sound effects going silent when the SFX pool connected at a
  different sample rate than the pre-synthesised buffers.** The cache is now
  re-synthesised whenever the pool connects at a new rate.

## [1.3.4] - 2026-10-23

Faster loading and no more freeze when a round ends.

### Fixed

- **Round-end freeze (5–15 s) when the 3D range is torn down.** The scene was
  handed to a background queue to free, but `uiView.scene = nil` and the
  SCNView's own dealloc still released the renderer's per-node resources
  synchronously on the main thread. The finished view and scene are now parked,
  rendering is paused, and the node tree is removed leaf-first in ~3 ms
  slices per frame (`SceneGraveyard`), so the results screen stays responsive.
  Teardown time and worst slice are logged under the `SceneGraveyard` category.

- **Slow scope-in and slow "shoot again" load.** Every tree was built from
  hundreds of individual leaf-card nodes, each with its own geometry and
  material — tens of thousands of nodes per scene. That made the scenery build
  hog the main thread (taps on the sight "jumped" seconds later), the rematch
  load slow, and the round-end teardown expensive. Trees, bushes and desert
  plants are now built as a few pooled variants, each merged into a single
  mesh, and placed as clones that share that geometry. Covered by
  `TreeMakerTests`.

## [1.3.3] - 2026-10-14

Optimized for iPhone Duo.

### Added

- **Optimized for iPhone Duo.** Wide-canvas layouts for the opened Duo and
  iPad landscape, plus iPhone Duo App Store screenshots in all nine listing
  languages.

### Fixed

- **Close button crowding the score card in-game.** The X in the top-left
  overlapped the "You" score chip on the gameplay HUD (most visible on the
  iPhone Duo opened panel). The HUD top row now leaves room for the button
  plus a 12pt gap on every layout; the trailing inset is unchanged so controls
  stay clear of the Duo status column.
- **Close button clipped by the rounded screen corner.** On wide canvases
  (iPhone Duo panels, iPad) the X now sits 28pt in / 24pt down instead of
  12 / 4, so it is fully inside the visible screen.
- **Main menu is no longer a scrolling single column on wide canvases.** When
  the view is at least 1.25x wider than tall, 600pt+ wide and 400pt+ tall
  (iPhone Duo opened, iPad landscape) the title, tagline and target/format
  pickers sit on the left and the play buttons on the right. Phones, portrait
  and the folded Duo cover keep the stacked layout.

## [1.3.2] — 2026-09-24

Pinline now plays fully in your language.

### Fixed

- **English leaking into every translated UI.** Many labels were plain
  `String` values, which never reach a String Catalog: the main-menu
  buttons (Solo round, Pass-and-play, Online match, Leaderboard), the
  format blurbs, the wind readout (CALM / HEAD / TAIL / LEFT / RIGHT), the
  draw prompt, MISS, the whole tutorial, fletching colours, units, the
  results headline ("You won!") and the iMessage buttons and banners. All
  now resolve through the catalogs, translated into the eight other
  listing languages (77 new entries across the app, extension and
  PinlineCore catalogs).
- **Player names stayed English.** "You" / "Challenger" / "Opponent" /
  "Solo" are stored sentinels (they travel in match payloads), so views now
  show `Player.localizedDisplayName`; "You won!" is its own sentence rather
  than "<name> won!" (`Player.winHeadline`). Covered by
  `PlayerNameLocalizationTests`, which also checks every shipped `.lproj`.
- **Catalog errors:** the Japanese "CHOOSE A FORMAT" heading was Cyrillic
  text; the weather "Clear" read as "erase" in French, Italian,
  Portuguese, Japanese and Chinese.
- **Japanese results table:** the end labels ("第1エンド") wrapped onto two
  lines in the fixed 54 pt column; the column now sizes to its label.
- **iOS 27 age check:** `AgeRangeService.Error` gained `.invalidAccount`,
  `.declinedOnboarding` and `.network`; each now maps to the matching
  outcome instead of the generic fallback (and the build is warning-free
  on the iOS 27 SDK again).

### Store

- New localized screenshots for all nine locales, iPhone and iPad, main
  app AND iMessage app — the iMessage sets were English everywhere, with
  blank frames. Captured by the new `Tools/capture_store_screenshots.sh`
  on dedicated, freshly erased simulators with the system language set
  per locale (the old menu shot carried another app's "◀" back link).
- The 3D Animals store scene now lands on a daytime range (screenshot
  seed only; the old seed rolled night and the target was barely visible).

## [1.3.1] — 2026-09-01

Maintenance release: refreshed, fully localized App Store screenshots across all eight additional languages, and small under-the-hood refinements.

## [1.2.0] — Unreleased

### Added (build 19)

- **Solo Game Center leaderboard.** One universal public board,
  `pinline.solo.bestRound` ("Solo Best Round", best full-round total,
  INTEGER/DESC) — created in App Store Connect via `rocket gc` from the
  new `AppStore/gamecenter.json` (which now mirrors all five live
  cumulative boards too). On finishing a solo round signed into Game
  Center, the round total submits automatically; the solo results screen
  gains a "View Leaderboard" button (`GKAccessPoint.trigger(leaderboardID:)`
  on iOS 18+, classic GC view controller fallback on iOS 17). Deliberately
  ONE board, not per-target-mode: a mode-specific public board would
  advertise the age-gated 3D-Animals content. And because animal arrows
  score on the IBO 11-point scale (Olympic is 0–10), animal rounds don't
  post at all — they'd outscale Olympic rounds *and* leak mode by score
  shape; they keep their local personal bests. Gating + score mapping
  live in `PinlineCore.SoloLeaderboard` with hermetic tests (auth gating
  via mock submitter, board-id constant, full-round score mapping); local
  `SoloPersonalBests` and the cumulative `pinline.global.*` boards are
  unchanged.

### Fixed (build 18)

- **Age verification failed on device — missing Declared Age Range
  entitlement.** Build 17's Settings → "Age Verification" row (and the
  blocked-incoming-match "Verify Age" flow) failed on real iPhones: the
  app never declared `com.apple.developer.declared-age-range`, so
  `AgeRangeService.requestAgeRange` threw at runtime and the failure was
  silently swallowed as "not adult" — no sheet, no error, nothing
  unlocked. The entitlement is now declared (and the matching capability
  enabled on the App ID so signing embeds it). The iMessage extension
  intentionally does NOT carry it: it never calls the API, it only reads
  the cached verdict via the App Group store.
- **Verification failures are no longer silent or cached.** A failed
  request previously persisted `notAdult` — indistinguishable from a
  real under-18 determination. Failures now (a) persist nothing, so a
  transient/config error can't wedge the gate, and (b) surface an
  actionable alert that distinguishes: app-config error (missing
  entitlement → "update the app / contact support"), "your Apple
  Account has no age range to share yet" (with the Settings ›
  Personal Information › Age Range for Apps path), user declined,
  sub-18 bracket, and OS-too-old. The raw `AgeRangeService.Error` is
  logged via os.Logger (subsystem = bundle id, category `AgeGate`) for
  diagnostics. New outcome→status and feedback-copy policy mappings live
  in PinlineCore with unit tests.

### Added (build 17)

- **Solo round.** New main-menu mode: a single-player round with the same
  three formats and deterministic station rotation as a match — no opponent,
  no networking. Single-chip HUD, solo end summaries, and a results screen
  with a local personal best per format + target mode ("NEW PERSONAL BEST"
  badge / "Personal best: N" line) and a "Shoot again" loop. Cumulative
  Game Center stats (bullseyes, average score per arrow) still accrue;
  solo totals are deliberately NOT submitted to the single-match-score
  board (a full solo round isn't comparable to threshold-capped 1v1
  totals) nor to the online-only wins/streak boards.

### Changed (build 17)

- **Age-gated content is now hidden entirely — no locked menu items.**
  The locked "3D Animals" chip is gone from the target picker: non-verified
  users see no trace of animal modes on any surface. The one-time Declared
  Age Range check moved to a Settings → "Age Verification" row (visible
  only while verification is possible on iOS 26.2+; it disappears once
  verified, and 3D Animals then simply appears in the pickers). All
  enforcement is unchanged: decode-time gating, rematch sanitising,
  per-mode Game Center auto-match pools, and the iMessage decline flow.

### Fixed (build 17)

- **Background crash during the opponent-turn replay.** A Game Center turn
  event arriving while the app was backgrounded started the opponent's
  replay immediately — SceneKit transactions and SFX from a non-active app,
  which iOS terminates for background GPU access (the reported "a game
  sound played from the background, then it crashed"). Turn events now
  funnel through a scene-phase gate (`ScenePhaseGate` in PinlineCore,
  unit-tested): queued while inactive, replayed in arrival order on the
  next activation. Belt-and-braces: the SCNView render loop + scene pause
  on didEnterBackground and resume on foreground, and the audio engine
  suppresses SFX / defers ambient-music starts while the app isn't active.

### Internal

- **Coverage ratchet**: `scripts/coverage-check.sh` runs the hermetic
  PinlineCore suite with code coverage and fails below `MIN_COVERAGE`
  (77% of package Sources lines; the SwiftUI/SceneKit app shell is
  explicitly out of scope — see the script header). Wired into the local
  archive pipeline via `PREBUILD_CMD` in `.local-ci.conf`. Raise the
  ratchet as coverage grows; never lower it.
- **ShotEngine/SwayCalculator tests**: 5 hermetic tests for the live shot
  loop (sway anchor band, clamp/finiteness through overdraw, draw-state
  machine, full draw→release cycle) — PinlineCore Sources coverage rose
  from 52% to 78%.

### Added

- **Age-gated 3D animal targets (Declared Age Range).** The hunting-style
  3D targets (Whitetail Deer, Bull Elk, Wild Turkey, Wild Boar) now require
  a one-time verified 18+ age bracket via Apple's Declared Age Range API
  (iOS 26.2+). Without verification — any under-18 bracket, declined
  sharing, or an OS older than 26.2 — animal content is removed everywhere:
  the main-menu target picker, the iMessage composer, new-match seeding
  (pass-and-play / Game Center / iMessage), Game Center auto-match (now
  split into per-mode `playerGroup` pools), and incoming matches. An
  incoming animal-targets challenge that can't be played is declined with a
  clear message (with an inline verify option on iOS 26.2+) — targets can't
  be silently substituted because both clients derive identical stations
  from the shared seed + mode. The system age sheet runs from the Settings
  "Age Verification" row (see build 17 above); the verdict is cached per
  Apple's guidance in the App Group so the iMessage extension follows the
  same gate. Screenshot/demo runs pin the gate via
  `-pinlineAgeGateOverride adult|minor`.

### Notes

- **PermissionKit:** not adopted. Pinline has no custom communication
  surface — online matchmaking uses Apple's `GKTurnBasedMatchmakerViewController`
  / turn-based auto-match (system UI that already honours Screen Time
  communication limits for child accounts), and iMessage matches ride the
  user's existing Messages conversations. There is no in-app chat, custom
  invite, or contact-discovery flow to route through PermissionKit.
- **Liquid Glass:** no `UIDesignRequiresCompatibility` opt-out present;
  the app already builds against the 26 SDK without compatibility flags.

### Fixed

- **PinlineCore test suite repaired.** Two physics tests still encoded the
  pre-1.0 pin-snapping trajectory model and failed against the shipped
  continuous bow-angle model; they now assert the documented
  `(g/2v²)·d·(40yd_m − d)` compensation behaviour. Suite is green again
  (24 tests, <1 s, fully hermetic — age gate covered via a mocked provider).

## [1.1.0] — 2026-06-10

### Added

- **iPad landscape support.** The iPad build now supports all four
  orientations (`UISupportedInterfaceOrientations~ipad`); previously iPad was
  locked to portrait like iPhone. The SceneKit camera's vertical FOV keeps the
  peep-sight aperture and follow-cam tuning valid in landscape — verified
  in-game on the iPad Pro 13" simulator (menu, range, full-draw sight view).
  iPhone remains portrait-only.

- **iPad free resizing.** Dropped `UIRequiresFullScreen` so the window
  resizes freely in Split View / Stage Manager / iPadOS 26 windowing.
- **Main menu scrolls in short windows.** Small resizable windows can be
  shorter than the menu's fixed content — it now falls back to scrolling
  (`ViewThatFits`) instead of clipping.

### Infrastructure

- **Strip-xattrs build phase now runs on every build**
  (`basedOnDependencyAnalysis: false`). The previous stamp-file output let
  Xcode skip the phase on incremental builds while iCloud re-tagged files
  with `com.apple.provenance`, failing codesign with "resource fork, Finder
  information, or similar detritus not allowed".

## [1.0.0] — 2026-05-30

Initial App Store release. Build 14 supersedes the developer-rejected build 13.

### Fixed (build 14)

- **Crash on Rematch / Main menu after a finished match.** Tapping either
  button in `ResultsView` could raise an `NSException` out of
  `AVAudioPlayerNodeImpl::StartImpl` — `AVAudioPlayerNode.play()` was being
  called before any buffer had been scheduled, and the `.ambient`
  `AVAudioSession` could be quietly suspended between matches, leaving the
  audio unit unplayable. `ProceduralMusicPlayer.start()` now schedules its
  first buffer before calling `play()`, and `AudioManager.startAmbient()`
  re-activates the audio session before kicking the player back on.

### Added

- **First-person compound-bow archery.** Tap-and-hold to draw, drag to fine-tune
  aim, release to loose. Camera FOV crunches from 60° to 10° during the draw —
  matches the angular drop between yardage pins so the pin spacing reads
  correctly at scale.
- **Real five-pin compound sight.** Fluorescent peep ring with 20, 30, 40, 50,
  60 yard pins on horizontal arms extending from a vertical mount bar. Pin
  spacing is physically calibrated to the actual angular drop between yardages
  at the bow's 88 m/s (290 fps) launch speed.
- **Lateral wind compensation.** Wind direction restricted to ±90° (pure
  lateral) — head/tail winds don't contribute meaningfully on a competition
  lane. HUD shows a rotating arrow pointing in the wind's direction + total
  speed in mph or m/s (per imperial/metric setting). A lane flag confirms
  visually.
- **Sway under tension.** Each draw has a random anchor offset (0.04–0.08m
  Cartesian) plus Brownian motion + fatigue-scaled jerks during hold. Quick
  releases land near the anchor; held releases get progressively more chaotic.
- **Overdraw auto-release.** Hold past 6 seconds and the engine fires
  automatically. Sway is maxed at that point — typically a wild miss.
- **Olympic 10-ring target.** Classic paper boss with concentric scoring rings
  (X / 10 / 9 / 8 / 7 / 6 / 5 / 4 / 3 / 2 / 1). X (centre) scores 10 + counts
  as tiebreaker.
- **3D Animal targets.** Whitetail deer, turkey, and boar with painted kill
  zones on the body and proper heart/lung/gut scoring. 11/10 for heart shot,
  decreasing rings outward. Animals rotate two arrows each through the match.
- **Atmospheric range generator.** Four scene themes (forest, alpine,
  coastal bluff, desert canyon), four times of day (sunrise / noon / sunset /
  night), three weather conditions (clear / rain / snow). Theme + time + weather
  are locked per-match for visual continuity.
- **Procedural music + SFX.** AVAudioEngine ambient music (one track per scene
  theme) with a pre-attached SFX node pool. No graph mutations during play, so
  no audible crackle when shots fire.
- **Pass-and-play mode.** Two shooters on one device with a per-arrow handoff
  screen showing the next shooter's bow colour + display name. Per-player bow
  colour customization in Settings.
- **iMessage extension.** Send Pinline challenge bubbles with chosen format
  (Quickfire / Classic / Tournament) and target style (Olympic / 3D Animals).
  Tap to take a turn → opens main app via `pinline://match?payload=...` URL
  scheme → play one arrow → return to Messages → extension auto-detects the
  pending turn via App Group shared storage → tap to send the bubble back.
- **Game Center turn-based 1v1.** Quick-match or matchmaker lobby. After each
  arrow, `endTurn` hands off to the opponent. `GKLocalPlayerListener` receives
  opponent turn events and routes the game forward. "Waiting for opponent"
  overlay blocks the bow controls when it's not the local player's turn.
- **Global wins leaderboard** (`pinline.global.wins`) on Game Center.
- **First-launch tutorial** with coachmarks + practice shot.
- **Universal app.** iPhone + iPad (portrait only).
- **Imperial / metric units toggle** in Settings.
- **Privacy manifest** included. No tracking, no third-party SDKs, no analytics.

### Performance

- SCN render capped to 60 fps (was implicitly 120 Hz on ProMotion devices).
- MSAA dropped 4× → 2× for lower fragment cost on a fragment-heavy scene.
- Sun shadow casting disabled — saves the shadow pass + the shadow map
  allocation.
- SCN scene release moved to a background queue so the main thread isn't held
  during route transitions.
- All `.ultraThinMaterial` backgrounds replaced with opaque tinted fills —
  eliminates offscreen Gaussian blur passes during view teardown.
- Coordinator `update()` early-exits when SCN values haven't changed (no more
  per-tick `SCNTransaction.commit()` during full-draw hold).
- Scenery counts trimmed (trees, bushes, snow drifts) for better mid-range
  device performance.
- Per-shot diagnostic logging stripped from gameplay paths.
- Trajectory sample count cut 96 → 48 (visually identical at our launch
  speed, half the allocation per shot).

### Architecture

- `PinlineCore` Swift package isolates domain logic from the iOS shell.
- `IMessageMatchBridge` lives in `Shared/`, compiled into both targets.
- SwiftUI route-driven navigation via `GameSession.Route` enum.
- `XcodeGen` for regenerable project file.

[1.0.0]: https://github.com/blaineam/Pinline/releases/tag/v1.0.0
