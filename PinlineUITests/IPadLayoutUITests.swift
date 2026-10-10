import XCTest

/// iPad-only layout checks: regular-width screens read as a centred column
/// rather than stretching edge to edge. Skipped on iPhone.
final class IPadLayoutUITests: PinlineUITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad layout checks")
    }

    /// Menu column, then the Settings sheet over it, from one launch.
    func testMenuIsACentredColumnAndSettingsAFormSheet() {
        launch()
        assertOnMenu()
        let window = app.windows.firstMatch.frame
        let solo = button("menu.solo").frame
        XCTAssertLessThanOrEqual(solo.width, 481, "menu buttons should cap at the 480 pt column")
        XCTAssertLessThan(solo.width, window.width * 0.75)
        XCTAssertEqual(solo.midX, window.midX, accuracy: 2, "column should be centred")

        openSettings()
        let bar = app.navigationBars["Settings"].frame
        XCTAssertLessThan(bar.width, app.windows.firstMatch.frame.width, "settings should not be full width on iPad")
    }

    func testResultsAreACentredColumn() {
        launch(route: "results")
        let rematch = waitFor(button("results.rematch"), timeout: slow).frame
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(rematch.width, 561)
        XCTAssertEqual(rematch.midX, window.midX, accuracy: 2)
    }
}
