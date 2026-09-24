//
//  ScreenshotUITests.swift
//  PinlineScreenshotUITests
//
//  Drives the Messages app to display the Pinline iMessage extension. The
//  scene is chosen out-of-band: the capture script writes
//  `pinlineIMessageScreenshotMode` into the extension's defaults before each
//  run, and the extension renders that state on activation. The test then
//  HOLDS so the script can sample frames with `simctl io screenshot`
//  (reliable headless, unlike XCUIScreen attachments, which come back black).
//
//  iOS 27 navigation (same traps Ridgeshot's harness hit):
//  - The simulator ships two sample threads. Use +1 (888) 555-1212 (a
//    fictional 555 number, no PII); the other carries an unknown-sender
//    "Report Spam" banner, so never fall back to "first cell".
//  - The "+" (apps) button has no identifier and a LOCALIZED label ("add",
//    "Hinzufügen", …) — take the entry bar's first button instead.
//  - The apps menu scrolls; swipe a cell that is ON screen (a stale
//    off-screen frame once tapped Audio), then tap Pinline when visible.
//

import XCTest

final class ScreenshotUITests: XCTestCase {

    private let extensionID = "com.blainemiller.pinline.messages"
    private let demoThread = "+1 (888) 555-1212"

    func testCaptureIMessageScene() {
        continueAfterFailure = true
        let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
        messages.terminate()
        messages.launch()
        sleep(3)

        // A leftover New Message sheet (e.g. from an sms: URL) covers the list.
        let compose = messages.navigationBars["CKComposeChat"]
        if compose.exists { compose.buttons.element(boundBy: compose.buttons.count - 1).tap(); sleep(1) }

        // iPad shows the thread list in a sidebar; iPhone may reopen straight
        // into the last thread, where the list cell is absent — the entry bar
        // is then already on screen.
        let entryBar = messages.descendants(matching: .any).matching(identifier: "MessageEntryView").firstMatch
        let thread = messages.cells.matching(NSPredicate(format: "label BEGINSWITH %@", demoThread)).firstMatch
        if thread.waitForExistence(timeout: 10) {
            thread.tap()
            sleep(2)
        }
        XCTAssertTrue(entryBar.waitForExistence(timeout: 10), "demo thread \(demoThread) did not open")

        let appCell = messages.descendants(matching: .any).matching(NSPredicate(
            format: "identifier CONTAINS %@", extensionID)).firstMatch
        let plus = entryBar.buttons.firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "apps (+) button not found")
        plus.tap()
        XCTAssertTrue(appCell.waitForExistence(timeout: 20), "Pinline not listed in the Messages app menu")

        var scrolls = 0
        let screen = messages.windows.firstMatch.frame
        func onScreen() -> Bool {
            appCell.exists && screen.insetBy(dx: 0, dy: 40).contains(
                CGPoint(x: appCell.frame.midX, y: appCell.frame.midY))
        }
        while !onScreen() && scrolls < 5 {
            let visible = messages.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH 'com.apple.messages.MSMessageExtensionBalloonPlugin'"))
                .allElementsBoundByIndex.filter { $0.isHittable }
            guard let anchor = visible.dropFirst(visible.count / 2).first else { break }
            anchor.swipeUp(velocity: .slow)
            sleep(1)
            scrolls += 1
        }
        XCTAssertTrue(onScreen(), "Pinline menu cell never scrolled on screen")
        if onScreen() {
            appCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            // The capture script waits for this marker before sampling frames.
            print("PINLINE-OPENED")
        }

        // Hold while the capture script samples the fully rendered frame.
        sleep(12)
        if ProcessInfo.processInfo.environment["DUMP_HIERARCHY"] == "1" {
            print("HIERARCHY-AFTER\n\(messages.debugDescription)")
        }
        sleep(40)
    }
}
