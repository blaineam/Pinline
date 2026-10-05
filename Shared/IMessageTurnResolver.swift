import Foundation
import PinlineCore

/// Pure slot / turn decisions for iMessage matches, shared by the
/// extension (MessagesViewController) and unit-tested from the app's test
/// bundle. No Messages framework types — callers pass the local
/// participant's UUID string.
enum IMessageTurnResolver {

    /// Which slot the LOCAL viewer occupies in a given match.
    ///
    /// Resolution order:
    ///   1. `iMessageOriginatorId` — the canonical iMessage signal. The
    ///      originator is always player1; anyone else is player2.
    ///   2. `localPlayerSlot(matching:)` — older builds stamped player1.id
    ///      with the sender's participant UUID but had no dedicated field.
    ///   3. nil — legacy matches with neither marker; the caller falls back
    ///      to the message-sender heuristic.
    static func viewerSlot(match: Match?, localId: String?) -> PlayerSlot? {
        guard let match, let localId else { return nil }
        if let originator = match.iMessageOriginatorId {
            return originator == localId ? .one : .two
        }
        return match.localPlayerSlot(matching: localId)
    }

    /// True when the viewer's slot is known and it is NOT their turn —
    /// the "take my turn" action must drop back to the waiting state.
    /// Unknown slots are not blocked (legacy bubbles rely on the
    /// landing UI's sender heuristic instead).
    static func isNotViewersTurn(match: Match, localId: String?) -> Bool {
        guard let slot = viewerSlot(match: match, localId: localId) else { return false }
        return slot != match.currentShooter
    }
}
