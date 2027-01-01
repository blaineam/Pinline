import XCTest

/// Optional packs: the free app shows locked ranges and gear that open the
/// pack sheet (never blocking play); hermetic mode runs unlocked. The App
/// Store is not reachable in UI-test mode, so purchases themselves are
/// covered by the PackStore unit tests.
final class PackUITests: PinlineUITestCase {

    private let free = ["-PinlineUITestFree", "1"]

    private func pack(_ name: String) -> String { "com.blainemiller.pinline.pack.\(name)" }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    /// Scrolls the paywall until the element sits clear of the buy panel.
    private func reveal(_ e: XCUIElement) {
        // Drag inside the sheet: on iPad a swipe on the whole app can miss the form sheet.
        let page = app.scrollViews["SuiteShowcasePage"].firstMatch
        for _ in 0..<14 {
            if e.exists && e.isHittable && !underPanel(e) { return }
            guard page.exists else { app.swipeUp(velocity: .slow); continue }
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                .press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    /// `isHittable` is also true for a card behind the buy panel, where a tap lands on a buy button.
    private func underPanel(_ e: XCUIElement) -> Bool {
        let panel = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'SuiteOffer.' OR identifier == 'SuiteShowcaseBuy'"))
            .allElementsBoundByIndex.map(\.frame)
        guard let top = panel.map(\.minY).min(), let left = panel.map(\.minX).min() else { return false }
        return e.frame.midX >= left && e.frame.midY >= top - 24
    }

    func testLockedRangeOpensThePackSheetWithTheOptionalNote() {
        launch(extraArgs: free)
        assertOnMenu()
        waitFor(button("menu.range.random"))
        button("menu.range.ladder").tap()
        waitFor(any("SuiteShowcaseHeadline"))
        XCTAssertTrue(waitFor(any("SuiteOffer.\(pack("ladder"))")).isSelected, "the tapped range is the one offered")
        XCTAssertTrue(any("SuiteShowcaseRestore").exists)
        XCTAssertTrue(any("SuiteShowcaseFreePick").exists, "the one free pick is offered")
        XCTAssertTrue(any("SuiteShowcaseTerms").exists && any("SuiteShowcasePrivacy").exists)
        reveal(any("SuitePack.\(pack("vanes"))"))
        XCTAssertTrue(any("SuitePack.\(pack("vanes"))").exists)
        reveal(any("SuiteSupportNote"))
        XCTAssertTrue(waitFor(any("SuiteSupportNote")).label.contains("completely optional"))
        button("SuiteShowcaseClose").tap()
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
        waitFor(any("SuiteShowcaseHeadline"))
        reveal(any("SuiteBundle.ultimate"))
        XCTAssertTrue(any("SuiteBundle.playerwon").exists && any("SuiteBundle.ultimate").exists, "both bundles are offered")
    }

    func testAnimalRangeIsHiddenUntilAdultVerified() {
        launch(age: .minor, extraArgs: free)
        assertOnMenu()
        waitFor(button("menu.range.ladder"))
        XCTAssertFalse(button("menu.range.trail").exists)
        button("menu.packs").tap()
        waitFor(any("SuiteShowcaseHeadline"))
        reveal(any("SuiteSupportNote"))
        XCTAssertFalse(any("SuitePack.\(pack("trail"))").exists, "the animal range is not sold to a minor")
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
        waitFor(any("SuiteShowcaseHeadline"))
        XCTAssertTrue(waitFor(any("SuiteOffer.\(pack("vanes"))")).isSelected, "the tapped gear is the one offered")
        button("SuiteShowcaseClose").tap()
    }

    func testHermeticModeRunsUnlockedAndPlaysARange() {
        launch()
        assertOnMenu()
        button("menu.range.ladder").tap()
        XCTAssertFalse(any("SuiteShowcaseHeadline").waitForExistence(timeout: 2))
        waitForSelected(button("menu.range.ladder"))
        button("menu.solo").tap()
        waitForGameHUD()
    }
}
