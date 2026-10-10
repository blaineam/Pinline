import Foundation
import UIKit
import PinlineCore
import MillerKit

/// Deterministic mode for the functional XCUITest suite (`PinlineUITests`).
///
/// Activated ONLY by the `-UITestMode` launch argument, and ONLY in DEBUG
/// builds — in Release `isActive` is the constant `false`, every hook below
/// compiles out, and production behaviour is untouched.
///
/// While active the app:
///   * starts from a clean slate — the app's own UserDefaults domain is
///     wiped at launch, and the App Group state (age gate, pending iMessage
///     turn) is redirected to a throwaway suite so the real shared container
///     is never read or written;
///   * never talks to Game Center (no auth, no turn listener, "Try again"
///     is a no-op) so the signed-out states render deterministically;
///   * keeps music off and UIKit animations disabled;
///   * never raises the StoreKit review prompt, never opens another app
///     (the iMessage-return "Open Messages" just goes back to the menu),
///     and holds score popups for 3 s so they can be asserted;
///   * honours a few test-only launch arguments:
///       -UITestTutorialSeen YES|NO   first-run coachmarks (default YES)
///       -UITestRoute <name>          jump to a seeded fixture (see
///                                    `GameSession.applyUITestRoute`)
///       -UITestAgeRequester adult|declined|minor
///                                    stub the Declared Age Range request so
///                                    the Settings "Age Verification" row and
///                                    its feedback alert are testable without
///                                    the system sheet.
///
/// The App Store screenshot rig (`-pinlineScreenshotRoute`,
/// `-pinlineAgeGateOverride`) is a separate, Release-visible mechanism and is
/// deliberately left alone.
enum UITestMode {

    static var isActive: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-UITestMode")
        #else
        return false
        #endif
    }

    /// Whether the app may hand a URL to another app (the iMessage-return
    /// overlay's "Open Messages"). Always true in Release; false under
    /// `-UITestMode` so a tap can't background the app mid-test.
    static var opensExternalURLs: Bool { !isActive }

    /// Score popups normally clear 0.7 s after an arrow lands. Under
    /// `-UITestMode` they are held for `scorePopupHold` instead, so XCTest's
    /// snapshot polling can reliably observe (and assert) them. Always
    /// false in Release.
    static var holdsScorePopup: Bool { isActive }

    #if DEBUG
    /// How long a held score popup stays up (see `holdsScorePopup`).
    static let scorePopupHold: TimeInterval = 3

    /// Name of the throwaway suite standing in for the App Group container.
    static let sharedSuiteName = "pinline.uitest.shared"

    /// Launch-argument value for `-<key> <value>` (lands in the argument
    /// domain of `UserDefaults.standard`, which survives the wipe below).
    static func argument(_ key: String) -> String? {
        UserDefaults.standard.string(forKey: key)
    }

    /// Wipe persisted state and point every App Group seam at a throwaway
    /// suite. Called from `PinlineApp.init` — before any `@StateObject`
    /// (GameSession, UnitsPreference, HapticsManager, RatingManager) reads
    /// its defaults.
    static func prepareForLaunch() {
        guard isActive else { return }
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        UserDefaults.standard.removePersistentDomain(forName: sharedSuiteName)
        let shared = UserDefaults(suiteName: sharedSuiteName) ?? .standard
        AgeGateStore.storeDefaultsProvider = { shared }
        IMessageMatchBridge.defaultsProvider = { shared }
        UIView.setAnimationsEnabled(false)
    }

    /// A rating manager that can never ask for a review: its gates are out
    /// of reach and its counters live in a throwaway suite, so a Results
    /// screen never raises the StoreKit review prompt over the UI under
    /// test (and never touches the real launch/action counters).
    @MainActor
    static func makeRatingManager() -> RatingManager? {
        guard isActive else { return nil }
        let suite = "pinline.uitest.rating"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let gates = RatingManager.Gates(minimumLaunches: .max, minimumDays: .max,
                                        minimumSignificantActions: .max)
        return RatingManager(gates: gates, defaults: UserDefaults(suiteName: suite) ?? .standard)
    }

    /// Stubbed age-range requester selected by `-UITestAgeRequester`.
    /// Nil (use the real system requester) when the argument is absent.
    @MainActor
    static func makeAgeGateService() -> AgeGateService? {
        guard isActive, let raw = argument("UITestAgeRequester") else { return nil }
        let outcome: AgeVerificationOutcome
        switch raw {
        case "adult": outcome = .verifiedAdult
        case "minor": outcome = .notAdult
        default:      outcome = .declined
        }
        return AgeGateService(requester: StubAgeRangeRequester(outcome: outcome))
    }

    /// `-UITestTutorialSeen NO` shows first-run coachmarks; anything else
    /// (including absent) suppresses them so most tests start in-game.
    static var tutorialSeen: Bool {
        argument("UITestTutorialSeen")?.uppercased() != "NO"
    }
    #endif
}

#if DEBUG
/// Test-only stand-in for the Declared Age Range request: always available,
/// answers with a fixed outcome, never presents a system sheet.
struct StubAgeRangeRequester: AgeRangeRequesting {
    let outcome: AgeVerificationOutcome
    var isAvailable: Bool { true }
    @MainActor func requestOutcome() async -> AgeVerificationOutcome { outcome }
}
#endif
