//
//  MatchMigrationTests.swift
//  PinlineCoreTests
//
//  Match payloads live for days inside Game Center turn data and iMessage
//  bubbles, so a newer build must keep decoding JSON written by older
//  builds. These fixtures are HAND-WRITTEN in the legacy shapes (not
//  produced by the current encoder) so a change to the wire format or to
//  the custom decoders fails here instead of on a player's in-flight match.
//

import XCTest
@testable import PinlineCore

final class MatchMigrationTests: XCTestCase {

    private static let shotJSON = """
    {"id":"6A1F4C2E-0000-4000-8000-000000000001","endIndex":0,"arrowIndex":0,
     "station":{"distanceMeters":30.5,"target":"olympic",
                "wind":{"headingRadians":1.5707963267948966,"speedMetersPerSecond":2},
                "sceneTheme":"forestClearing","timeOfDay":"noon","weather":"clear"},
     "chosenPinYards":30,"aimOffset":{"xMeters":0.01,"yMeters":-0.02},
     "hitPoint":{"xMeters":0.03,"yMeters":0.04},"score":9,"holdSeconds":1.25}
    """

    /// Build a legacy match JSON. `targetMode` / `originator` nil → key absent.
    /// Players are written in the pre-fletching shape (no avatar, bow or
    /// fletching fields) unless `fullPlayers` is set.
    private static func legacyJSON(targetMode: String?, originator: String? = nil,
                                   fullPlayers: Bool = false) -> Data {
        let p1 = fullPlayers
            ? #"{"id":"G:1","displayName":"Ann","avatarSymbol":"star","bowColorHex":"112233","fletchingColorRaw":"amber"}"#
            : #"{"id":"G:1","displayName":"Ann"}"#
        let p2 = #"{"id":"G:2","displayName":"Bob"}"#
        var fields = [
            #""id":"0B9C2D4E-1111-4222-8333-444455556666""#,
            #""format":"classic""#,
            #""player1":\#(p1)"#,
            #""player2":\#(p2)"#,
            #""endIndex":0"#,
            #""arrowIndex":0"#,
            #""currentShooter":"two""#,
            // [PlayerSlot: [Shot]] has non-String keys, so JSONEncoder writes
            // it as a flat [key, value, key, value] array. Pinned here.
            #""shotsByPlayer":["one",[\#(shotJSON)],"two",[]]"#,
            #""outcome":"inProgress""#,
            #""rangeSeed":18446744073709551615"#,
        ]
        if let targetMode { fields.append(#""targetMode":"\#(targetMode)""#) }
        if let originator { fields.append(#""iMessageOriginatorId":"\#(originator)""#) }
        return Data(("{" + fields.joined(separator: ",") + "}").utf8)
    }

    private func decode(_ data: Data) throws -> Match {
        try JSONDecoder().decode(Match.self, from: data)
    }

    func testMissingTargetModeDecodesAsOlympic() throws {
        let m = try decode(Self.legacyJSON(targetMode: nil))
        XCTAssertEqual(m.targetMode, .olympic)
        XCTAssertEqual(m.format, .classic)
        XCTAssertEqual(m.rangeSeed, UInt64.max, "full UInt64 range seeds must survive JSON")
        XCTAssertEqual(m.currentShooter, .two)
        XCTAssertEqual(m.shotsByPlayer[.one]?.count, 1)
        XCTAssertEqual(m.shotsByPlayer[.two]?.count, 0)
        XCTAssertEqual(m.score(for: .one), 9)
        let shot = try XCTUnwrap(m.shotsByPlayer[.one]?.first)
        XCTAssertEqual(shot.station.sceneTheme, .forestClearing)
        XCTAssertEqual(shot.station.wind.speedMetersPerSecond, 2)
        XCTAssertEqual(shot.hitPoint, HitPoint(xMeters: 0.03, yMeters: 0.04))
        XCTAssertEqual(shot.holdSeconds, 1.25)
    }

    func testLegacyStandardTargetModeCoercesToOlympic() throws {
        XCTAssertEqual(try decode(Self.legacyJSON(targetMode: "standard")).targetMode, .olympic)
    }

    func testAnimalsTargetModeSurvives() throws {
        XCTAssertEqual(try decode(Self.legacyJSON(targetMode: "animalsOnly")).targetMode, .animalsOnly)
    }

    func testUnknownTargetModeFallsBackInsteadOfThrowing() throws {
        // A future build might add a mode; an older receiver must still open
        // the match rather than hard-failing the whole payload.
        XCTAssertEqual(try decode(Self.legacyJSON(targetMode: "moving-boar")).targetMode, .olympic)
    }

    func testMissingOriginatorIsNilAndPresentOneIsKept() throws {
        XCTAssertNil(try decode(Self.legacyJSON(targetMode: "olympic")).iMessageOriginatorId)
        XCTAssertEqual(
            try decode(Self.legacyJSON(targetMode: "olympic", originator: "ABC")).iMessageOriginatorId,
            "ABC")
    }

    func testPreFletchingPlayerGetsDefaults() throws {
        let m = try decode(Self.legacyJSON(targetMode: nil))
        XCTAssertEqual(m.player1.id, "G:1")
        XCTAssertEqual(m.player1.displayName, "Ann")
        XCTAssertEqual(m.player1.avatarSymbol, "person.crop.circle.fill")
        XCTAssertEqual(m.player1.bowColorHex, "C03030")
        XCTAssertEqual(m.player1.fletchingColorRaw, "white")
    }

    func testFullPlayerFieldsAreKept() throws {
        let m = try decode(Self.legacyJSON(targetMode: nil, fullPlayers: true))
        XCTAssertEqual(m.player1.avatarSymbol, "star")
        XCTAssertEqual(m.player1.bowColorHex, "112233")
        XCTAssertEqual(m.player1.fletchingColorRaw, "amber")
    }

    func testMissingRequiredFieldStillThrows() {
        // The tolerant decoder must not swallow genuinely broken payloads.
        let broken = Data(#"{"id":"0B9C2D4E-1111-4222-8333-444455556666","format":"classic"}"#.utf8)
        XCTAssertThrowsError(try decode(broken))
    }

    func testEncodeDecodeRoundTripPreservesEverything() throws {
        var m = Match(
            format: .tournament,
            player1: Player(id: "a", displayName: "A", fletchingColorRaw: "blue"),
            player2: Player(id: "b", displayName: "B", bowColorHex: "00FF00"),
            targetMode: .animalsOnly,
            rangeSeed: 0xDEADBEEF,
            iMessageOriginatorId: "orig"
        )
        m = MatchEngine.recordShot(MatchEngineTests.shot(8), in: m)
        m = MatchEngine.recordShot(MatchEngineTests.shot(11), in: m)
        m = MatchEngine.recordShot(MatchEngineTests.shot(5), in: m)
        let back = try decode(try JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
        XCTAssertEqual(back.shotsByPlayer[.one]?.map(\.score), [8, 5])
        XCTAssertEqual(back.shotsByPlayer[.two]?.map(\.score), [11])
        XCTAssertEqual(back.currentShooter, .two)
    }
}
