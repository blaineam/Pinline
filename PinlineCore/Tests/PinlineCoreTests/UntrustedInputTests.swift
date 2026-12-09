//
//  UntrustedInputTests.swift
//  PinlineCoreTests
//
//  Matches and shot scripts arrive from remote peers (iMessage, pinline://
//  links, Game Center, cross-play). Out-of-range values must be rejected at
//  decode time instead of trapping later on integer overflow / bad indexing.
//

import XCTest
@testable import PinlineCore

final class UntrustedInputTests: XCTestCase {

    private func matchJSON(endIndex: Int, arrowIndex: Int = 0) throws -> Data {
        let match = Match(format: .classic,
                          player1: Player(id: "a", displayName: "A"),
                          player2: Player(id: "b", displayName: "B"))
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(match)) as! [String: Any]
        obj["endIndex"] = endIndex
        obj["arrowIndex"] = arrowIndex
        return try JSONSerialization.data(withJSONObject: obj)
    }

    func testRejectsOutOfRangeEndIndex() throws {
        XCTAssertThrowsError(try JSONDecoder().decode(Match.self, from: matchJSON(endIndex: Int.max)))
        XCTAssertThrowsError(try JSONDecoder().decode(Match.self, from: matchJSON(endIndex: -1)))
        XCTAssertThrowsError(try JSONDecoder().decode(Match.self, from: matchJSON(endIndex: 0, arrowIndex: 99)))
    }

    func testAcceptsShootOffAndFinalEnd() throws {
        XCTAssertNoThrow(try JSONDecoder().decode(Match.self, from: matchJSON(endIndex: 6)))
        XCTAssertNoThrow(try JSONDecoder().decode(Match.self, from: matchJSON(endIndex: 0)))
    }

    func testSegmentWireRejectsNonFiniteAndHuge() {
        XCTAssertNil(ShotSegment(wire: [1e300, 0, 0, 0, 0]))
        XCTAssertNil(ShotSegment(wire: [Double.nan, 0, 0, 0, 0]))
        XCTAssertNil(ShotSegment(wire: [-5, 0, 0, 0, 0]))
        XCTAssertNil(ShotSegment(wire: [1, 0, 0, 9, 0]))
        XCTAssertNotNil(ShotSegment(wire: [30, 0.01, -0.02, 1, 30]))
    }

    func testPlayerNamesAreLengthCapped() throws {
        let long = String(repeating: "x", count: 10_000)
        let json = #"{"id":"\#(long)","displayName":"\#(long)"}"#
        let p = try JSONDecoder().decode(Player.self, from: Data(json.utf8))
        XCTAssertLessThanOrEqual(p.displayName.count, 128)
        XCTAssertLessThanOrEqual(p.id.count, 256)
    }
    // MARK: - Per-shot validation and content gate (pass 1 rescan)

    private func station(distance: Double = 20, target: TargetKind = .olympic, wind: Double = 1) -> ShotStation {
        ShotStation(distanceMeters: distance, target: target,
                    wind: Wind(headingRadians: 0, speedMetersPerSecond: wind), sceneTheme: .forestClearing)
    }

    private func matchData(shot: Shot, mode: TargetMode = .olympic) throws -> Data {
        var m = Match(format: .classic, player1: Player(id: "a", displayName: "A"),
                      player2: Player(id: "b", displayName: "B"), targetMode: mode)
        m.shotsByPlayer[.one] = [shot]
        return try JSONEncoder().encode(m)
    }

    private func shot(station: ShotStation, score: Int = 8, hold: Double = 1.5, aim: Double = 0.1) -> Shot {
        Shot(endIndex: 0, arrowIndex: 0, station: station, chosenPinYards: 30,
             aimOffset: AimOffset(xMeters: aim, yMeters: 0), hitPoint: HitPoint(xMeters: 0, yMeters: 0),
             score: score, holdSeconds: hold)
    }

    func testRejectsHostileShotFields() throws {
        let decode = { (s: Shot) in try JSONDecoder().decode(Match.self, from: self.matchData(shot: s)) }
        XCTAssertNoThrow(try decode(shot(station: station())))
        XCTAssertNoThrow(try decode(shot(station: station(), score: 11)))
        XCTAssertThrowsError(try decode(shot(station: station(), score: 12)))
        XCTAssertThrowsError(try decode(shot(station: station(distance: 0))))
        XCTAssertThrowsError(try decode(shot(station: station(distance: -5))))
        XCTAssertThrowsError(try decode(shot(station: station(distance: 1e300))))
        XCTAssertThrowsError(try decode(shot(station: station(wind: 1e9))))
        XCTAssertThrowsError(try decode(shot(station: station(), hold: -1)))
        XCTAssertThrowsError(try decode(shot(station: station(), aim: 1e9)))
    }

    func testAnimalShotInOlympicMatchIsGated() throws {
        let m = try JSONDecoder().decode(Match.self, from: matchData(shot: shot(station: station(target: .foamBoar))))
        XCTAssertEqual(m.targetMode, .olympic)
        XCTAssertTrue(m.containsAnimalTargets)
        XCTAssertFalse(ContentGate.isMatchPlayable(m, isAdultVerified: false))
        XCTAssertTrue(ContentGate.isMatchPlayable(m, isAdultVerified: true))
        let clean = try JSONDecoder().decode(Match.self, from: matchData(shot: shot(station: station())))
        XCTAssertTrue(ContentGate.isMatchPlayable(clean, isAdultVerified: false))
    }
}
