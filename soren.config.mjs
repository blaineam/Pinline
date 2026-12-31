// soren.config.mjs — QA suites for Pinline.
//
// Run locally:   node ../_shared/soren/soren.mjs run Pinline
//                node ../_shared/soren/soren.mjs run Pinline core
//                node ../_shared/soren/soren.mjs doctor Pinline
//
// Soren (🦉, the QA counterpart to Rocket) lives in _shared/soren and is
// pluggable per project via this file. See _shared/soren/docs/config.md.
//
// `root` defaults to this file's directory (the Pinline repo), so every `cwd`
// / `project` path below is relative to the repo root.
export default {
  name: 'Pinline',
  github: { repo: 'blaineam/Pinline', workflow: 'pipeline.yml' },
  suites: {
    // Focused checks for the paywall change (.github/pipeline.json): purchases, restores, earlier buyers, the paywall.
    'wave-unit': {
      type: 'xcodebuild-test', project: 'Pinline.xcodeproj', scheme: 'PinlineTests',
      destination: 'platform=iOS Simulator,name=Wave iPhone', xcodegen: true, buildGroup: 'app',
      extraArgs: ['-only-testing:PinlineTests/PackBillingDisclosureTests', '-only-testing:PinlineTests/LifetimeCardTests', '-only-testing:PinlineTests/PackStoreTests', '-only-testing:PinlineTests/PlayerWonRegistryTests', '-only-testing:PinlineTests/PurchaseFlowTests', '-collect-test-diagnostics', 'never'],
      description: 'Purchases, restores, earlier buyers, plan registry',
    },
    'wave-ui-iphone': {
      type: 'xcodebuild-test', project: 'Pinline.xcodeproj', scheme: 'PinlineUITests',
      destination: 'platform=iOS Simulator,name=Wave iPhone', xcodegen: true, buildGroup: 'ui',
      extraArgs: ['-only-testing:PinlineUITests/PackUITests', '-only-testing:PinlineUITests/ReviewShotUITests', '-collect-test-diagnostics', 'never'],
      description: 'Paywall on iPhone',
    },
    'wave-ui-ipad': {
      type: 'xcodebuild-test', project: 'Pinline.xcodeproj', scheme: 'PinlineUITests',
      destination: 'platform=iOS Simulator,name=Wave iPad', xcodegen: true, buildGroup: 'ui',
      extraArgs: ['-only-testing:PinlineUITests/PackUITests', '-collect-test-diagnostics', 'never'],
      description: 'Paywall on iPad',
    },
    'wave-upgrade': { type: 'cmd', cmd: 'scripts/upgrade-check.sh', description: 'Opens over the data of the build before this change' },
    // Store screenshots through Hank (iPhone, English): Hank boots/queues the simulator, pins the status bar, and rejects
    // leaked status bars, unsettled frames and blank frames. Any failed frame fails the suite.
    screenshots: { type: 'cmd', cmd: 'Tools/capture_screenshots_hank.sh', env: { CAP_DEVICES: 'iphone-6.9', CAP_LOCALES: 'en-US', HANK_SHOTS_OUT: 'soren-artifacts/hank-shots', KERN_SHOTS_OUT: 'soren-artifacts/hank-shots', SHOTS_DIR: 'soren-artifacts/hank-shots' }, description: 'Hank-driven iPhone store screenshots with capture guards', tags: ['screenshots'] },
    'screenshots-duo': { type: 'cmd', cmd: 'Tools/capture_duo_hank.sh', env: { CAP_LOCALES: '', HANK_SHOTS_OUT: 'soren-artifacts/hank-shots-duo', KERN_SHOTS_OUT: 'soren-artifacts/hank-shots-duo', HANK_DUO_OUT: 'soren-artifacts/hank-shots-duo' }, description: 'iPhone Duo cover + inner panels; Hank folds and unfolds the simulator', tags: ['duo'] },
    // ── THE primary gate. PinlineCore is the pure-Swift domain package: Match,
    //    Shot, ArrowPhysics, SwayCalculator, Scoring, DeterministicRange,
    //    ContentGate, SoloLeaderboard, ScenePhaseGate, MatchEngine 1v1 rules,
    //    legacy-JSON migration, RangeBuilder golden determinism, ShotEngine
    //    timeline. ~120 XCTest cases, no UI, no simulator — runs in well
    //    under a second on the Mac destination.
    //    There is no `swift` runner type in Soren, so this rides the `cmd`
    //    escape hatch; `swift test` exits non-zero on any failure, which is
    //    exactly the pass/fail signal `cmd` looks for.
    core: {
      type: 'cmd',
      cmd: 'swift',
      args: ['test'],
      cwd: 'PinlineCore',
      description: 'PinlineCore package tests (scoring, physics, match, gates)',
      tags: ['regression'],
    },

    // ── iOS unit tests for everything OUTSIDE PinlineCore: the app target
    //    plus Shared/ (compiled into the app, so @testable reaches it) — the
    //    iMessage payload codec + anti-tamper bridge + turn resolver (the
    //    PinlineMessages extension's logic), deep links, GameSession routing
    //    and age-gate coercion, Game Center slot/outcome/leaderboard helpers,
    //    leaderboard stats, AgeGateService, fletching/units prefs, SFX
    //    synthesis, the iMessage screenshot stub's synthetic matches, the
    //    in-bubble InMessageGameView (hosted in a window — Messages is the
    //    only real host), haptics/audio toggles, and the DEBUG -UITestRoute
    //    fixtures the UI suite relies on. Dedicated `PinlineTests` scheme so the `Pinline` scheme's
    //    test action stays the screenshot capture rig.
    // Run before unit-ios: a new simulator's first StoreKit test process cannot buy. Its own build folder, so the unit
    // suite's coverage report is not changed by it.
    'storekit-prime': {
      type: 'xcodebuild-test', project: 'Pinline.xcodeproj', scheme: 'PinlineTests',
      destination: `platform=iOS Simulator,name=iPhone 17 Pro,OS=${process.env.GITHUB_ACTIONS ? 'latest' : '27.0'}`, xcodegen: true,
      derivedDataPath: `${process.env.HOME}/Library/Developer/Xcode/DerivedData/soren-pinline-prime`,
      extraArgs: ['-only-testing:PinlineTests/StoreKitPrimeTests', '-collect-test-diagnostics', 'never'],
      description: 'Opens the local StoreKit store once on a new simulator',
    },

    'unit-ios': {
      type: 'xcodebuild-test',
      project: 'Pinline.xcodeproj',
      scheme: 'PinlineTests',
      destination: `platform=iOS Simulator,name=iPhone 17 Pro,OS=${process.env.GITHUB_ACTIONS ? 'latest' : '27.0'}`,
      xcodegen: true,
      description: 'App + Shared + iMessage-bridge unit tests (codec, anti-tamper, GameSession, Game Center logic, leaderboard stats, age-gate service)',
      tags: ['regression'],
    },

    // ── Localization: all three string catalogs (app, iMessage extension,
    //    PinlineCore) fully translated in all 8 non-English locales, no stale
    //    keys, and format specifiers matching the source. Pure node, <1 s.
    l10n: {
      type: 'cmd',
      cmd: 'node',
      args: ['--test', 'scripts/tests/l10n.test.mjs'],
      cwd: '.',
      description: 'String-catalog completeness + format-specifier parity (9 languages)',
      tags: ['regression'],
    },

    // ── iOS: a BUILD gate, deliberately not a test gate.
    //
    //    The `Pinline` scheme's test action contains exactly one target —
    //    PinlineScreenshotUITests — and that target is an App Store SCREENSHOT
    //    CAPTURE RIG, not a test suite: its single `testCaptureIMessageScene`
    //    drives Messages to the Pinline bubble, saves an XCTAttachment, and
    //    asserts nothing. Wiring it into a release gate would report green (or
    //    red) for reasons that have nothing to do with correctness and would
    //    make the QA board actively misleading, so `action: 'build'` is used —
    //    same pattern Haven uses for its test-target-less HavenMac scheme.
    //    Correctness lives in `core` + `unit-ios`; this leg proves the app +
    //    the iMessage extension still compile against it.
    //
    //    The .xcodeproj is gitignored (XcodeGen from project.yml), so
    //    `xcodegen: true` regenerates it when missing.
    ios: {
      type: 'xcodebuild-test',
      action: 'build',
      project: 'Pinline.xcodeproj',
      scheme: 'Pinline',
      destination: `platform=iOS Simulator,name=iPhone 17 Pro,OS=${process.env.GITHUB_ACTIONS ? 'latest' : '27.0'}`,
      xcodegen: true,
      description: 'iOS build gate (Pinline scheme — app + iMessage extension)',
    },

    // ── Functional UI tests (XCUITest, `PinlineUITests` scheme): every
    //    main-app screen + key flow — menu pickers, Settings (units,
    //    fletching, toggles, replay tutorial, stubbed age verification),
    //    Support / "Enjoying Pinline?" / About sections, tutorial
    //    coachmarks, HUD, shooting + score popup, pass-and-play handoff,
    //    end summary, results/rematch/solo personal best, signed-out Game
    //    Center lobby + leaderboard, waiting/replay/iMessage-return
    //    overlays, blocked 3D-Animals deep link (verify → play, and the
    //    declined / under-18 explanations). The app runs in the
    //    DEBUG-only `-UITestMode` (Pinline/UITestMode.swift): wiped
    //    defaults, no Game Center, no review prompt, no hand-off to
    //    Messages, seeded `-UITestRoute` fixtures. Same
    //    suite on both form factors; iPad adds centred-column checks.
    //    Records line coverage of the Pinline target (incl. SwiftUI views).
    //    Not covered: GK matchmaker/leaderboard view controllers (need a
    //    real Game Center account), the system Declared Age Range sheet,
    //    and the iMessage extension inside Messages (screenshot rig +
    //    unit-tested codec/resolver/bridge).
    'ui-iphone': {
      type: 'xcodebuild-test',
      project: 'Pinline.xcodeproj',
      scheme: 'PinlineUITests',
      destination: `platform=iOS Simulator,name=iPhone 17 Pro,OS=${process.env.GITHUB_ACTIONS ? 'latest' : '27.0'}`,
      xcodegen: true,
      derivedDataPath: '/tmp/soren-dd-pinline-ui',
      description: 'XCUITest: every screen + flow on iPhone (UI-test mode, seeded fixtures)',
      tags: ['regression'],
    },
    'ui-ipad': {
      type: 'xcodebuild-test',
      project: 'Pinline.xcodeproj',
      scheme: 'PinlineUITests',
      destination: `platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=${process.env.GITHUB_ACTIONS ? 'latest' : '27.0'}`,
      xcodegen: true,
      derivedDataPath: '/tmp/soren-dd-pinline-ui',
      description: 'XCUITest: every screen + flow on iPad, plus centred-column layout checks',
      tags: ['regression'],
    },

    // NOTE: PinlineScreenshotUITests is intentionally NOT a suite here. Soren's
    // `run <project>` with no suite names runs EVERY declared suite, so there is
    // no "declared but off by default" state — the only honest way to keep a
    // capture rig out of the release gate is to leave it undeclared. Capture it
    // with the dedicated tooling instead: Tools/ + scripts/ (capture_imessage).
    // Functional UI coverage lives in the separate PinlineUITests target
    // (ui-iphone / ui-ipad above), which never touches Messages.
  },

  // Suites whose green is the release gate.
  release: { requireGreen: ['core', 'unit-ios', 'ios', 'ui-iphone'] },
};
