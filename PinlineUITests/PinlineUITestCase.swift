import XCTest
import StoreKitTest

/// Shared launch + wait helpers for the functional UI suite.
///
/// Every launch passes `-UITestMode` (DEBUG-only deterministic mode — see
/// Pinline/UITestMode.swift): clean defaults, Game Center never contacted,
/// music off, UIKit animations disabled. English + en_US are pinned so the
/// few label assertions (and imperial units) are stable on any host.
class PinlineUITestCase: XCTestCase {

    /// The scheme's StoreKit configuration applies to Run only, so each UI test opens the local store itself.
    private var store: SKTestSession?

    private func openStore() {
        do {
            let session = try SKTestSession(configurationFileNamed: "Pinline")
            session.resetToDefaultState()
            session.disableDialogs = true
            session.clearTransactions()
            store = session
        } catch { XCTFail("the local store did not open: \(error)") }
    }

    var app: XCUIApplication!

    /// Generous ceiling for SceneKit range loads / arrow flights on a busy
    /// simulator. Waits return as soon as the condition holds.
    let slow: TimeInterval = 30
    let quick: TimeInterval = 10

    override func setUpWithError() throws {
        openStore()
        continueAfterFailure = false
        // Shared simulators may be left rotated by other suites; every
        // layout assertion here is portrait.
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    enum Age: String { case adult, minor }

    /// Launch the app in UI-test mode.
    /// - Parameters:
    ///   - route: `-UITestRoute` fixture (see GameSession.applyUITestRoute).
    ///   - tutorialSeen: false shows first-run coachmarks.
    ///   - age: pins the age gate via the existing `-pinlineAgeGateOverride`.
    ///   - ageRequester: stubs the Declared Age Range request
    ///     (`adult` / `declined` / `minor`) — mutually exclusive with `age`.
    @discardableResult
    func launch(route: String? = nil,
                tutorialSeen: Bool = true,
                age: Age? = nil,
                ageRequester: String? = nil,
                extraArgs: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var args = ["-UITestMode",
                    "-AppleLanguages", "(en)",
                    "-AppleLocale", "en_US",
                    "-UITestTutorialSeen", tutorialSeen ? "YES" : "NO"]
        if let route { args += ["-UITestRoute", route] }
        if let age { args += ["-pinlineAgeGateOverride", age.rawValue] }
        if let ageRequester { args += ["-UITestAgeRequester", ageRequester] }
        app.launchArguments = args + extraArgs
        app.launch()
        self.app = app
        return app
    }

    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    // MARK: - Element shortcuts

    func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    func button(_ id: String) -> XCUIElement {
        app.buttons[id]
    }

    func text(_ id: String) -> XCUIElement {
        app.staticTexts[id]
    }

    // MARK: - Waits (no sleep — predicate expectations only)
    //
    // Every wait checks the condition once immediately (a satisfied
    // condition costs one snapshot, not XCTest's 1 s polling interval)
    // before falling back to an expectation.

    private func wait(_ element: XCUIElement, _ predicate: NSPredicate, timeout: TimeInterval) -> Bool {
        if predicate.evaluate(with: element) { return true }
        let exp = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [exp], timeout: timeout) == .completed
    }

    @discardableResult
    func waitFor(_ element: XCUIElement, timeout: TimeInterval? = nil,
                 file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.exists {
            XCTAssertTrue(element.waitForExistence(timeout: timeout ?? quick),
                          "Timed out waiting for \(element)", file: file, line: line)
        }
        return element
    }

    func waitForGone(_ element: XCUIElement, timeout: TimeInterval? = nil,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(wait(element, NSPredicate(format: "exists == false"), timeout: timeout ?? quick),
                      "\(element) still present", file: file, line: line)
    }

    /// Wait until `element.label` equals `expected`.
    func waitForLabel(_ element: XCUIElement, _ expected: String, timeout: TimeInterval? = nil,
                      file: StaticString = #filePath, line: UInt = #line) {
        let ok = wait(element, NSPredicate(format: "exists == true AND label == %@", expected), timeout: timeout ?? quick)
        XCTAssertTrue(ok, "label of \(element.identifier) was '\(element.exists ? element.label : "<missing>")', expected '\(expected)'",
                      file: file, line: line)
    }

    /// Wait until `element.value` (as String) equals `expected`.
    func waitForValue(_ element: XCUIElement, _ expected: String, timeout: TimeInterval? = nil,
                      file: StaticString = #filePath, line: UInt = #line) {
        let ok = wait(element, NSPredicate(format: "exists == true AND value == %@", expected), timeout: timeout ?? quick)
        XCTAssertTrue(ok, "value of \(element.identifier) was '\(String(describing: element.exists ? element.value : nil))', expected '\(expected)'",
                      file: file, line: line)
    }

    /// Wait until `element` exists and is hittable (e.g. a list row that
    /// is still decelerating after a scroll).
    @discardableResult
    func waitForHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        wait(element, NSPredicate(format: "exists == true AND hittable == true"), timeout: timeout)
    }

    func waitForSelected(_ element: XCUIElement, _ selected: Bool = true, timeout: TimeInterval? = nil,
                         file: StaticString = #filePath, line: UInt = #line) {
        let ok = wait(element, NSPredicate(format: "exists == true AND isSelected == %@", NSNumber(value: selected)), timeout: timeout ?? quick)
        XCTAssertTrue(ok, "\(element.identifier) isSelected != \(selected)", file: file, line: line)
    }

    /// Tap the centre of an element's frame. For chips inside the masked
    /// horizontal ScrollView, where XCTest's "scroll to visible" hit-point
    /// computation fails ({-1,-1}) although the chip is fully on screen.
    func tapCentre(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    // MARK: - Flows

    /// Main menu is up (title + Solo button).
    func assertOnMenu(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(text("menu.title"), timeout: slow, file: file, line: line)
        waitFor(button("menu.solo"), file: file, line: line)
    }

    /// A match is on screen: the range finished loading and the HUD is up.
    func waitForGameHUD(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(text("hud.end"), timeout: slow, file: file, line: line)
        waitFor(text("hud.arrow"), file: file, line: line)
    }

    /// Tap-hold-release in the middle of the range: draw (0.3 s) to full
    /// draw, hold, lift. Any score is fine — fixtures are built so the
    /// transition under test happens whatever the arrow scores.
    ///
    /// A freshly mounted range can stall the main thread (first SceneKit
    /// frame) long enough that the bow never reaches full draw during the
    /// press — the app then correctly treats the lift as a cancelled draw
    /// and stays idle. The draw indicator tells the two apart: after a real
    /// shot it reads "Released" (the arrow is in flight for well over a
    /// second), after a cancelled draw it is back to the idle prompt — so
    /// retry, bounded.
    func shootArrow(file: StaticString = #filePath, line: UInt = #line) {
        let indicator = text("game.drawState")
        let centre = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        for _ in 0..<4 {
            waitFor(indicator, file: file, line: line)
            centre.press(forDuration: 1.4)
            if !indicator.exists || indicator.label != "Tap and hold to draw" { return }
        }
        XCTFail("bow never reached full draw in 4 presses", file: file, line: line)
    }

    /// Close the match via the corner X. Tapped at its centre: the score
    /// chip under it is its own accessibility element, which makes XCTest's
    /// computed hit point land on the X's corner — outside its circular hit
    /// shape, i.e. on the range (starting a draw instead of closing).
    func closeMatch() {
        tapCentre(waitFor(button("game.close")))
    }

    func openSettings() {
        waitFor(button("menu.settings")).tap()
        waitFor(button("settings.done"))
    }
}
