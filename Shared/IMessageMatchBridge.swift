import Foundation
import PinlineCore

/// Stores the most-recently-played Match in App Group shared UserDefaults
/// so the iMessage extension can pick it up on next activation and offer
/// a "Send your turn" button that inserts a fresh bubble.
///
/// **IMPORTANT — App Group setup required.** Both the main app and the
/// `PinlineMessages` extension must have App Group
/// `group.com.blainemiller.pinline` enabled in their *Signing &
/// Capabilities* tab in Xcode AND have the same group identifier listed
/// in their respective `.entitlements` files. Without that, the
/// `UserDefaults(suiteName:)` lookup resolves to nil and the round-trip
/// silently falls back to "no-op + log".
///
/// To enable:
///   1. Open Pinline.xcodeproj
///   2. Select the Pinline target → Signing & Capabilities → + Capability →
///      App Groups → check `group.com.blainemiller.pinline`
///   3. Repeat for the PinlineMessages target
///   4. Verify the .entitlements files contain
///      `com.apple.security.application-groups = [group.com.blainemiller.pinline]`
///
/// The file lives in the shared `Shared/` directory and is compiled into
/// both the app and the iMessage extension so both sides use the exact
/// same key + format.
public enum IMessageMatchBridge {
    /// The App Group identifier shared between the host app and the
    /// PinlineMessages extension. Must match what's enabled in Xcode
    /// capabilities + listed in both .entitlements files.
    public static let appGroupID = "group.com.blainemiller.pinline"
    private static let pendingKey = "pinline.pendingOutgoingTurn"

    /// Resolve the shared UserDefaults suite, or nil if the App Group
    /// capability isn't enabled in the build. Logged once on miss so
    /// the user/dev sees a clear hint about wiring the capability.
    private static var shared: UserDefaults? {
        guard let defaults = UserDefaults(suiteName: appGroupID) else {
            print("[PINLINE] App Group not configured — pending turns will not reach the iMessage extension.")
            return nil
        }
        return defaults
    }

    /// Persist a Match payload for the iMessage extension to pick up on
    /// next activation. Called from the host app when the local player
    /// completes their arrow in an iMessage-originated match.
    public static func savePendingTurn(_ match: Match) {
        guard let defaults = shared else { return }
        if let data = try? JSONEncoder().encode(match) {
            defaults.set(data, forKey: pendingKey)
        }
    }

    /// Read the pending Match payload (if any). Called from the iMessage
    /// extension's `willBecomeActive` so it can surface a "Send your turn"
    /// CTA instead of the default landing UI.
    public static func loadPendingTurn() -> Match? {
        guard let defaults = shared,
              let data = defaults.data(forKey: pendingKey),
              let match = try? JSONDecoder().decode(Match.self, from: data) else { return nil }
        return match
    }

    /// Clear the pending Match payload after the extension successfully
    /// sends the bubble back to the conversation.
    public static func clearPendingTurn() {
        shared?.removeObject(forKey: pendingKey)
    }
}
