import XCTest
import PinlineCore
@testable import Pinline

/// App Group bridge between the host app and the iMessage extension:
/// the legacy pending-turn hand-off and the anti-tamper "highest progress"
/// store that defeats delete-and-replay of older bubbles.
final class IMessageMatchBridgeTests: XCTestCase {

    private var scratch: ScratchDefaults!
    private var originalProvider: (() -> UserDefaults?)!

    override func setUp() {
        super.setUp()
        scratch = ScratchDefaults()
        originalProvider = IMessageMatchBridge.defaultsProvider
        let d = scratch.defaults
        IMessageMatchBridge.defaultsProvider = { d }
    }

    override func tearDown() {
        IMessageMatchBridge.defaultsProvider = originalProvider
        scratch.tearDown()
        super.tearDown()
    }

    // MARK: - Pending turn

    func testPendingTurnSaveLoadClear() {
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
        let m = Fixtures.play([9, 10], into: Fixtures.match(originator: "orig"))
        IMessageMatchBridge.savePendingTurn(m)
        XCTAssertEqual(IMessageMatchBridge.loadPendingTurn(), m)
        // Saving again replaces it.
        let later = Fixtures.play([4], into: m)
        IMessageMatchBridge.savePendingTurn(later)
        XCTAssertEqual(IMessageMatchBridge.loadPendingTurn(), later)
        IMessageMatchBridge.clearPendingTurn()
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
    }

    func testCorruptPendingDataLoadsAsNil() {
        scratch.defaults.set(Data("nope".utf8), forKey: "pinline.pendingOutgoingTurn")
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
    }

    func testMissingAppGroupIsANoOp() {
        IMessageMatchBridge.defaultsProvider = { nil }
        let m = Fixtures.play([1, 2, 3], into: Fixtures.match())
        IMessageMatchBridge.savePendingTurn(m)
        XCTAssertNil(IMessageMatchBridge.loadPendingTurn())
        IMessageMatchBridge.recordMatchProgress(m)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(Fixtures.match(id: m.id)).id, m.id)
    }

    // MARK: - Anti-tamper

    func testTotalShotsCountsBothPlayers() {
        XCTAssertEqual(IMessageMatchBridge.totalShots(in: Fixtures.match()), 0)
        XCTAssertEqual(IMessageMatchBridge.totalShots(in: Fixtures.play([1, 2, 3], into: Fixtures.match())), 3)
    }

    func testRegressedBubbleSnapsBackToTheNewestSnapshot() {
        let start = Fixtures.match()
        let step2 = Fixtures.play([5, 6], into: start)
        let step4 = Fixtures.play([7, 8], into: step2)
        IMessageMatchBridge.recordMatchProgress(step2)
        IMessageMatchBridge.recordMatchProgress(step4)

        // Replay of an older bubble (2 shots) → the cached 4-shot state wins.
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(step2), step4)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(start), step4)
        // Equal progress → incoming accepted.
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(step4), step4)
        // Forward step → incoming accepted even before it's recorded.
        let step5 = Fixtures.play([9], into: step4)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(step5), step5)
    }

    func testProgressOnlyMovesForward() {
        let start = Fixtures.match()
        let step3 = Fixtures.play([1, 2, 3], into: start)
        let step1 = Fixtures.play([1], into: start)
        IMessageMatchBridge.recordMatchProgress(step3)
        IMessageMatchBridge.recordMatchProgress(step1)   // must not overwrite
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(start), step3)
    }

    func testNothingCachedReturnsIncoming() {
        let m = Fixtures.play([1, 2], into: Fixtures.match())
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(m), m)
    }

    func testSnapshotsAreIsolatedPerMatchId() {
        let a = Fixtures.play([1, 2, 3, 4], into: Fixtures.match())
        let b = Fixtures.match()                   // different id, 0 shots
        IMessageMatchBridge.recordMatchProgress(a)
        XCTAssertEqual(IMessageMatchBridge.resolveIncomingMatch(b), b,
                       "another match's progress must not leak into this one")
    }

    // MARK: - Deterministic rematch id

    func testRematchIdIsDeterministicDistinctAndRFC4122v4() {
        let prior = UUID(uuidString: "0B9C2D4E-1111-4222-8333-444455556666")!
        let a = UUID.deterministicRematchID(from: prior)
        XCTAssertEqual(a, UUID.deterministicRematchID(from: prior), "both clients must converge")
        XCTAssertNotEqual(a, prior)
        // Pinned: both devices (any build) must compute this exact id, or
        // concurrent rematches diverge into two games.
        XCTAssertEqual(a.uuidString, Self.pinnedRematchID)

        var seen = Set<UUID>()
        for _ in 0..<200 {
            let p = UUID()
            let r = UUID.deterministicRematchID(from: p)
            XCTAssertNotEqual(r, p)
            seen.insert(r)
            let bytes = withUnsafeBytes(of: r.uuid) { Array($0) }
            XCTAssertEqual(bytes[6] >> 4, 4, "version nibble must be 4")
            XCTAssertEqual(bytes[8] >> 6, 0b10, "variant bits must be RFC 4122")
        }
        XCTAssertEqual(seen.count, 200, "different priors must give different rematch ids")
        // A rematch of a rematch is a new id too (series keep working).
        XCTAssertNotEqual(UUID.deterministicRematchID(from: a), a)
    }

    static let pinnedRematchID = "26982270-422A-42EF-A6B7-54C5D241A657"
}
