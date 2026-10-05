import XCTest
import GameKit
import PinlineCore
@testable import Pinline

/// Pure Game Center decisions extracted from GameCenterManager: slot
/// seeding, per-participant outcomes, leaderboard gating and matchmaking
/// pools.
@MainActor
final class GameCenterLogicTests: XCTestCase {

    func testSlotOrderingIsTheSameOnBothDevices() {
        let a = Player(id: "G:1001", displayName: "Ann")
        let b = Player(id: "G:2002", displayName: "Bob")
        // Device A seeds with (local A, opponent B); device B with (B, A).
        let onA = GameCenterManager.orderedPlayers(local: a, opponent: b)
        let onB = GameCenterManager.orderedPlayers(local: b, opponent: a)
        XCTAssertEqual(onA.0.id, "G:1001")
        XCTAssertEqual(onA.1.id, "G:2002")
        XCTAssertEqual(onA.0, onB.0)
        XCTAssertEqual(onA.1, onB.1)
        // Lexical, not numeric: "G:9" sorts after "G:10".
        let nine = Player(id: "G:9", displayName: "x"), ten = Player(id: "G:10", displayName: "y")
        XCTAssertEqual(GameCenterManager.orderedPlayers(local: nine, opponent: ten).0.id, "G:10")
    }

    func testWinningSlotPerOutcome() {
        XCTAssertEqual(GameCenterManager.winningSlot(for: .player1Won), .one)
        XCTAssertEqual(GameCenterManager.winningSlot(for: .player2Won), .two)
        XCTAssertNil(GameCenterManager.winningSlot(for: .tiedAwaitingShootOff))
        XCTAssertNil(GameCenterManager.winningSlot(for: .inProgress))
    }

    func testParticipantOutcomesFromBothLocalSlots() {
        typealias O = GKTurnBasedMatch.Outcome
        func outcome(_ isLocal: Bool, _ local: PlayerSlot?, _ win: PlayerSlot?) -> O {
            GameCenterManager.participantOutcome(isLocal: isLocal, localSlot: local, winningSlot: win)
        }
        // Local is player1 and p1 won.
        XCTAssertEqual(outcome(true, .one, .one), .won)
        XCTAssertEqual(outcome(false, .one, .one), .lost)
        // Local is player1 and p2 won.
        XCTAssertEqual(outcome(true, .one, .two), .lost)
        XCTAssertEqual(outcome(false, .one, .two), .won)
        // Local is player2.
        XCTAssertEqual(outcome(true, .two, .two), .won)
        XCTAssertEqual(outcome(false, .two, .two), .lost)
        XCTAssertEqual(outcome(true, .two, .one), .lost)
        XCTAssertEqual(outcome(false, .two, .one), .won)
        // Tie → everyone tied.
        for local in [PlayerSlot.one, .two] {
            XCTAssertEqual(outcome(true, local, nil), .tied)
            XCTAssertEqual(outcome(false, local, nil), .tied)
        }
        // Exactly one winner and one loser for any decided match.
        for local in [PlayerSlot.one, .two] {
            for win in [PlayerSlot.one, .two] {
                let pair = [outcome(true, local, win), outcome(false, local, win)]
                XCTAssertEqual(Set(pair.map(\.rawValue)), Set([O.won.rawValue, O.lost.rawValue]))
            }
        }
    }

    func testMatchmakingPoolsAreDisjointPerTargetMode() {
        XCTAssertEqual(TargetMode.olympic.gameCenterPlayerGroup, 1)
        XCTAssertEqual(TargetMode.animalsOnly.gameCenterPlayerGroup, 2)
        XCTAssertEqual(Set(TargetMode.allCases.map(\.gameCenterPlayerGroup)).count, TargetMode.allCases.count)
        XCTAssertFalse(TargetMode.allCases.map(\.gameCenterPlayerGroup).contains(0),
                       "group 0 is the legacy pre-gate pool")
    }

    func testAverageBoardIsWithheldUntilFiftyArrows() {
        func ids(arrows: Int) -> [String] {
            GameCenterManager.leaderboardPushes(for: .init(
                bestMatchScore: 30, totalBullseyes: 4, bestStreak: 2,
                averageScoreTimes100: 812, totalArrowsAfter: arrows)).map(\.id)
        }
        let base = [GameCenterManager.highScoreLeaderboardID,
                    GameCenterManager.bullseyesLeaderboardID,
                    GameCenterManager.streakLeaderboardID]
        XCTAssertEqual(ids(arrows: 0), base)
        XCTAssertEqual(ids(arrows: 49), base)
        XCTAssertEqual(ids(arrows: 50), base + [GameCenterManager.avgScoreLeaderboardID])
        let values = GameCenterManager.leaderboardPushes(for: .init(
            bestMatchScore: 30, totalBullseyes: 4, bestStreak: 2,
            averageScoreTimes100: 812, totalArrowsAfter: 51)).map(\.value)
        XCTAssertEqual(values, [30, 4, 2, 812])
        XCTAssertFalse(ids(arrows: 1000).contains(GameCenterManager.winsLeaderboardID),
                       "wins are submitted separately, only on an online win")
    }

    func testLeaderboardIdsMatchTheASCSetupScript() throws {
        // scripts/asc-leaderboards.swift creates the boards in App Store
        // Connect; a typo on either side means scores silently go nowhere.
        // (The simulator test host can read the repo via #filePath.)
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/asc-leaderboards.swift")
        let text = try String(contentsOf: script, encoding: .utf8)
        for id in [GameCenterManager.winsLeaderboardID,
                   GameCenterManager.highScoreLeaderboardID,
                   GameCenterManager.bullseyesLeaderboardID,
                   GameCenterManager.streakLeaderboardID,
                   GameCenterManager.avgScoreLeaderboardID] {
            XCTAssertTrue(text.contains("vendorIdentifier: \"\(id)\""), "\(id) is not created by asc-leaderboards.swift")
        }
    }
}
