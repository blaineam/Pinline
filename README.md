<div align="center">

<img src="scripts/icon/icon-1024.png" width="160" alt="Pinline" />

# Pinline

**1v1 compound-bow archery for iPhone and iPad.**
Real pin yardages, lateral wind, sway under tension — and three ways to compete.

[![iOS](https://img.shields.io/badge/iOS-17%2B-1A1A1A?style=for-the-badge&logo=apple&logoColor=white)](https://www.apple.com/ios)
[![iPadOS](https://img.shields.io/badge/iPadOS-17%2B-1A1A1A?style=for-the-badge&logo=apple&logoColor=white)](https://www.apple.com/ipados)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?style=for-the-badge&logo=swift&logoColor=white)](https://swift.org)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-26-0066CC?style=for-the-badge&logo=swift&logoColor=white)](https://developer.apple.com/swiftui/)
[![SceneKit](https://img.shields.io/badge/SceneKit-3D-7B68EE?style=for-the-badge&logo=apple&logoColor=white)](https://developer.apple.com/scenekit/)
[![App Store](https://img.shields.io/badge/App%20Store-Download-007AFF?style=for-the-badge&logo=appstore&logoColor=white)](https://apps.apple.com/us/app/pinline/id6772773442)

[**Download on the App Store**](https://apps.apple.com/us/app/pinline/id6772773442) · [**Product Page**](https://wemiller.com/apps/pinline/) · [**Other Apps**](https://wemiller.com/apps/)

</div>

---

## The Pitch

Most "archery games" on mobile are tap-to-fly platformers with a quiver prop,
or shovelware re-skins of a fishing app. Pinline is built around the things
that make compound-bow target archery actually fun:

- **Pins.** Not a crosshair — a real fluorescent five-pin compound sight at 20,
  30, 40, 50, 60 yards. You read the distance on the HUD, you pick the pin,
  you align it on the target. Wrong pin = wrong elevation.
- **Wind.** Lateral only — head/tail wind on a competition lane is mostly a
  vibe killer, not a scoring factor. A rotating arrow + a flag on the lane
  show you exactly where it's blowing. Aim into it; let the arrow drift back.
- **Sway.** Hold at full draw and your aim wanders — random anchor, brownian
  motion, fatigue jerks. The longer you hold, the harder the bow shakes.
  Quick releases are forgiving; held releases are precise but punish hesitation.
- **A real range.** A SceneKit lane with trees, mountains, grass that bends in
  the wind, time-of-day lighting, and four scene themes (forest / alpine /
  coastal bluff / desert canyon).

…and **four ways to play:**

1. **Solo round.** One shooter, full round, chasing a local personal best
   per format + target style.
2. **Pass-and-play.** Two shooters, one device. Per-arrow handoff in each
   player's bow colour.
3. **iMessage.** Send a Pinline bubble. They open it, take one arrow, send the
   bubble back. Each turn = one arrow.
4. **Game Center.** Asynchronous turn-based 1v1. Push notifications keep both
   sides in sync.

## Stack

| Layer | Tech |
|---|---|
| Engine | SwiftUI + SceneKit, MVVM-ish with `ObservableObject` + `CADisplayLink` |
| Domain logic | `PinlineCore` — pure-Swift package: `Match`, `Shot`, `ArrowPhysics`, `SwayCalculator`, `Scoring`, `DeterministicRange` |
| Audio | `AVAudioEngine` with a procedural music player + a pre-attached SFX node pool (no graph mutations during play → no crackle) |
| Online | GameKit (`GKTurnBasedMatch`, `GKLocalPlayerListener`) — one arrow per turn, full async loop |
| iMessage | Messages app extension with App Group shared storage for round-trip turn submission |
| Haptics | `UINotificationFeedbackGenerator` throughout the draw / release cycle |
| Project | XcodeGen (`project.yml`) — regenerable; entitlements + Info.plist tracked in-repo |
| Devices | Universal iPhone + iPad — iPhone portrait-only; iPad all four orientations, freely resizable (Split View / Stage Manager / windowing) |

## Project Layout

```
Pinline/
├── Pinline/                       # iOS app target
│   ├── PinlineApp.swift            # @main + URL-scheme handler
│   ├── ContentView.swift           # Route switch (menu / lobby / game / results)
│   ├── GameSession.swift           # Top-level state, route enum, match origin
│   ├── Audio/                      # AudioManager, ProceduralMusicPlayer, SFXGenerator
│   ├── Game/                       # SceneKit scene builders
│   │   ├── ArcheryScene.swift      # Range builder
│   │   ├── FirstPersonRig.swift    # Compound bow rig (hidden at idle)
│   │   ├── TargetGeometry.swift    # Olympic boss + 3D animals
│   │   ├── TreeMaker.swift         # Trees / vegetation
│   │   └── …                       # Mountains, grass, weather, etc.
│   ├── Multiplayer/
│   │   ├── GameCenterManager.swift # Auth + endTurn + turn listener
│   │   └── TurnBasedLobbyView.swift # GKTurnBasedMatchmakerViewController wrap
│   └── UI/                         # SwiftUI screens
│       ├── MainMenuView.swift
│       ├── LobbyView.swift
│       ├── GameView.swift           # Engine host + post-arrow flow
│       ├── ArcherySceneView.swift   # UIViewRepresentable for SCNView
│       ├── HUDView.swift            # Score / distance / wind chips
│       ├── SightView.swift          # Compound sight overlay
│       ├── BowControlOverlay.swift  # Touch handler
│       ├── ResultsView.swift
│       └── LeaderboardView.swift
├── PinlineCore/                    # Local Swift package (pure logic)
│   └── Sources/PinlineCore/
│       ├── Models/                  # Match, Shot, Wind, Target, Player
│       └── Game/                    # ArrowPhysics, SwayCalculator, Scoring
├── PinlineMessages/                # iMessage extension target
│   ├── MessagesViewController.swift
│   └── MessagesLandingViewController.swift
├── Shared/                         # Code compiled into BOTH targets
│   └── IMessageMatchBridge.swift   # App Group pending-turn storage
├── project.yml                     # XcodeGen config
├── Tools/
│   └── capture_store_screenshots.sh  # localized store captures (app + iMessage)
├── scripts/
│   └── capture-appstore-previews.sh  # older English-first screenshot grabber
└── docs/
    ├── marketing.md                 # App Store copy + keywords
    └── …
```

## Building

```bash
# Generate the .xcodeproj
brew install xcodegen
xcodegen generate

# Build for device
xcodebuild -project Pinline.xcodeproj \
           -scheme Pinline \
           -configuration Debug \
           -destination 'generic/platform=iOS' \
           build

# Install on a connected device
xcrun devicectl device install app --device <DEVICE-UUID> \
  "<derived-data>/Build/Products/Debug-iphoneos/Pinline.app"
```

Or just open `Pinline.xcodeproj` and hit ⌘R.

### App Store Connect upload

```bash
# Configure your ASC API key at ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
# then export:
export ASC_API_KEY_ID=YOUR_KEY_ID
export ASC_API_ISSUER_ID=YOUR_ISSUER_UUID

# Archive + export + upload (uses the shared local-ci pipeline):
~/Documents/mine/Personal/Apps/_shared/local-ci-archive.sh
```

Config overrides live in `.local-ci.conf` at the repo root.

### App Store screenshots

```bash
# Localized store captures: 4 main-app scenes + 4 iMessage drawer states,
# for all 9 listing locales, on DEDICATED simulators ("Pinline Shots …")
# that are erased first and hold only Pinline. Per locale the simulator's
# SYSTEM language is set and it reboots, so Messages and the status bar
# localize too. Raw sets land in screenshots/<key>/<locale>/.
./Tools/capture_store_screenshots.sh [iphone|ipad|all]
CAP_LOCALES="fr-FR ja" ./Tools/capture_store_screenshots.sh iphone   # subset

# Frame (Monkr) + upload per locale via the shared pipeline:
./scripts/update-screenshots.sh --skip-capture --no-upload   # review first
```

Never capture on a simulator another app uses: a shared simulator put a
"◀ Tri-Add" back link into the 1.3.1 menu screenshot.
`scripts/capture-appstore-previews.sh` is the older English-first rig.

### Localization

Every user-facing string goes through the String Catalogs
(`Pinline/Resources`, `PinlineMessages/Resources`,
`PinlineCore/Sources/PinlineCore/Resources`) in all nine languages.
Plain `String` values never reach a catalog, so return
`String(localized:)` from computed labels and take `LocalizedStringKey` in
custom views. Player names ("You", "Challenger", …) are stored English
sentinels — show `Player.localizedDisplayName`, never `displayName`.
Code in `Shared/` and the files the extension borrows from `Pinline/`
compile into BOTH targets, so their keys belong in both app catalogs.

## Optional Packs

The core game is free. Optional one-time packs (gear looks and curated ranges, $1.99 each, one free pick, unlocked by Player Won) are documented in [docs/PACKS.md](docs/PACKS.md).

## Capabilities Required

Both targets need these enabled in **Signing & Capabilities** (Xcode regenerates
the entitlements file from these — `xcodegen` alone won't suffice the first
time you wire a new capability):

| Target | Capability | Identifier |
|---|---|---|
| Pinline | Game Center | (no identifier) |
| Pinline | App Groups | `group.com.blainemiller.pinline` |
| PinlineMessages | App Groups | `group.com.blainemiller.pinline` |

The App Group is what carries the "pending outgoing turn" payload from the
main app back to the iMessage extension so the round-trip closes.

## Game Center Setup

Leaderboards are defined in `AppStore/gamecenter.json` and synced to App
Store Connect with `rocket gc Pinline` (idempotent — creates whatever's
missing). All boards are integer, descending, BEST_SCORE:

| Vendor ID | What it tracks |
|---|---|
| `pinline.global.wins` | Online wins (running counter) |
| `pinline.global.highScore` | Highest 1v1 match score |
| `pinline.global.bullseyes` | Cumulative bullseye count |
| `pinline.global.streak` | Best online win streak |
| `pinline.global.avgScore` | Average arrow score ×100 |
| `pinline.solo.bestRound` | Best full SOLO round total — Olympic mode only: animal rounds score on the IBO 11-point scale (≠ Olympic 0–10) and the mode is age-gated, so they keep local personal bests instead (`PinlineCore.SoloLeaderboard`) |

## Age Gate (3D Animal Targets)

The hunting-style 3D targets are age-gated behind Apple's **Declared Age
Range** API (iOS 26.2+):

- `PinlineCore/ContentGate` holds the policy: only a verified 18+ bracket
  unlocks animal content; any other bracket, declined sharing, or an OS
  without the API ⇒ animal targets don't exist (pickers, match seeding,
  auto-match pools, incoming bubbles — everything filters).
- **Hidden entirely, never locked.** Non-verified users see NO trace of
  animal modes — no locked/disabled picker entries. The single discovery
  path for adults is Settings → **Age Verification** (visible only while
  verification is possible; gone once verified), which runs the one-time
  system age sheet — on success the 3D Animals mode simply appears in the
  pickers.
- `Pinline/AgeGateService` wraps the system request behind the
  `AgeRangeRequesting` protocol (mock-injectable); the verdict is cached in
  the App Group per Apple's guidance, and the iMessage extension reads that
  cache (`Shared/AgeGateStore`) — it never runs the sheet itself.
- **Entitlement.** The main app declares
  `com.apple.developer.declared-age-range` (`Pinline.entitlements`) and the
  matching capability is enabled on the `com.blainemiller.pinline` App ID —
  without both, `requestAgeRange` throws at runtime on device (the build-17
  QA fail). The extension does NOT carry the entitlement: it only reads the
  cached verdict.
- **Failures are surfaced, never cached.** Only real determinations
  (verified / under-18 / declined) persist; a failed request keeps the prior
  state and raises an actionable alert that distinguishes app-config errors,
  "no age range on this Apple Account" (with the Settings path to add one),
  declines, and OS-too-old (`AgeVerificationOutcome` /
  `AgeGatePolicy.feedbackMessage` in PinlineCore; raw errors logged via
  os.Logger, category `AgeGate`).
- Incoming animal-target matches a non-verified user can't play are
  **declined with a message** (verify inline on iOS 26.2+); they're never
  silently re-targeted, because both clients derive identical stations from
  the shared `rangeSeed` + `targetMode`.
- Game Center auto-match uses per-mode `playerGroup` pools so a
  non-verified player can't be paired into an animals match.
- Screenshot/demo runs pin the gate with `-pinlineAgeGateOverride
  adult|minor` (screenshot routes default to adult so captures match the
  shipping adult experience).

PermissionKit is deliberately **not** integrated: Pinline has no custom
communication features — matchmaking is Apple's system GameKit UI (which
already honours Screen Time communication limits) and iMessage play stays
inside the user's existing conversations.

## Architecture Notes

A few decisions worth flagging:

- **One `ArcheryScene` per match, NOT per shot.** Rebuilding 400+ SCN nodes
  per arrow was a 1-2s freeze. The scene now mutates in place via
  `updateForStation(_:)` — only target position, camera lookAt, fog distance,
  and wind flag move per shot.
- **`decorate()` runs on the next runloop tick.** Trees / grass / clouds /
  weather are deferred so the LoadingSplash → core scene transition paints a
  frame before the heavy backdrop allocation kicks in.
- **SCN scene release is on a background queue.** Drop the last strong ref on
  a utility queue so the recursive node/geometry/material deinit doesn't block
  SwiftUI's view-swap commit (was a 10s Results→Menu freeze).
- **Bow hidden at idle.** `FirstPersonRig` opacity = 0 + `isHidden = true` when
  `drawProgress == 0`. Fades in over the first 15% of draw. Player sees a
  clean range between shots.
- **Continuous bow-angle physics.** No discrete pin snapping. Trajectory uses
  `hit.y = aim.y + (g/2v²)·d·(40yd_m − d)` with a fixed 40yd baseline. Pin
  choice doesn't affect the trajectory directly — it's the player's job to
  physically align the right pin.
- **All `.ultraThinMaterial` removed.** Replaced with opaque tinted fills.
  Each material was an offscreen Gaussian-blur pass that compounded during
  route transitions.

## Development Notes

- **`xcodegen` regen invalidates provisioning.** When adding capabilities,
  open Xcode once to re-resolve profiles.
- **`SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`** is on.
- See `CHANGELOG.md` for the version history.

## License

Pinline is free software under the [GNU AGPL, version 3 or later](LICENSE). Copyright (C) Blaine Miller.
The name, icon and artwork are not part of that license: see [TRADEMARKS.md](TRADEMARKS.md).
Third-party parts keep their own licenses: see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
Outside contributions need the [contributor agreement](CLA.md).
