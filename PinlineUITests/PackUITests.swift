import XCTest

/// Optional packs: the free app shows locked ranges and gear that open the
/// pack sheet (never blocking play); hermetic mode runs unlocked. The App
/// Store is not reachable in UI-test mode, so purchases themselves are
/// covered by the PackStore unit tests.
final class PackUITests: PinlineUITestCase {

    private let free = ["-PinlineUITestFree", "1"]

    func testLockedRangeOpensThePackSheetWithTheOptionalNote() {
        launch(extraArgs: free)
        assertOnMenu()
        waitFor(button("menu.range.random"))
        button("menu.range.ladder").tap()
        waitFor(text("PackTitle"))
        let note = text("PackSupportNote")
        XCTAssertTrue(waitFor(note).label.contains("completely optional"))
        XCTAssertTrue(el("PackRestoreButton").exists)
        XCTAssertTrue(el("PackFreePickBanner").exists, "the one free pick is offered")
        XCTAssertTrue(el("PackRow.vanes").exists && el("PackRow.ladder").exists)
        button("PackDoneButton").tap()
        assertOnMenu()
    }

    func testLockedRangeNeverStopsAFreeRound() {
        launch(extraArgs: free)
        assertOnMenu()
        button("menu.solo").tap()
        waitForGameHUD()
    }

    func testPacksButtonOpensTheSheet() {
        launch(extraArgs: free)
        assertOnMenu()
        button("menu.packs").tap()
        waitFor(text("PackTitle"))
    }

    func testAnimalRangeIsHiddenUntilAdultVerified() {
        launch(age: .minor, extraArgs: free)
        assertOnMenu()
        waitFor(button("menu.range.ladder"))
        XCTAssertFalse(button("menu.range.trail").exists)
        app.terminate()
        launch(age: .adult, extraArgs: free)
        assertOnMenu()
        waitFor(button("menu.range.trail"))
    }

    func testLockedVaneAndFinishOpenThePackSheet() {
        launch(extraArgs: free)
        assertOnMenu()
        openSettings()
        waitFor(button("settings.packs"))
        button("settings.fletching").tap()
        let teal = button("fletching.option.teal")
        var swipes = 0
        while !teal.isHittable && swipes < 6 { app.swipeUp(); swipes += 1 }
        waitFor(teal).tap()
        waitFor(text("PackTitle"))
        button("PackDoneButton").tap()
    }

    func testHermeticModeRunsUnlockedAndPlaysARange() {
        launch()
        assertOnMenu()
        button("menu.range.ladder").tap()
        XCTAssertFalse(text("PackTitle").waitForExistence(timeout: 2))
        waitForSelected(button("menu.range.ladder"))
        button("menu.solo").tap()
        waitForGameHUD()
    }
}
