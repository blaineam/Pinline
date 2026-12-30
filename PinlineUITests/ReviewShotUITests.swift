import XCTest

/// App Review screenshots of every purchase Pinline sells, taken on the real paywall with the local StoreKit configuration
/// (Pinline.storekit). Each one is opened with `-PaywallFocus <product id>`, so that purchase is the one selected, and the
/// attachment is named after the product id.
final class ReviewShotUITests: PinlineUITestCase {
    private let products = [
        "com.blainemiller.pinline.pack.finishes",
        "com.blainemiller.pinline.pack.vanes",
        "com.blainemiller.pinline.pack.ladder",
        "com.blainemiller.pinline.pack.crosswind",
        "com.blainemiller.pinline.pack.nightfall",
        "com.blainemiller.pinline.pack.trail",
        "com.blainemiller.pinline.suite.playerwon.monthly",
        "com.blainemiller.pinline.suite.playerwon.yearly",
        "com.blainemiller.pinline.suite.ultimate.monthly",
        "com.blainemiller.pinline.suite.ultimate.yearly",
        "com.blainemiller.pinline.suite.ultimate.lifetime",
    ]

    func testPurchaseReviewScreenshots() {
        for id in products {
            let app = launch(age: .adult, extraArgs: ["-PinlineUITestFree", "1", "-PaywallFocus", id])
            assertOnMenu()
            button("menu.packs").tap()
            let tile = app.descendants(matching: .any)["SuiteOffer.\(id)"]
            XCTAssertTrue(tile.waitForExistence(timeout: 40), "\(id) must be on the paywall, loaded from the StoreKit configuration")
            // The shared screen moves a bundle back to its yearly plan when offers update, so a plan is tapped, as a person would.
            if id.contains(".suite.") { tile.tap() }
            XCTAssertTrue(tile.isSelected, "\(id) must be the selected purchase")
            // App Review 3.1.2(c): what is billed, and whether it renews, stays beside the button.
            XCTAssertTrue(app.descendants(matching: .any)["SuiteRenewalLine"].exists, "\(id) has no terms line")
            Thread.sleep(forTimeInterval: 2) // the sheet and its pictures settle
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "review-\(id)"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }
}
