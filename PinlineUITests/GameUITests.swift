import XCTest

/// In-match screen: HUD, closing, shooting, pass-and-play handoff,
/// tutorial coachmarks, and the seeded screenshot fixtures.
final class GameUITests: PinlineUITestCase {

    func testSoloGameHUD() {
        launch()
        assertOnMenu()
        button("menu.solo").tap()
        waitForGameHUD()
        // The loading splash gave way to the fully built range.
        XCTAssertFalse(text("game.loading").exists, "loading splash still up under the HUD")
        // Classic = 6 ends × 5 arrows.
        waitForLabel(text("hud.end"), "END 1/6")
        waitForLabel(text("hud.arrow"), "Arrow 1/5")
        let you = waitFor(el("hud.score.p1"))
        XCTAssertEqual(you.label, "You")
        XCTAssertEqual(you.value as? String, "0")
        XCTAssertTrue(you.isSelected, "solo shooter should be the active chip")
        XCTAssertTrue(waitFor(el("hud.station")).staticTexts["Olympic 10-ring"].exists)
        let distance = text("hud.station.distance")
        XCTAssertNotNil(distance.label.range(of: #"^\d+ yd$"#, options: .regularExpression), distance.label)
        XCTAssertNotNil(text("hud.wind.speed").label.range(of: #"^\d+\.\d$"#, options: .regularExpression))
        XCTAssertEqual(text("hud.wind.unit").label, "mph")
        XCTAssertTrue(button("game.close").exists)
    }

    func testCloseReturnsToMenu() {
        launch()
        assertOnMenu()
        button("menu.passAndPlay").tap()
        waitForGameHUD()
        closeMatch()
        assertOnMenu()
        XCTAssertFalse(text("hud.end").exists)
    }

    func testShootArrowAdvancesSoloRound() {
        launch()
        assertOnMenu()
        button("menu.format.quickfire").tap()
        button("menu.solo").tap()
        waitForGameHUD()
        waitForLabel(text("hud.arrow"), "Arrow 1/3")
        shootArrow()
        // Arrow flies, lands, scores; the round moves to arrow 2.
        waitForLabel(text("hud.arrow"), "Arrow 2/3", timeout: slow)
        waitForLabel(text("hud.end"), "END 1/3")
        let score = Int(el("hud.score.p1").value as? String ?? "") ?? -1
        XCTAssertTrue((0...11).contains(score), "score after one arrow: \(score)")
    }

    func testPassAndPlayHandoffAfterArrow() {
        launch()
        assertOnMenu()
        button("menu.passAndPlay").tap()
        waitForGameHUD()
        XCTAssertEqual(waitFor(el("hud.score.p2")).label, "Challenger")
        XCTAssertTrue(el("hud.score.p1").isSelected)
        XCTAssertFalse(el("hud.score.p2").isSelected)

        shootArrow()
        // The landed arrow's score pops up: MISS, X (11) or the ring value.
        let popup = waitFor(text("game.scorePopup"), timeout: slow)
        let shown = popup.label
        let popupScore = shown == "X" ? 11 : shown == "MISS" ? 0 : Int(shown)
        XCTAssertNotNil(popupScore, "score popup label: \(shown)")
        waitFor(text("handoff.title"), timeout: slow)
        XCTAssertEqual(text("handoff.player").label, "Challenger")
        button("handoff.ready").tap()
        waitForGone(text("handoff.title"))
        // The popup's score is exactly what the arrow added to the HUD total.
        waitForValue(el("hud.score.p1"), "\(popupScore ?? -1)")
        // Challenger is up on the same arrow index.
        waitForSelected(el("hud.score.p2"))
        XCTAssertFalse(el("hud.score.p1").isSelected)
        waitForLabel(text("hud.arrow"), "Arrow 1/5")
    }

    func testTutorialStepsAndSkip() {
        launch(tutorialSeen: false)
        assertOnMenu()
        button("menu.solo").tap()
        let title = waitFor(text("tutorial.title"), timeout: slow)
        waitForLabel(title, "Welcome to Pinline")
        XCTAssertEqual(button("tutorial.next").label, "Let's go")
        button("tutorial.next").tap()
        waitForLabel(title, "Tap and hold to draw")
        XCTAssertEqual(button("tutorial.next").label, "Continue")
        button("tutorial.next").tap()
        waitForLabel(title, "The sight zooms in")
        button("tutorial.skip").tap()
        waitForGone(title)
        // Skipping completes the tutorial for this install.
        closeMatch()
        assertOnMenu()
        XCTAssertTrue(waitFor(text("menu.footer")).label.contains("iMessage"))
        button("menu.solo").tap()
        waitForGameHUD()
        XCTAssertFalse(text("tutorial.title").exists)
    }

    func testOlympicFixtureHUD() {
        launch(route: "game-olympic")
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 3/6")
        waitForLabel(text("hud.arrow"), "Arrow 1/5")
        XCTAssertEqual(el("hud.score.p1").value as? String, "25")
        XCTAssertEqual(el("hud.score.p2").value as? String, "22")
        XCTAssertTrue(el("hud.station").staticTexts["Olympic 10-ring"].exists)
    }

    func testAnimalsFixtureHUD() {
        launch(route: "game-animals", age: .adult)
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 3/6")
        XCTAssertEqual(el("hud.score.p1").value as? String, "16")
        XCTAssertEqual(el("hud.score.p2").value as? String, "12")
        let station = waitFor(el("hud.station"))
        XCTAssertTrue(station.staticTexts["Wild Boar"].exists, "seed 54 station: \(station.debugDescription)")
        XCTAssertTrue(station.staticTexts["Forest Clearing"].exists)
    }
}
