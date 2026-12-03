import XCTest
@testable import PinlineCore

/// The built-in player names ("You", "Challenger", "Opponent", "Solo")
/// are stored English sentinels; views show `localizedDisplayName`.
/// Before 1.3.2 the raw names reached the screen, so a French player saw
/// "You won!" on the results screen.
final class PlayerNameLocalizationTests: XCTestCase {

    func testSentinelsResolveThroughTheCatalog() {
        // The test host runs in English, so each sentinel resolves to its
        // own key — proving the lookup path, not the translation.
        XCTAssertEqual(Player.localizedName("You"), "You")
        XCTAssertEqual(Player.localizedName("Challenger"), "Challenger")
        XCTAssertEqual(Player.localizedName("Opponent"), "Opponent")
        XCTAssertEqual(Player.localizedName("Solo"), "Solo")
        XCTAssertEqual(Player.localGuest.localizedDisplayName, "You")
    }

    func testGameCenterAliasesPassThrough() {
        let alias = Player(id: "G:123", displayName: "Robin")
        XCTAssertEqual(alias.localizedDisplayName, "Robin")
        // Only an exact sentinel is mapped — a real alias that merely
        // contains one is left alone.
        XCTAssertEqual(Player.localizedName("Your Mom"), "Your Mom")
    }

    func testWinHeadlineUsesSecondPersonForTheLocalPlayer() {
        XCTAssertEqual(Player.winHeadline(for: .localGuest), "You won!")
        XCTAssertEqual(Player.winHeadline(for: .localChallenger), "Challenger won!")
        XCTAssertEqual(Player.winHeadline(for: Player(id: "G:9", displayName: "Robin")), "Robin won!")
    }

    /// Every sentinel and both headline keys carry a translation in every
    /// shipped language — a missing entry would silently fall back to
    /// English, which is exactly the leak this type exists to stop.
    func testEveryShippedLanguageTranslatesTheNameKeys() throws {
        let keys = ["You", "Challenger", "Opponent", "Solo", "You won!", "%@ won!"]
        let languages = ["de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"]
        for lang in languages {
            let path = try XCTUnwrap(
                Player.coreResourceBundle.path(forResource: lang, ofType: "lproj")
                    ?? Player.coreResourceBundle.path(forResource: lang.lowercased(), ofType: "lproj"),
                "no \(lang).lproj in PinlineCore's bundle")
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "\u{0}missing", table: nil)
                XCTAssertNotEqual(value, "\u{0}missing", "\(lang) has no entry for \(key)")
            }
            // "You won!" must not read as the untranslated English.
            XCTAssertNotEqual(bundle.localizedString(forKey: "You won!", value: nil, table: nil),
                              "You won!", "\(lang) left \"You won!\" in English")
        }
    }
}
