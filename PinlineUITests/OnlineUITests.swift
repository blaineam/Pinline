import XCTest

/// Game Center surfaces in their deterministic signed-out states, plus the
/// online-match overlays reached through seeded fixtures. (The GK
/// matchmaker / leaderboard view controllers need a real Game Center
/// account and are out of scope.)
final class OnlineUITests: PinlineUITestCase {

    /// Lobby, then leaderboard, from one launch (both read-only, both
    /// return to the menu).
    func testOnlineLobbyAndLeaderboardSignedOut() {
        launch()
        assertOnMenu()
        button("menu.online").tap()
        waitForLabel(waitFor(text("lobby.signIn"), timeout: slow), "Sign in to Game Center")
        let back = button("lobby.back")
        XCTAssertEqual(back.label, "Back to Menu")
        back.tap()
        assertOnMenu()

        button("menu.leaderboard").tap()
        waitForLabel(waitFor(text("leaderboard.signIn"), timeout: slow), "Sign in to Game Center")
        let retry = button("leaderboard.retry")
        XCTAssertEqual(retry.label, "Try again")
        retry.tap()
        // UI-test mode never reaches Game Center: still signed out, retry
        // re-enabled.
        waitForLabel(waitFor(button("leaderboard.retry")), "Try again")
        XCTAssertTrue(text("leaderboard.signIn").exists)
        button("leaderboard.back").tap()
        assertOnMenu()
    }

    func testWaitingForOpponentOverlay() {
        launch(route: "game-waiting")
        waitForLabel(waitFor(text("waiting.title"), timeout: slow), "WAITING FOR OPPONENT")
        XCTAssertEqual(text("waiting.opponent").label, "Robin")
        button("waiting.backToMenu").tap()
        assertOnMenu()
    }

    func testOpponentReplayBannerThenLocalTurn() {
        launch(route: "game-replay")
        let banner = waitFor(text("replayBanner.title"), timeout: slow)
        XCTAssertEqual(banner.label, "REPLAY — ROBIN'S LAST SHOT")
        // The cinematic finishes on its own and hands the bow back.
        waitForGone(banner, timeout: slow)
        waitForGameHUD()
        XCTAssertTrue(el("hud.score.p2").isSelected, "local player (slot 2) should be up")
        XCTAssertEqual(el("hud.score.p1").value as? String, "7")
    }
}
