import XCTest
import PinlineCore
@testable import Pinline

/// Slot / turn decisions the iMessage extension makes before letting the
/// viewer shoot. A wrong answer here lets a sender replay their own bubble
/// (the pre-1.1 bug) or locks the recipient out of their turn.
final class IMessageTurnResolverTests: XCTestCase {

    private let me = "AAAAAAAA-0000-4000-8000-000000000001"
    private let them = "BBBBBBBB-0000-4000-8000-000000000002"

    func testOriginatorIsPlayerOneAndEveryoneElseIsPlayerTwo() {
        let m = Fixtures.match(p1: me, p2: UUID().uuidString, originator: me)
        XCTAssertEqual(IMessageTurnResolver.viewerSlot(match: m, localId: me), .one)
        XCTAssertEqual(IMessageTurnResolver.viewerSlot(match: m, localId: them), .two)
        // Recipient's random placeholder player2.id doesn't matter — the
        // originator field decides.
        XCTAssertEqual(IMessageTurnResolver.viewerSlot(match: m, localId: UUID().uuidString), .two)
    }

    func testOriginatorFieldBeatsPlayerIds() {
        // Even if player ids say otherwise, the originator marker wins.
        let m = Fixtures.match(p1: them, p2: me, originator: me)
        XCTAssertEqual(IMessageTurnResolver.viewerSlot(match: m, localId: me), .one)
    }

    func testLegacyMatchFallsBackToPlayerIds() {
        let m = Fixtures.match(p1: me, p2: them, originator: nil)
        XCTAssertEqual(IMessageTurnResolver.viewerSlot(match: m, localId: me), .one)
        XCTAssertEqual(IMessageTurnResolver.viewerSlot(match: m, localId: them), .two)
    }

    func testUnknownViewerOrMissingInputsResolveToNil() {
        let legacy = Fixtures.match(p1: me, p2: them, originator: nil)
        XCTAssertNil(IMessageTurnResolver.viewerSlot(match: legacy, localId: UUID().uuidString))
        XCTAssertNil(IMessageTurnResolver.viewerSlot(match: nil, localId: me))
        XCTAssertNil(IMessageTurnResolver.viewerSlot(match: legacy, localId: nil))
    }

    func testNotYourTurnDetection() {
        var m = Fixtures.match(p1: me, p2: them, originator: me)
        XCTAssertFalse(IMessageTurnResolver.isNotViewersTurn(match: m, localId: me), "originator opens")
        XCTAssertTrue(IMessageTurnResolver.isNotViewersTurn(match: m, localId: them))
        m = Fixtures.play([8], into: m)   // originator shot → recipient's turn
        XCTAssertTrue(IMessageTurnResolver.isNotViewersTurn(match: m, localId: me),
                      "the sender must not be able to replay their own bubble")
        XCTAssertFalse(IMessageTurnResolver.isNotViewersTurn(match: m, localId: them))
    }

    func testUnknownSlotIsNeverBlocked() {
        let legacy = Fixtures.play([8], into: Fixtures.match(p1: "x", p2: "y"))
        XCTAssertFalse(IMessageTurnResolver.isNotViewersTurn(match: legacy, localId: me))
        XCTAssertFalse(IMessageTurnResolver.isNotViewersTurn(match: legacy, localId: nil))
    }
}
