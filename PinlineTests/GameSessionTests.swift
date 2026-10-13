import XCTest
import PinlineCore
@testable import Pinline

/// GameSession routing: every match-seeding/entry path consults the age
/// gate, rematches sanitise, solo results are recorded without touching
/// the 1v1 best, online wins drive the streak, and Game Center events are
/// deferred while the scene is inactive.
@MainActor
final class GameSessionTests: AgeGateIsolatedTestCase {

    private var standard: StandardDefaultsSnapshot!
    private var stats: ScratchDefaults!
    private var originalStats: UserDefaults!

    private static let standardKeys: [String] = {
        var keys = ["pinline.preferredTargetMode", "pinline.tutorialSeen", "pinline.fletchingColor"]
        for f in MatchFormat.allCases {
            for m in TargetMode.allCases { keys.append("pinline.solo.personalBest.\(f.rawValue).\(m.rawValue)") }
        }
        return keys
    }()

    override func setUp() async throws {
        try await super.setUp()
        standard = StandardDefaultsSnapshot(keys: Self.standardKeys)
        stats = ScratchDefaults("stats")
        originalStats = LeaderboardStats.defaults
        LeaderboardStats.defaults = stats.defaults
    }

    override func tearDown() async throws {
        LeaderboardStats.defaults = originalStats
        stats.tearDown()
        standard.restore()
        try await super.tearDown()
    }

    private func session(adult: Bool, requester: MockAgeRangeRequester? = nil) -> GameSession {
        AgeGateStore.saveStatus(adult ? .adultVerified : .notAdult)
        return GameSession(ageGate: AgeGateService(requester: requester ?? MockAgeRangeRequester()))
    }

    private func gameMatch(_ s: GameSession) -> Match? {
        if case .game(let m) = s.route { return m }
        return nil
    }

    // MARK: - Preference coercion

    func testInitCoercesStoredAnimalsPreferenceForNonVerifiedUser() {
        UserDefaults.standard.set("animalsOnly", forKey: "pinline.preferredTargetMode")
        XCTAssertEqual(session(adult: false).preferredTargetMode, .olympic)
        XCTAssertEqual(session(adult: true).preferredTargetMode, .animalsOnly)
    }

    func testLegacyStandardOrMissingPreferenceIsOlympicAndChoicesPersist() {
        UserDefaults.standard.set("standard", forKey: "pinline.preferredTargetMode")
        XCTAssertEqual(session(adult: true).preferredTargetMode, .olympic)
        UserDefaults.standard.removeObject(forKey: "pinline.preferredTargetMode")
        let s = session(adult: true)
        XCTAssertEqual(s.preferredTargetMode, .olympic)
        s.preferredTargetMode = .animalsOnly
        XCTAssertEqual(UserDefaults.standard.string(forKey: "pinline.preferredTargetMode"), "animalsOnly")
        XCTAssertEqual(s.effectiveTargetMode, .animalsOnly)
    }

    func testEffectiveTargetModeFollowsTheGate() {
        UserDefaults.standard.set("animalsOnly", forKey: "pinline.preferredTargetMode")
        let s = session(adult: true)
        XCTAssertEqual(s.effectiveTargetMode, .animalsOnly)
        // Simulate the cached verdict being revoked under a live session:
        // a fresh session for a minor never seeds animals.
        let minor = session(adult: false)
        minor.preferredTargetMode = .animalsOnly   // e.g. a stale picker write
        XCTAssertEqual(minor.effectiveTargetMode, .olympic)
        minor.startLocalMatch(format: .quickfire)
        XCTAssertEqual(gameMatch(minor)?.targetMode, .olympic)
    }

    // MARK: - Tutorial

