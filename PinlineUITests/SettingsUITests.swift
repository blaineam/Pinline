import XCTest

/// Settings sheet: units, fletching, sound/feel toggles, replay tutorial,
/// and the age-verification row (driven by a stubbed Declared Age Range
/// requester — the real system sheet can't be automated).
final class SettingsUITests: PinlineUITestCase {

    /// Bring a Settings row on screen: expand the medium-detent sheet to
    /// large first, then nudge the form in whichever direction the row
    /// lies, in short drags so it can't be scrolled past (bounded).
    private func reveal(_ element: XCUIElement) {
        if element.exists && element.isHittable { return }
        let bar = app.navigationBars["Settings"]
        if bar.exists {
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        }
        let window = app.windows.firstMatch.frame
        var attempts = 0
        while !(element.exists && element.isHittable) && attempts < 8 {
            let below = !element.exists || element.frame.midY > window.midY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: below ? 0.7 : 0.4))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: below ? 0.45 : 0.65))
            start.press(forDuration: 0.05, thenDragTo: end)
            attempts += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) never became hittable")
    }

    private var unitsControl: XCUIElement { app.segmentedControls["settings.units"] }

    func testOpenAndDismissSettings() {
        launch()
        assertOnMenu()
        openSettings()
        XCTAssertTrue(app.navigationBars["Settings"].exists)
        XCTAssertTrue(waitFor(unitsControl).exists)
        button("settings.done").tap()
        waitForGone(button("settings.done"))
        assertOnMenu()
    }

    func testUnitsChoiceAppliesToHUDAndPersists() {
        launch()
        assertOnMenu()
        openSettings()
        // en_US launch locale ⇒ imperial first-launch default.
        let imperial = waitFor(unitsControl.buttons["Imperial (yd)"])
        XCTAssertTrue(imperial.isSelected)
        unitsControl.buttons["Metric (m)"].tap()
        waitForSelected(unitsControl.buttons["Metric (m)"])
        button("settings.done").tap()
        waitForGone(button("settings.done"))

        button("menu.solo").tap()
        waitForGameHUD()
        let distance = waitFor(text("hud.station.distance"))
        XCTAssertTrue(distance.label.hasSuffix(" m"), "distance not metric: \(distance.label)")
        waitForLabel(text("hud.wind.unit"), "m/s")

        closeMatch()
        assertOnMenu()
        openSettings()
        XCTAssertTrue(waitFor(unitsControl.buttons["Metric (m)"]).isSelected, "units choice did not persist")
        unitsControl.buttons["Imperial (yd)"].tap()
        button("settings.done").tap()
        waitForGone(button("settings.done"))
        button("menu.solo").tap()
        waitForGameHUD()
        XCTAssertTrue(waitFor(text("hud.station.distance")).label.hasSuffix(" yd"))
        waitForLabel(text("hud.wind.unit"), "mph")
    }

    func testSoundAndHapticsTogglesFlip() {
        launch()
        assertOnMenu()
        openSettings()
        // UI-test mode starts with music + SFX off; haptics default on.
        let toggles: [(String, String)] = [("settings.music", "0"), ("settings.sfx", "0"), ("settings.haptics", "1")]
        for (id, initial) in toggles {
            let sw = app.switches[id]
            reveal(sw)
            XCTAssertEqual(sw.value as? String, initial, "\(id) initial value")
            sw.switches.firstMatch.tap()
            waitForValue(sw, initial == "0" ? "1" : "0")
        }
        button("settings.done").tap()
        waitForGone(button("settings.done"))
        openSettings()
        for (id, initial) in toggles {
            let sw = app.switches[id]
            reveal(sw)
            XCTAssertEqual(sw.value as? String, initial == "0" ? "1" : "0", "\(id) did not keep its value")
        }
    }

    func testFletchingPickerSelectsColour() {
        launch()
        assertOnMenu()
        openSettings()
        let row = waitFor(button("settings.fletching"))
        XCTAssertTrue(row.label.contains("White"), "default fletching: \(row.label)")
        row.tap()
        XCTAssertTrue(waitFor(app.navigationBars["Fletching"]).exists)
        for raw in ["white", "amber", "green", "red", "blue", "purple"] {
            XCTAssertTrue(button("fletching.option.\(raw)").exists, "missing \(raw)")
        }
        XCTAssertTrue(button("fletching.option.white").isSelected)
        button("fletching.option.amber").tap()
        // Selecting pops back to Settings with the new colour shown.
        waitForGone(app.navigationBars["Fletching"])
        let updated = waitFor(button("settings.fletching"))
        XCTAssertTrue(updated.label.contains("Amber"), "fletching row: \(updated.label)")
        updated.tap()
        waitForSelected(button("fletching.option.amber"))
    }

    func testReplayTutorialShowsCoachmarksOnNextMatch() {
        launch()
        assertOnMenu()
        XCTAssertTrue(text("menu.footer").label.contains("iMessage"))
        openSettings()
        let replay = button("settings.replayTutorial")
        reveal(replay)
        replay.tap()
        waitForGone(button("settings.done"))
        XCTAssertTrue(waitFor(text("menu.footer")).label.hasPrefix("First time?"))

        button("menu.solo").tap()
        waitForLabel(waitFor(text("tutorial.title"), timeout: slow), "Welcome to Pinline")
    }

    func testAgeVerificationRowHiddenWhenGatePinned() {
        launch(age: .minor)
        assertOnMenu()
        openSettings()
        reveal(button("settings.replayTutorial"))
        XCTAssertFalse(button("settings.ageVerification").exists,
                       "row must hide while an override pins the gate")
    }

    func testAgeVerificationAdultUnlocksAnimalTargets() {
        launch(ageRequester: "adult")
        assertOnMenu()
        XCTAssertFalse(button("menu.targetMode.animalsOnly").exists)
        openSettings()
        let row = button("settings.ageVerification")
        reveal(row)
        row.tap()
        // Success: no alert, the row disappears…
        waitForGone(row)
        XCTAssertFalse(app.alerts["Age Verification"].exists)
        button("settings.done").tap()
        waitForGone(button("settings.done"))
        // …and the 3D Animals mode appears in the picker.
        waitFor(button("menu.targetMode.animalsOnly"))
    }

    func testAgeVerificationDeclinedExplainsItself() {
        launch(ageRequester: "declined")
        assertOnMenu()
        openSettings()
        let row = button("settings.ageVerification")
        reveal(row)
        row.tap()
        let alert = waitFor(app.alerts["Age Verification"])
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "chose not to share")).firstMatch.exists)
        alert.buttons["OK"].tap()
        waitForGone(alert)
        // A decline keeps the row so the user can try again; no unlock.
        XCTAssertTrue(row.exists)
        button("settings.done").tap()
        waitForGone(button("settings.done"))
        XCTAssertFalse(button("menu.targetMode.animalsOnly").exists)
    }

    func testAgeVerificationUnder18StaysLocked() {
        launch(ageRequester: "minor")
        assertOnMenu()
        openSettings()
        let row = button("settings.ageVerification")
        reveal(row)
        row.tap()
        let alert = waitFor(app.alerts["Age Verification"])
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "under 18")).firstMatch.exists)
        alert.buttons["OK"].tap()
        waitForGone(alert)
        // Sub-18 is cached as not-adult; nothing unlocks.
        XCTAssertTrue(row.exists)
        button("settings.done").tap()
        waitForGone(button("settings.done"))
        XCTAssertFalse(button("menu.targetMode.animalsOnly").exists)
    }
}
