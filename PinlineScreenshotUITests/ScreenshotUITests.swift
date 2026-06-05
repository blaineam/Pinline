//
//  ScreenshotUITests.swift
//  PinlineScreenshotUITests
//
//  Drives the Messages app to display the Pinline iMessage extension and
//  captures a full-screen screenshot of the selected scene (chosen out-of-band
//  by the `pinlineIMessageScreenshotMode` default, set by the capture script).
//
//  Navigation: open the demo conversation → tap the "+" composer button → pick
//  "Pinline" from the labelled apps menu (scrolling if needed). The extension
//  reads the screenshot mode on activation and renders the scene.
//

import XCTest

final class ScreenshotUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func tap(_ app: XCUIApplication, _ fx: CGFloat, _ fy: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: fx, dy: fy)).tap()
    }

    func testCaptureIMessageScene() {
        let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
        messages.launch()
        sleep(2)

        // Open the first existing conversation (the demo thread).
        let cell = messages.cells.firstMatch
        if cell.waitForExistence(timeout: 10) { cell.tap() }
        sleep(2)

        // The Pinline app cell has a stable identifier containing its bundle id
        // (far more reliable than the ambiguous "Pinline" label). Open the
        // composer "+" menu and wait for it; re-tap "+" a couple times if needed.
        let pinCell = messages.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier CONTAINS %@", "com.blainemiller.pinline.messages"))
            .firstMatch
        var attempts = 0
        while !pinCell.exists && attempts < 4 {
            tap(messages, 0.08, 0.95)   // "+" composer button (bottom-left)
            _ = pinCell.waitForExistence(timeout: 5)
            attempts += 1
        }
        if pinCell.exists {
            pinCell.tap()
        } else {
            messages.swipeUp(); sleep(1)
            messages.descendants(matching: .any)["Pinline"].firstMatch.tap()
        }

        // Let the extension activate, read the screenshot mode, and render or
        // insert its bubble.
        sleep(5)
        snap("imessage")   // attachment fallback (often black when headless)
        // HOLD so the capture script can grab the fully-expanded frame headlessly
        // via `simctl io screenshot` (reliable, unlike XCUIScreen when headless).
        sleep(30)
    }
}