    func testTutorialCompleteAndResetPersist() {
        let s = session(adult: false)
        XCTAssertFalse(s.tutorialSeen)
        s.completeTutorial()
        XCTAssertTrue(s.tutorialSeen)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "pinline.tutorialSeen"))
        XCTAssertTrue(GameSession(ageGate: s.ageGate).tutorialSeen, "seen survives relaunch")
        s.resetTutorial()
        XCTAssertFalse(s.tutorialSeen)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "pinline.tutorialSeen"))
    }

    // MARK: - Local / solo starts

    func testStartLocalMatchSeedsDistinctPlayersAndLocalOrigin() throws {
        UserDefaults.standard.set("white", forKey: "pinline.fletchingColor")
        let s = session(adult: false)
        s.matchOrigin = .iMessage
        s.startLocalMatch(format: .classic)
        let m = try XCTUnwrap(gameMatch(s))
        XCTAssertEqual(m.format, .classic)
        XCTAssertEqual(s.matchOrigin, .local)
        XCTAssertNil(s.currentGKMatch)
        XCTAssertEqual(m.player2.id, Player.localChallenger.id)
        XCTAssertEqual(m.player1.fletchingColorRaw, "white")
        XCTAssertNotEqual(m.player1.fletchingColorRaw, m.player2.fletchingColorRaw)
        XCTAssertFalse(m.isSolo)
    }

    func testStartSoloMatchUsesSoloGhost() throws {
        UserDefaults.standard.set("amber", forKey: "pinline.fletchingColor")
        let s = session(adult: false)
        s.startSoloMatch(format: .tournament)
        let m = try XCTUnwrap(gameMatch(s))
        XCTAssertTrue(m.isSolo)
        XCTAssertEqual(m.player1.fletchingColorRaw, "amber")
        XCTAssertEqual(m.player1.bowColorHex, FletchingColor.amber.bowColorHex)
        XCTAssertEqual(m.targetMode, .olympic)
    }

    // MARK: - Incoming matches + age gate

    func testIMessageAnimalMatchIsHeldForNonVerifiedUser() {
        let s = session(adult: false)
        let animals = Fixtures.match(mode: .animalsOnly)
        s.enterIMessageMatch(animals)
        XCTAssertEqual(s.route, .menu, "must not enter an animal-targets game")
        XCTAssertEqual(s.matchOrigin, .local)
        XCTAssertEqual(s.blockedAnimalMatch?.match, animals)
        XCTAssertEqual(s.blockedAnimalMatch?.origin, .iMessage)
        // Retrying without verification does nothing.
        s.retryBlockedAnimalMatch()
        XCTAssertEqual(s.route, .menu)
        XCTAssertNotNil(s.blockedAnimalMatch)
    }

    func testRetryAfterVerificationEntersThroughTheOriginalOrigin() async {
        let mock = MockAgeRangeRequester(outcome: .verifiedAdult)
        let s = session(adult: false, requester: mock)
        AgeGateStore.saveStatus(.undetermined)
        let animals = Fixtures.match(mode: .animalsOnly)
        s.enterIMessageMatch(animals)
        XCTAssertNotNil(s.blockedAnimalMatch)
        await s.ageGate.requestAdultVerification()
        XCTAssertTrue(s.ageGate.isAdultVerified)
        s.retryBlockedAnimalMatch()
        XCTAssertNil(s.blockedAnimalMatch)
        XCTAssertEqual(s.route, .game(animals))
        XCTAssertEqual(s.matchOrigin, .iMessage)
    }

    /// Regression: the blocked-match alert's dismissal clears
    /// `blockedAnimalMatch` while the age check is in flight, so the retry
    /// must use the match captured when "Verify Age" was tapped.
    func testRetryUsesCapturedMatchAfterAlertDismissalClearedIt() async {
        let mock = MockAgeRangeRequester(outcome: .verifiedAdult)
        let s = session(adult: false, requester: mock)
        AgeGateStore.saveStatus(.undetermined)
        let animals = Fixtures.match(mode: .animalsOnly)
        s.enterIMessageMatch(animals)
        let captured = s.blockedAnimalMatch
        XCTAssertNotNil(captured)
        s.blockedAnimalMatch = nil   // the alert's isPresented setter
        await s.ageGate.requestAdultVerification()
        s.retryBlockedAnimalMatch(captured)
        XCTAssertEqual(s.route, .game(animals))
        XCTAssertEqual(s.matchOrigin, .iMessage)
        XCTAssertNil(s.blockedAnimalMatch)
    }

    func testOlympicIMessageMatchEntersDirectly() {
        let s = session(adult: false)
        let m = Fixtures.match(mode: .olympic)
        s.enterIMessageMatch(m)
        XCTAssertEqual(s.route, .game(m))
        XCTAssertEqual(s.matchOrigin, .iMessage)
        XCTAssertNil(s.blockedAnimalMatch)
    }

    func testAdultEntersAnimalIMessageMatch() {
        let s = session(adult: true)
        let m = Fixtures.match(mode: .animalsOnly)
        s.enterIMessageMatch(m)
        XCTAssertEqual(s.route, .game(m))
    }

    // MARK: - Rematch

    func testRematchSanitisesAnimalsForMinorAndKeepsThemForAdult() throws {
        let prior = Fixtures.play([5, 6, 7], into: Fixtures.match(.classic, mode: .animalsOnly))
        let minor = session(adult: false)
        minor.matchOrigin = .gameCenter
        minor.rematch(from: prior)
        let fresh = try XCTUnwrap(gameMatch(minor))
        XCTAssertEqual(fresh.targetMode, .olympic)
        XCTAssertNotEqual(fresh.id, prior.id)
        XCTAssertEqual(fresh.format, .classic)
        XCTAssertEqual(fresh.player1, prior.player1)
        XCTAssertEqual(fresh.player2, prior.player2)
        XCTAssertEqual(fresh.shotsTaken(by: .one) + fresh.shotsTaken(by: .two), 0)
        XCTAssertEqual(fresh.outcome, .inProgress)
        XCTAssertEqual(minor.matchOrigin, .local, "a rematch is always local")

        let adult = session(adult: true)
        adult.rematch(from: prior)
        XCTAssertEqual(gameMatch(adult)?.targetMode, .animalsOnly)
    }

    // MARK: - Finishing

    private func soloRound(_ perArrow: Int, format: MatchFormat = .quickfire) -> Match {
        var m = Match(format: format, player1: .localGuest, player2: .soloGhost)
        for _ in 0..<(format.endsCount * format.arrowsPerEnd) {
            m = MatchEngine.recordShot(Fixtures.shot(perArrow), in: m)
        }
        return m
    }

    func testFinishSoloRecordsPersonalBestWithoutRaisingBestMatchScore() {
        let s = session(adult: false)
        let first = soloRound(9)
        s.finishMatch(first)
        XCTAssertEqual(s.route, .results(first))
        XCTAssertEqual(s.lastSoloResult, .init(score: 81, best: 81, isNewBest: true))
        XCTAssertEqual(LeaderboardStats.bestMatchScore, 0, "solo totals never feed the 1v1 best board")
        XCTAssertEqual(LeaderboardStats.totalArrows, 9, "…but arrows still count")

        s.finishMatch(soloRound(5))
        XCTAssertEqual(s.lastSoloResult, .init(score: 45, best: 81, isNewBest: false))
        s.finishMatch(soloRound(10))
        XCTAssertEqual(s.lastSoloResult, .init(score: 90, best: 90, isNewBest: true))
        XCTAssertEqual(LeaderboardStats.bestMatchScore, 0)
    }

    func testFinishVersusClearsSoloResultAndLocalMatchesLeaveStreakAlone() {
        let s = session(adult: false)
        s.finishMatch(soloRound(9))
        XCTAssertNotNil(s.lastSoloResult)
        let versus = Fixtures.play([10, 0, 10, 0], into: Fixtures.match(p1: s.localPlayer.id, p2: "x"))
        XCTAssertEqual(versus.outcome, .player1Won)
        s.matchOrigin = .local
        s.finishMatch(versus)
        XCTAssertNil(s.lastSoloResult)
        XCTAssertEqual(s.route, .results(versus))
        XCTAssertEqual(LeaderboardStats.currentStreak, 0)
        XCTAssertEqual(LeaderboardStats.bestMatchScore, 20)

        s.matchOrigin = .iMessage
        s.finishMatch(versus)
        XCTAssertEqual(LeaderboardStats.currentStreak, 0, "iMessage wins are not competitive streak wins")
    }

    func testOnlineWinsAndLossesDriveTheStreakForEitherSlot() {
        let s = session(adult: false)
        s.localPlayer = Player(id: "G:me", displayName: "Me")
        let iWinAsP1 = Fixtures.play([10, 0, 10, 0], into: Fixtures.match(p1: "G:me", p2: "G:you"))
        let iWinAsP2 = Fixtures.play([0, 10, 0, 10], into: Fixtures.match(p1: "G:you", p2: "G:me"))
        let iLoseAsP2 = Fixtures.play([10, 0, 10, 0], into: Fixtures.match(p1: "G:you", p2: "G:me"))
        s.matchOrigin = .gameCenter
        s.finishMatch(iWinAsP1)
        s.matchOrigin = .gameCenter
        s.finishMatch(iWinAsP2)
        XCTAssertEqual(LeaderboardStats.currentStreak, 2)
        s.matchOrigin = .gameCenter
        s.finishMatch(iLoseAsP2)
        XCTAssertEqual(LeaderboardStats.currentStreak, 0)
        XCTAssertEqual(LeaderboardStats.bestStreak, 2)
        XCTAssertNil(s.currentGKMatch)
    }

    func testReturnToMenuResetsOrigin() {
        let s = session(adult: false)
        s.enterIMessageMatch(Fixtures.match())
        s.returnToMenu()
        XCTAssertEqual(s.route, .menu)
        XCTAssertEqual(s.matchOrigin, .local)
    }

    // MARK: - Scene-phase gate wiring

    func testTurnEventsAreDeferredWhileInactiveAndFlushedOnActivation() {
        let s = session(adult: false)
        s.startLocalMatch(format: .quickfire)
        s.setScenePhaseActive(false)
        s.turnEventGate.submit(.matchRemoved)
        XCTAssertEqual(s.pendingTurnEventCount, 1)
        if case .game = s.route {} else { XCTFail("a backgrounded event must not be handled yet") }
        s.setScenePhaseActive(true)
        XCTAssertEqual(s.pendingTurnEventCount, 0)
        XCTAssertEqual(s.route, .menu, "matchRemoved drops an in-flight game once active")
    }

    func testTurnEventsAreHandledImmediatelyWhileActive() {
        let s = session(adult: false)
        s.startLocalMatch(format: .quickfire)
        s.turnEventGate.submit(.matchRemoved)
        XCTAssertEqual(s.pendingTurnEventCount, 0)
        XCTAssertEqual(s.route, .menu)
    }
}

