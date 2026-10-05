import XCTest
import PinlineCore
@testable import Pinline

/// Running leaderboard stats. Game Center only keeps BEST_SCORE per board,
/// so totals/streaks/averages are accumulated locally — a bug here posts
/// wrong numbers to the global boards forever.
@MainActor
final class LeaderboardStatsTests: XCTestCase {

    private var scratch: ScratchDefaults!
    private var original: UserDefaults!

    override func setUp() async throws {
        scratch = ScratchDefaults()
        original = LeaderboardStats.defaults
        LeaderboardStats.defaults = scratch.defaults
    }

    override func tearDown() async throws {
        LeaderboardStats.defaults = original
        scratch.tearDown()
    }

    /// Online-style match where the local player ("me") is player1.
    private func online(_ scores: [Int], meAs slot: PlayerSlot = .one) -> Match {
        let m = slot == .one
            ? Fixtures.match(.classic, p1: "me", p2: "them")
            : Fixtures.match(.classic, p1: "them", p2: "me")
        return Fixtures.play(scores, into: m)
    }

    func testFreshStatsAreZero() {
        XCTAssertEqual(LeaderboardStats.bestMatchScore, 0)
        XCTAssertEqual(LeaderboardStats.totalArrows, 0)
        XCTAssertEqual(LeaderboardStats.averageScoreTimes100, 0, "zero-arrow guard")
    }

    func testOnlineCountsOnlyTheLocalSlot() {
        // me (p1): 10, 11, 7 = 28 (2 bullseyes); them (p2): 10, 10, 2.
        let m = online([10, 10, 11, 10, 7, 2])
        let sub = LeaderboardStats.recordMatch(m, wasLocalWin: true, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.totalArrows, 3)
        XCTAssertEqual(LeaderboardStats.totalScore, 28)
        XCTAssertEqual(LeaderboardStats.totalBullseyes, 2)
        XCTAssertEqual(LeaderboardStats.bestMatchScore, 28)
        XCTAssertEqual(sub.bestMatchScore, 28)
        XCTAssertEqual(sub.totalBullseyes, 2)
        XCTAssertEqual(sub.totalArrowsAfter, 3)
        XCTAssertEqual(sub.averageScoreTimes100, 933)   // 2800 / 3, truncated
    }

    func testLocalPlayerAsPlayerTwoCountsSlotTwo() {
        let m = online([1, 9, 1, 9], meAs: .two)
        LeaderboardStats.recordMatch(m, wasLocalWin: nil, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.totalScore, 18)
        XCTAssertEqual(LeaderboardStats.totalArrows, 2)
    }

    func testPassAndPlayCountsBothSlotsAndBestOfTheTwo() {
        // Neither id matches the local player → both shooters are local.
        let m = Fixtures.play([10, 4, 9, 5], into: Fixtures.match(p1: "local.guest", p2: "local.challenger"))
        let sub = LeaderboardStats.recordMatch(m, wasLocalWin: nil, localPlayerId: "G:me")
        XCTAssertEqual(LeaderboardStats.totalArrows, 4)
        XCTAssertEqual(LeaderboardStats.totalScore, 28)
        XCTAssertEqual(LeaderboardStats.totalBullseyes, 1)
        XCTAssertEqual(sub.bestMatchScore, 19, "best of the two shooters' totals")
    }

    func testAccumulatesAcrossMatchesAndAverageRounds() {
        LeaderboardStats.recordMatch(online([10, 0, 10, 0]), wasLocalWin: nil, localPlayerId: "me")
        let sub = LeaderboardStats.recordMatch(online([7, 0]), wasLocalWin: nil, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.totalArrows, 3)
        XCTAssertEqual(LeaderboardStats.totalScore, 27)
        XCTAssertEqual(LeaderboardStats.totalBullseyes, 2)
        XCTAssertEqual(sub.averageScoreTimes100, 900)
        XCTAssertEqual(LeaderboardStats.bestMatchScore, 20, "best is a max, not a sum")
    }

    func testStreakIncrementsResetsOnLossAndIgnoresNil() {
        let m = online([5, 1])
        LeaderboardStats.recordMatch(m, wasLocalWin: true, localPlayerId: "me")
        LeaderboardStats.recordMatch(m, wasLocalWin: true, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.currentStreak, 2)
        LeaderboardStats.recordMatch(m, wasLocalWin: nil, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.currentStreak, 2, "local / iMessage matches don't touch the streak")
        LeaderboardStats.recordMatch(m, wasLocalWin: true, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.currentStreak, 3)
        let afterLoss = LeaderboardStats.recordMatch(m, wasLocalWin: false, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.currentStreak, 0)
        XCTAssertEqual(LeaderboardStats.bestStreak, 3, "best streak is a high-water mark")
        XCTAssertEqual(afterLoss.bestStreak, 3)
        LeaderboardStats.recordMatch(m, wasLocalWin: true, localPlayerId: "me")
        XCTAssertEqual(LeaderboardStats.currentStreak, 1)
        XCTAssertEqual(LeaderboardStats.bestStreak, 3)
    }

    func testSoloRoundNeverRaisesBestMatchScoreButCountsArrows() {
        LeaderboardStats.recordMatch(online([10, 0]), wasLocalWin: nil, localPlayerId: "me")
        var solo = Match(format: .quickfire, player1: Player(id: "me", displayName: "You"), player2: .soloGhost)
        solo = (0..<9).reduce(solo) { m, _ in MatchEngine.recordShot(Fixtures.shot(10), in: m) }
        XCTAssertTrue(solo.isComplete)
        let sub = LeaderboardStats.recordMatch(solo, wasLocalWin: nil, localPlayerId: "me",
                                               countsForBestMatchScore: false)
        XCTAssertEqual(LeaderboardStats.bestMatchScore, 10)
        XCTAssertEqual(sub.bestMatchScore, 10)
        XCTAssertEqual(LeaderboardStats.totalArrows, 10)
        XCTAssertEqual(LeaderboardStats.totalBullseyes, 10)
    }
}
