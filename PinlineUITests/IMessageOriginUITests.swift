import XCTest

/// Matches arriving from an iMessage bubble (`pinline://match?payload=…`,
/// round-tripped through the production codec + DeepLink parser by the
/// fixture route).
final class IMessageOriginUITests: PinlineUITestCase {

    func testIMessageTurnEndsWithSendBackPrompt() {
        launch(route: "deeplink-imessage")
        waitForGameHUD()
        waitForLabel(text("hud.end"), "END 1/3")
        XCTAssertEqual(el("hud.score.p2").label, "Robin")
        XCTAssertTrue(el("hud.score.p1").isSelected)

        shootArrow()
        // One arrow = one iMessage turn → hand back to Messages.
        waitForLabel(waitFor(text("imessageReturn.title"), timeout: slow), "TURN COMPLETE")
        XCTAssertTrue(button("imessageReturn.open").label.contains("Open Messages"))

        // "Open Messages" hands off and leaves the match (UI-test mode
        // suppresses the actual jump to Messages so the app stays up).
        button("imessageReturn.open").tap()
        assertOnMenu()
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(text("imessageReturn.title").exists)
    }

    func testBlockedAnimalsChallengeOnUnsupportedGate() {
        launch(route: "deeplink-animals", age: .minor)
        let alert = waitFor(app.alerts["3D Animals match"], timeout: slow)
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "aren't available on this device")).firstMatch.exists)
        // Gate pinned ⇒ no verification offered.
        XCTAssertFalse(alert.buttons["Verify Age"].exists)
        alert.buttons["Not Now"].tap()
        waitForGone(alert)
        assertOnMenu()
    }

    func testBlockedAnimalsChallengeVerifyThenPlay() {
        launch(route: "deeplink-animals", ageRequester: "adult")
        let alert = waitFor(app.alerts["3D Animals match"], timeout: slow)
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "one-time 18+ age check")).firstMatch.exists)
        alert.buttons["Verify Age"].tap()
        waitForGone(alert)
        // Verified → the held match re-enters.
        waitForGameHUD()
        XCTAssertEqual(el("hud.score.p2").label, "Robin")
        XCTAssertFalse(el("hud.station").staticTexts["Olympic 10-ring"].exists)
    }

    /// Verify Age on the blocked-match alert, but the age check comes back
    /// without an adult answer: the app explains why in its own alert and
    /// stays on the menu — the held match is not entered.
    private func assertBlockedVerifyExplains(requester: String, message: String,
                                             file: StaticString = #filePath, line: UInt = #line) {
        launch(route: "deeplink-animals", ageRequester: requester)
        let blocked = waitFor(app.alerts["3D Animals match"], timeout: slow, file: file, line: line)
        blocked.buttons["Verify Age"].tap()
        waitForGone(blocked, file: file, line: line)

        let feedback = waitFor(app.alerts["Age Verification"], file: file, line: line)
        XCTAssertTrue(feedback.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", message)).firstMatch.exists,
                      "feedback alert: \(feedback.debugDescription)", file: file, line: line)
        feedback.buttons["OK"].tap()
        waitForGone(feedback, file: file, line: line)

        assertOnMenu(file: file, line: line)
        XCTAssertFalse(text("hud.end").exists, "held match must not start", file: file, line: line)
        XCTAssertFalse(button("menu.targetMode.animalsOnly").exists, "nothing unlocks", file: file, line: line)
    }

    func testBlockedAnimalsVerifyDeclinedExplainsItself() {
        assertBlockedVerifyExplains(requester: "declined", message: "chose not to share")
    }

    func testBlockedAnimalsVerifyMinorStaysLocked() {
        assertBlockedVerifyExplains(requester: "minor", message: "under 18")
    }
}
