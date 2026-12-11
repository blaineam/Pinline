import XCTest
import PinlineCore
@testable import Pinline

@MainActor
final class FletchingColorTests: XCTestCase {

    private var snapshot: StandardDefaultsSnapshot!

    override func setUp() async throws {
        snapshot = StandardDefaultsSnapshot(keys: ["pinline.fletchingColor", "pinline.bowFinish",
                                                    PackUnlockCache.key, PackUnlockCache.ownedKey])
    }

    override func tearDown() async throws {
        snapshot.restore()
    }

    func testCurrentReadsPreferenceAndFallsBackToWhite() {
        XCTAssertEqual(FletchingColor.current(), .white)
        UserDefaults.standard.set("purple", forKey: "pinline.fletchingColor")
        XCTAssertEqual(FletchingColor.current(), .purple)
        UserDefaults.standard.set("chartreuse", forKey: "pinline.fletchingColor")
        XCTAssertEqual(FletchingColor.current(), .white)
    }

    func testStampedPlayersNeverShareAColour() {
        PackUnlockCache().unlocked = [.vanes]   // every colour is selectable here
        for color in FletchingColor.allCases {
            UserDefaults.standard.set(color.rawValue, forKey: "pinline.fletchingColor")
            for _ in 0..<100 {
                var p1 = Player.localGuest
                var p2 = Player(id: "x", displayName: "x", fletchingColorRaw: color.rawValue)  // collides
                FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
                XCTAssertEqual(p1.fletchingColorRaw, color.rawValue, "p1 keeps the device preference")
                XCTAssertNotEqual(p1.fletchingColorRaw, p2.fletchingColorRaw)
                // The bow follows the fletching for both players.
                XCTAssertEqual(p1.bowColorHex, color.bowColorHex)
                XCTAssertEqual(p2.bowColorHex, FletchingColor(rawValue: p2.fletchingColorRaw)!.bowColorHex)
            }
        }
    }

    func testLockedPaidVaneFallsBackToWhiteWithoutLosingTheChoice() {
        UserDefaults.standard.set("teal", forKey: "pinline.fletchingColor")
        XCTAssertEqual(FletchingColor.current(), .white)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "pinline.fletchingColor"), "teal", "the saved choice is kept")
        PackUnlockCache().unlocked = [.vanes]
        XCTAssertEqual(FletchingColor.current(), .teal)
        PackUnlockCache().unlocked = [.ladder]
        XCTAssertEqual(FletchingColor.current(), .white, "only the Vanes pack unlocks vanes")
    }

    func testOpponentNeverReceivesPaidVanes() {
        UserDefaults.standard.set("white", forKey: "pinline.fletchingColor")
        for _ in 0..<300 {
            var p1 = Player.localGuest
            var p2 = Player(id: "x", displayName: "x", fletchingColorRaw: "white")
            FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
            XCTAssertFalse(GearCatalog.isPaid(vane: p2.fletchingColorRaw), "random opponent colour must be free")
        }
        XCTAssertEqual(Set(FletchingColor.freeCases.map(\.rawValue)), Set(GearCatalog.freeVanes))
    }

    func testBowFinishAppliesOnlyWhenOwned() {
        UserDefaults.standard.set("red", forKey: "pinline.fletchingColor")
        UserDefaults.standard.set("gold", forKey: "pinline.bowFinish")
        var p1 = Player.localGuest
        var p2 = Player(id: "x", displayName: "x", fletchingColorRaw: "blue")
        FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
        XCTAssertEqual(p1.bowColorHex, FletchingColor.red.bowColorHex, "locked finish: bow follows the vanes as before")
        PackUnlockCache().unlocked = [.finishes]
        FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
        XCTAssertEqual(p1.bowColorHex, "C9A227")
        XCTAssertEqual(p2.bowColorHex, FletchingColor.blue.bowColorHex, "the opponent's bow is not affected")
    }

    func testExistingDistinctOpponentColourIsRespected() {
        UserDefaults.standard.set("green", forKey: "pinline.fletchingColor")
        var p1 = Player.localGuest
        var p2 = Player(id: "x", displayName: "x", fletchingColorRaw: "blue")
        FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
        XCTAssertEqual(p2.fletchingColorRaw, "blue")
        XCTAssertEqual(p2.bowColorHex, FletchingColor.blue.bowColorHex)
    }

    func testEmptyOpponentColourGetsStamped() {
        var p1 = Player.localGuest
        var p2 = Player(id: "x", displayName: "x", fletchingColorRaw: "")
        FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
        XCTAssertNotNil(FletchingColor(rawValue: p2.fletchingColorRaw))
        XCTAssertNotEqual(p2.fletchingColorRaw, p1.fletchingColorRaw)
    }

    func testDifferentFromNeverReturnsItsInputAndForPlayerFallsBack() {
        for c in FletchingColor.allCases {
            for _ in 0..<50 { XCTAssertNotEqual(FletchingColor.differentFrom(c), c) }
        }
        XCTAssertEqual(FletchingColor.forPlayer(Player(id: "a", displayName: "a", fletchingColorRaw: "red")), .red)
        XCTAssertEqual(FletchingColor.forPlayer(Player(id: "a", displayName: "a", fletchingColorRaw: "??")), .white)
    }

    func testBowHexesAreValidAndDistinct() {
        let hexes = FletchingColor.allCases.map(\.bowColorHex)
        XCTAssertEqual(Set(hexes).count, hexes.count)
        for h in hexes {
            XCTAssertEqual(h.count, 6)
            XCTAssertNotNil(UInt32(h, radix: 16), h)
        }
    }
}

