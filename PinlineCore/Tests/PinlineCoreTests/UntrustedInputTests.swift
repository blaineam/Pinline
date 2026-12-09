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
}
