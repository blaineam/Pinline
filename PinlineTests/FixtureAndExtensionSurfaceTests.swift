import XCTest
import SwiftUI
import SceneKit
import PinlineCore
@testable import Pinline

/// Code the functional UI suite can't reach (or relies on without
/// checking): the iMessage screenshot stub's synthetic matches, the
/// in-bubble game view (only ever hosted by Messages), the haptics and
/// audio toggles, and the DEBUG `-UITestRoute` fixtures the UI suite
/// assumes sit exactly one arrow away from their transition.
@MainActor
final class FixtureAndExtensionSurfaceTests: AgeGateIsolatedTestCase {

    private var standard: StandardDefaultsSnapshot!
    private var stats: ScratchDefaults!
    private var originalStats: UserDefaults!

    private static let standardKeys: [String] = {
        var keys = [IMessageScreenshotStub.defaultsKey, "pinline.haptics",
                    "pinline.preferredTargetMode", "pinline.tutorialSeen", "pinline.fletchingColor"]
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

    // MARK: - iMessage screenshot stub

    func testScreenshotModeIsReadFromDefaultsAndOffByDefault() {
        XCTAssertNil(IMessageScreenshotStub.current, "no key ⇒ production behaviour")
        UserDefaults.standard.set("", forKey: IMessageScreenshotStub.defaultsKey)
        XCTAssertNil(IMessageScreenshotStub.current)
        UserDefaults.standard.set("not-a-mode", forKey: IMessageScreenshotStub.defaultsKey)
        XCTAssertNil(IMessageScreenshotStub.current)
        for mode in [IMessageScreenshotStub.Mode.landingTakeTurn, .expandedGameplay, .inProgressBubble, .gameOverBubble] {
            UserDefaults.standard.set(mode.rawValue, forKey: IMessageScreenshotStub.defaultsKey)
            XCTAssertEqual(IMessageScreenshotStub.current, mode)
        }
    }

    func testSyntheticInProgressMatchIsTheRecipientsTurnMidMatch() throws {
        let m = IMessageScreenshotStub.syntheticInProgressMatch()
        XCTAssertEqual(m.format, .classic)
        XCTAssertEqual(m.outcome, .inProgress)
        XCTAssertEqual(m.score(for: .one), 21)
        XCTAssertEqual(m.score(for: .two), 13)
        XCTAssertEqual(m.currentShooter, .two, "the recipient is up")
        XCTAssertEqual(m.endIndex, 3)
        XCTAssertEqual(m.arrowIndex, 0)
        XCTAssertNotNil(MatchEngine.currentStation(for: m), "the landing CTA needs a station to shoot")
        // Survives the bubble's URL payload round trip.
        let decoded = try XCTUnwrap(MatchPayloadCodec.decode(MatchPayloadCodec.encode(m)))
        XCTAssertEqual(decoded.score(for: .one), 21)
        XCTAssertEqual(decoded.score(for: .two), 13)
        XCTAssertEqual(decoded.currentShooter, .two)
        XCTAssertEqual(decoded.rangeSeed, m.rangeSeed)
    }

    func testSyntheticGameOverMatchIsAFullClassicWinForYou() throws {
        let m = IMessageScreenshotStub.syntheticGameOverMatch()
        XCTAssertEqual(m.outcome, .player1Won)
        XCTAssertEqual(m.score(for: .one), 35)
        XCTAssertEqual(m.score(for: .two), 23)
        XCTAssertEqual(m.shotsTaken(by: .one), m.totalArrowsPerPlayer)
        XCTAssertEqual(m.shotsTaken(by: .two), m.totalArrowsPerPlayer)
        // Every stub shot is filed under the right end/arrow.
        for (i, shot) in (m.shotsByPlayer[.one] ?? []).enumerated() {
            XCTAssertEqual(shot.endIndex, i / 5)
            XCTAssertEqual(shot.arrowIndex, i % 5)
        }
        let decoded = try XCTUnwrap(MatchPayloadCodec.decode(MatchPayloadCodec.encode(m)))
        XCTAssertEqual(decoded.outcome, .player1Won)
        XCTAssertEqual(decoded.score(for: .one), 35)
    }

    // MARK: - In-bubble game view

    private func host(_ view: some View) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 640))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private func firstSCNView(in view: UIView) -> SCNView? {
        if let scn = view as? SCNView { return scn }
        for sub in view.subviews { if let found = firstSCNView(in: sub) { return found } }
        return nil
    }

    func testInMessageGameViewAbortsAnExhaustedMatch() {
        let exhausted = Fixtures.fullyPlayed(.quickfire)
        XCTAssertNil(MatchEngine.currentStation(for: exhausted))
        let aborted = expectation(description: "onAbort")
        let window = host(InMessageGameView(
            match: exhausted, localSlot: .one,
            onTurnComplete: { _ in XCTFail("an exhausted match has no turn to take") },
            onAbort: { aborted.fulfill() }))
        wait(for: [aborted], timeout: 10)
        window.isHidden = true
    }

    func testInMessageGameViewBuildsTheRangeForThePendingTurn() {
        let match = IMessageScreenshotStub.syntheticInProgressMatch()
        var aborted = false
        let window = host(InMessageGameView(
            match: match, localSlot: .two,
            onTurnComplete: { _ in XCTFail("no arrow was shot") },
            onAbort: { aborted = true }))
        let root = window.rootViewController!.view!
        let mounted = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                root.layoutIfNeeded()
                return self.firstSCNView(in: root)?.scene != nil
            }, object: nil)
        wait(for: [mounted], timeout: 30)
        XCTAssertFalse(aborted, "a playable turn must not abort")
        // Dismantling releases the scene (off-main) without touching the match.
        window.rootViewController = nil
        window.isHidden = true
        XCTAssertFalse(aborted)
    }

    // MARK: - Haptics

    func testHapticsPreferenceDefaultsOnAndPersists() {
        let first = HapticsManager()
        XCTAssertTrue(first.enabled, "haptics default on")
        first.enabled = false
        XCTAssertEqual(UserDefaults.standard.object(forKey: "pinline.haptics") as? Bool, false)
        let second = HapticsManager()
        XCTAssertFalse(second.enabled, "choice survives a relaunch")
        // Every cue is safe to fire either way (gated generators no-op).
        for manager in [second, first] {
            manager.drawStarted(); manager.fullDrawReached(); manager.overdrawWarning()
            manager.arrowReleased(); manager.uiTick(); manager.uiSelect()
            for score in [0, 5, 10, 11] { manager.arrowLanded(score: score) }
        }
        second.enabled = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: "pinline.haptics") as? Bool, true)
    }

    // MARK: - Audio

    func testAudioToggles() {
        let audio = AudioManager()
        XCTAssertTrue(audio.musicEnabled)
        XCTAssertTrue(audio.sfxEnabled)
        audio.sfxEnabled = false
        // Muted SFX: every cue returns before touching the engine.
        audio.playRelease()
        for score in [0, 6, 11] { audio.playImpact(score: score) }
        audio.musicEnabled = false
        audio.startAmbient()      // gated: music off
        audio.stopAmbient()
        audio.stopAmbient()       // idempotent
        XCTAssertFalse(audio.musicEnabled)
        XCTAssertFalse(audio.sfxEnabled)
    }

    // MARK: - UI-test fixture routes

    private func session(adult: Bool) -> GameSession {
        AgeGateStore.saveStatus(adult ? .adultVerified : .notAdult)
        return GameSession(ageGate: AgeGateService(requester: MockAgeRangeRequester()))
    }

    private func routedMatch(_ name: String, adult: Bool = false,
                             file: StaticString = #filePath, line: UInt = #line) -> (GameSession, Match?) {
        let s = session(adult: adult)
        s.applyUITestRoute(name)
        switch s.route {
        case .game(let m), .results(let m): return (s, m)
        default: return (s, nil)
        }
    }

    private func shot(_ score: Int, for match: Match) -> Shot {
        Fixtures.shot(score, target: MatchEngine.currentStation(for: match)?.target ?? .olympic)
    }

    func testSoloLastArrowFixtureEndsTheRoundOnAnyScore() throws {
        let (s, routed) = routedMatch("solo-last-arrow")
        let m = try XCTUnwrap(routed)
        guard case .game = s.route else { return XCTFail("expected a game route") }
        XCTAssertTrue(m.isSolo)
        XCTAssertEqual(m.format, .quickfire)
        XCTAssertEqual(m.shotsTaken(by: .one), m.totalArrowsPerPlayer - 1)
        for score in [0, 11] {
            XCTAssertTrue(MatchEngine.recordShot(shot(score, for: m), in: m).isComplete, "score \(score)")
        }
    }

    func testLocalEndLastArrowFixtureClosesEndOneOnly() throws {
        let m = try XCTUnwrap(routedMatch("local-end-last-arrow").1)
        XCTAssertEqual(m.currentShooter, .two)
        XCTAssertEqual(m.endIndex, 0)
        for score in [0, 11] {
            let after = MatchEngine.recordShot(shot(score, for: m), in: m)
            XCTAssertFalse(after.isComplete, "score \(score)")
            XCTAssertEqual(after.endIndex, 1, "score \(score)")
            XCTAssertEqual(after.currentShooter, .one)
        }
    }

    func testLocalMatchLastArrowFixtureAlwaysEndsWithPlayerOneWinning() throws {
        let m = try XCTUnwrap(routedMatch("local-match-last-arrow").1)
        XCTAssertEqual(m.score(for: .one), 17)
        XCTAssertEqual(m.score(for: .two), 0)
        for score in 0...11 {
            let after = MatchEngine.recordShot(shot(score, for: m), in: m)
            XCTAssertTrue(after.isComplete, "score \(score)")
            XCTAssertEqual(after.outcome, .player1Won, "score \(score)")
        }
    }

    func testResultFixtures() throws {
        let (solo, soloMatch) = routedMatch("results-solo")
        guard case .results = solo.route else { return XCTFail("expected results") }
        XCTAssertEqual(soloMatch?.score(for: .one), 18)
        XCTAssertEqual(solo.lastSoloResult, GameSession.SoloResult(score: 18, best: 25, isNewBest: false))

        let (versus, versusMatch) = routedMatch("results")
        guard case .results = versus.route else { return XCTFail("expected results") }
        XCTAssertEqual(versusMatch?.outcome, .player1Won)
        XCTAssertGreaterThan(versusMatch?.score(for: .one) ?? 0, versusMatch?.score(for: .two) ?? 0)
    }

    func testOnlineFixtures() throws {
        let (waiting, w) = routedMatch("game-waiting")
        XCTAssertEqual(waiting.matchOrigin, .gameCenter)
        XCTAssertEqual(w?.currentShooter, .two, "remote opponent is up ⇒ waiting overlay")
        XCTAssertTrue(waiting.isScreenshotMode, "no opponent replay in the waiting fixture")

        let (replay, r) = routedMatch("game-replay")
        XCTAssertEqual(replay.matchOrigin, .gameCenter)
        XCTAssertFalse(replay.isScreenshotMode, "the replay fixture must allow the replay")
        XCTAssertEqual(r?.player(at: .two).id, replay.localPlayer.id, "local player is slot 2")
        XCTAssertEqual(r?.shotsByPlayer[.one]?.last?.score, 7)
    }

    func testDeepLinkFixturesGoThroughTheAgeGate() throws {
        let (imessage, m) = routedMatch("deeplink-imessage")
        XCTAssertEqual(imessage.matchOrigin, .iMessage)
        XCTAssertEqual(m?.targetMode, .olympic)

        let (blocked, none) = routedMatch("deeplink-animals", adult: false)
        XCTAssertNil(none)
        XCTAssertEqual(blocked.route, .menu)
        XCTAssertEqual(blocked.blockedAnimalMatch?.match.targetMode, .animalsOnly)

        let (allowed, animals) = routedMatch("deeplink-animals", adult: true)
        XCTAssertNil(allowed.blockedAnimalMatch)
        XCTAssertEqual(animals?.targetMode, .animalsOnly)
        XCTAssertEqual(allowed.matchOrigin, .iMessage)
    }

    func testUnknownFixtureFallsBackToTheMenu() {
        let s = session(adult: false)
        s.applyUITestRoute("no-such-route")
        XCTAssertEqual(s.route, .menu)
    }
}
