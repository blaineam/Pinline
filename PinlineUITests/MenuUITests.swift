import XCTest

/// Main menu: entry points, format + target pickers, first-run footer.
final class MenuUITests: PinlineUITestCase {

    func testMenuShowsAllEntryPointsAndFormats() {
        launch()
        assertOnMenu()
        XCTAssertEqual(text("menu.title").label, "PINLINE")
        XCTAssertTrue(button("menu.solo").label.contains("Solo round"))
        XCTAssertTrue(button("menu.passAndPlay").label.contains("Pass-and-play"))
        XCTAssertTrue(button("menu.online").label.contains("Online match"))
        XCTAssertTrue(button("menu.leaderboard").label.contains("Leaderboard"))
        XCTAssertTrue(button("menu.settings").exists)

        // Every MatchFormat with its blurb; Classic is the default pick.
        let expected = ["quickfire": "Quickfire", "classic": "Classic", "tournament": "Tournament"]
        for (raw, name) in expected {
            let chip = waitFor(button("menu.format.\(raw)"))
            XCTAssertTrue(chip.label.contains(name), "format chip \(raw) label: \(chip.label)")
        }
        XCTAssertTrue(button("menu.format.quickfire").label.contains("3×3 to 18"))
        XCTAssertTrue(button("menu.format.classic").label.contains("6×5 to 30"))
        XCTAssertTrue(button("menu.format.tournament").label.contains("10×3 to 30"))
        XCTAssertTrue(button("menu.format.classic").isSelected)
        XCTAssertFalse(button("menu.format.quickfire").isSelected)
    }

    func testFormatSelectionDrivesTheNextMatch() {
        launch()
        assertOnMenu()
        button("menu.format.quickfire").tap()
        waitForSelected(button("menu.format.quickfire"))
        waitForSelected(button("menu.format.classic"), false)

        button("menu.solo").tap()
        waitForGameHUD()
        // Quickfire = 3 ends × 3 arrows.
        waitForLabel(text("hud.end"), "END 1/3")
        waitForLabel(text("hud.arrow"), "Arrow 1/3")

        closeMatch()
        assertOnMenu()
        button("menu.format.tournament").tap()
        waitForSelected(button("menu.format.tournament"))
        button("menu.passAndPlay").tap()
        waitForGameHUD()
        // Tournament = 10 ends × 3 arrows.
        waitForLabel(text("hud.end"), "END 1/10")
        waitForLabel(text("hud.arrow"), "Arrow 1/3")
    }

    func testTargetPickerHidesAnimalsForNonAdult() {
        launch(age: .minor)
        assertOnMenu()
        let olympic = waitFor(button("menu.targetMode.olympic"))
        XCTAssertTrue(olympic.label.contains("Olympic"))
        XCTAssertTrue(olympic.isSelected)
        XCTAssertFalse(button("menu.targetMode.animalsOnly").exists,
                       "3D Animals must not exist (not even locked) without adult verification")
    }

    func testTargetPickerOffersAnimalsForAdult() {
        launch(age: .adult)
        assertOnMenu()
        let animals = waitFor(button("menu.targetMode.animalsOnly"))
        XCTAssertTrue(animals.label.contains("3D Animals"))
        XCTAssertFalse(animals.isSelected)
        tapCentre(animals)
        waitForSelected(animals)
        waitForSelected(button("menu.targetMode.olympic"), false)

        button("menu.solo").tap()
        waitForGameHUD()
        // Animals mode never stations an Olympic boss.
        let station = waitFor(el("hud.station"))
        XCTAssertFalse(station.staticTexts["Olympic 10-ring"].exists,
                       "3D Animals match showed an Olympic target")
    }

    func testFooterHintDependsOnTutorialState() {
        launch(tutorialSeen: false)
        assertOnMenu()
        let footer = waitFor(text("menu.footer"))
        XCTAssertTrue(footer.label.hasPrefix("First time?"), footer.label)
        app.terminate()

        launch(tutorialSeen: true)
        assertOnMenu()
        XCTAssertTrue(waitFor(text("menu.footer")).label.contains("iMessage"))
    }
}
