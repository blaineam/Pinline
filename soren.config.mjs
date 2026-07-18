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
  suites: {
    // ── THE primary gate. PinlineCore is the pure-Swift domain package: Match,
    //    Shot, ArrowPhysics, SwayCalculator, Scoring, DeterministicRange,
    //    ContentGate, SoloLeaderboard, ScenePhaseGate. 66 XCTest cases, no UI,
    //    no simulator — runs in well under a second on the Mac destination.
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
    //    Correctness lives in `core`; this leg proves the app + the iMessage
    //    extension still compile against it.
    //
    //    The .xcodeproj is gitignored (XcodeGen from project.yml), so
    //    `xcodegen: true` regenerates it when missing.
    ios: {
      type: 'xcodebuild-test',
      action: 'build',
      project: 'Pinline.xcodeproj',
      scheme: 'Pinline',
      destination: 'platform=iOS Simulator,name=iPhone 17 Pro',
      xcodegen: true,
      description: 'iOS build gate (Pinline scheme — app + iMessage extension)',
    },

    // NOTE: PinlineScreenshotUITests is intentionally NOT a suite here. Soren's
    // `run <project>` with no suite names runs EVERY declared suite, so there is
    // no "declared but off by default" state — the only honest way to keep a
    // capture rig out of the release gate is to leave it undeclared. Capture it
    // with the dedicated tooling instead: Tools/ + scripts/ (capture_imessage).
  },

  // Suites whose green is the release gate.
  release: { requireGreen: ['core', 'ios'] },
};