// MARK: - PlayLayout (wide-canvas decision + close-button insets)

final class PlayLayoutTests: XCTestCase {
    func testWideCanvasesUseTwoColumns() {
        // iPhone Duo opened inner panel, iPad landscape (11" / 13"), iPad mini landscape.
        for size in [CGSize(width: 951, height: 669), CGSize(width: 1194, height: 834),
                     CGSize(width: 1366, height: 1024), CGSize(width: 1133, height: 744)] {
            XCTAssertTrue(PlayLayout.isWide(size), "\(size)")
        }
    }

    func testPhonesPortraitAndFoldedCoverStayStacked() {
        // iPhone portrait/landscape, iPad portrait, Duo folded cover, near-square split view.
        for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393),
                     CGSize(width: 834, height: 1194), CGSize(width: 466, height: 678),
                     CGSize(width: 700, height: 600)] {
            XCTAssertFalse(PlayLayout.isWide(size), "\(size)")
        }
    }

    func testCloseButtonInsetAndHUDClearance() {
        let phone = CGSize(width: 393, height: 852)
        let duo = CGSize(width: 951, height: 669)
        XCTAssertEqual(PlayLayout.closeLeading(phone), 12)
        XCTAssertGreaterThan(PlayLayout.closeLeading(duo), PlayLayout.closeLeading(phone))
        XCTAssertGreaterThan(PlayLayout.closeTop(duo), PlayLayout.closeTop(phone))
        for size in [phone, duo] {
            XCTAssertEqual(PlayLayout.hudLeading(size),
                           PlayLayout.closeLeading(size) + 32 + 12)
        }
    }
}
