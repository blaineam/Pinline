import XCTest

/// End-of-end, end-of-match and results flows from seeded fixtures that
/// sit one arrow away from the transition under test.
final class FlowUITests: PinlineUITestCase {

    func testEndSummaryThenHandoffToNextEnd() {
        launch(route: "local-end-last-arrow")
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 1/3")
        waitForLabel(text("hud.arrow"), "Arrow 3/3")
        XCTAssertTrue(el("hud.score.p2").isSelected)

        shootArrow()
        waitForLabel(waitFor(text("endSummary.title"), timeout: slow), "End 1 complete")
        button("endSummary.next").tap()
        waitForGone(text("endSummary.title"))
        // Local match: the end summary is followed by the pass screen.
        waitForLabel(waitFor(text("handoff.player")), "You")
        button("handoff.ready").tap()
        waitForGone(text("handoff.title"))
        waitForLabel(text("hud.end"), "END 2/3")
        waitForLabel(text("hud.arrow"), "Arrow 1/3")
        waitForSelected(el("hud.score.p1"))
    }

    func testLastArrowFinishesMatchThenRematch() {
        launch(route: "local-match-last-arrow")
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 3/3")
        XCTAssertEqual(el("hud.score.p1").value as? String, "17")

        shootArrow()
        let headline = waitFor(text("results.headline"), timeout: slow)
        XCTAssertEqual(headline.label, "You won!")
        let p1 = el("results.score.p1")
        XCTAssertEqual(p1.value as? String, "17")
        XCTAssertTrue(p1.label.contains("WINNER"), p1.label)
        XCTAssertFalse(el("results.score.p2").label.contains("WINNER"))
        for end in 0..<3 { XCTAssertTrue(el("results.endRow.\(end)").exists, "end row \(end)") }
        XCTAssertTrue(el("results.legend").exists)
        XCTAssertTrue(button("results.rematch").label.contains("Rematch"))

        button("results.rematch").tap()
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 1/3")
        waitForLabel(text("hud.arrow"), "Arrow 1/3")
        XCTAssertEqual(el("hud.score.p1").value as? String, "0")
        XCTAssertEqual(el("hud.score.p2").value as? String, "0")
    }

    func testResultsScreenAndMainMenu() {
        launch(route: "results")
        let headline = waitFor(text("results.headline"), timeout: slow)
        XCTAssertEqual(headline.label, "You won!")
        XCTAssertEqual(el("results.score.p1").value as? String, "30")
        XCTAssertEqual(el("results.score.p2").value as? String, "22")
        XCTAssertTrue(el("results.score.p1").label.contains("WINNER"))
        // Classic: one row per end (6), labelled End 1…6.
        for end in 0..<6 {
            let row = el("results.endRow.\(end)")
            XCTAssertTrue(row.exists, "end row \(end)")
            XCTAssertTrue(row.label.hasPrefix("End \(end + 1)"), row.label)
        }
        XCTAssertTrue(el("results.legend").staticTexts["SCORING"].exists)

        button("results.mainMenu").tap()
        assertOnMenu()
    }

    func testSoloLastArrowSetsPersonalBest() {
        launch(route: "solo-last-arrow")
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 3/3")
        waitForLabel(text("hud.arrow"), "Arrow 3/3")

        shootArrow()
        waitForLabel(waitFor(text("results.headline"), timeout: slow), "Round complete!")
        // First solo round on a clean install is always a personal best.
        waitFor(text("results.newBest"))
        XCTAssertFalse(text("results.soloBest").exists)
        XCTAssertFalse(el("results.score.p2").exists)
        // Signed out: no Game Center leaderboard shortcut.
        XCTAssertFalse(app.buttons["View Leaderboard"].exists)

        let again = button("results.rematch")
        XCTAssertTrue(again.label.contains("Shoot again"), again.label)
        again.tap()
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 1/3")
        waitForLabel(text("hud.arrow"), "Arrow 1/3")
    }

    func testSoloResultsShowsStoredPersonalBest() {
        launch(route: "results-solo")
        waitForLabel(waitFor(text("results.headline"), timeout: slow), "Round complete!")
        XCTAssertEqual(el("results.score.p1").value as? String, "18")
        waitForLabel(text("results.soloBest"), "Personal best: 25")
        XCTAssertFalse(text("results.newBest").exists)
    }
}