@MainActor
final class UnitsPreferenceTests: XCTestCase {

    private var scratch: ScratchDefaults!

    override func setUp() async throws { scratch = ScratchDefaults() }
    override func tearDown() async throws { scratch.tearDown() }

    func testFormatDistance() {
        let prefs = UnitsPreference(defaults: scratch.defaults)
        prefs.units = .imperial
        XCTAssertEqual(prefs.formatDistance(meters: 18.288), "20 yd")
        XCTAssertEqual(prefs.formatDistance(meters: 50 * 0.9144), "50 yd")
        XCTAssertEqual(prefs.formatDistance(meters: 27.0), "30 yd")   // 29.53 yd rounds up
        prefs.units = .metric
        XCTAssertEqual(prefs.formatDistance(meters: 18.288), "18 m")
        XCTAssertEqual(prefs.formatDistance(meters: 49.6), "50 m")
    }

    func testFormatWindSpeedAndUnitLabel() {
        let prefs = UnitsPreference(defaults: scratch.defaults)
        prefs.units = .imperial
        XCTAssertEqual(prefs.formatWindSpeed(metersPerSecond: 4.4704), "10.0")   // 10 mph
        XCTAssertEqual(prefs.formatWindSpeed(metersPerSecond: 0), "0.0")
        XCTAssertEqual(prefs.windSpeedUnitLabel, "mph")
        prefs.units = .metric
        XCTAssertEqual(prefs.formatWindSpeed(metersPerSecond: 4.4704), "4.5")
        XCTAssertEqual(prefs.windSpeedUnitLabel, "m/s")
    }

    func testStoredChoiceBeatsLocaleDefaultAndPersists() {
        XCTAssertEqual(UnitsPreference(defaults: scratch.defaults).units, DistanceUnits.localeDefault,
                       "no stored choice → locale default")
        let opposite: DistanceUnits = DistanceUnits.localeDefault == .imperial ? .metric : .imperial
        let prefs = UnitsPreference(defaults: scratch.defaults)
        prefs.units = opposite
        XCTAssertEqual(scratch.defaults.string(forKey: UnitsPreference.key), opposite.rawValue)
        XCTAssertEqual(UnitsPreference(defaults: scratch.defaults).units, opposite,
                       "a saved choice wins on the next launch")
        scratch.defaults.set("furlongs", forKey: UnitsPreference.key)
        XCTAssertEqual(UnitsPreference(defaults: scratch.defaults).units, DistanceUnits.localeDefault,
                       "garbage falls back to the locale default")
    }
}
