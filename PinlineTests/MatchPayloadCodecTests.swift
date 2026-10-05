import XCTest
import PinlineCore
@testable import Pinline

/// The iMessage bubble URL and the pinline://match deep link both carry a
/// Match through `MatchPayloadCodec`. A codec regression strands every
/// in-flight iMessage game, so this covers the wire format both ways.
final class MatchPayloadCodecTests: XCTestCase {

    func testRoundTripEveryFormatAndModeFullyPlayed() throws {
        for format in MatchFormat.allCases {
            for mode in TargetMode.allCases {
                let m = Fixtures.fullyPlayed(format, mode: mode)
                XCTAssertTrue(m.isComplete, "fixture should be a finished match")
                let encoded = MatchPayloadCodec.encode(m)
                let decoded = try XCTUnwrap(MatchPayloadCodec.decode(encoded), "\(format) \(mode)")
                XCTAssertEqual(decoded, m, "\(format) \(mode)")
                XCTAssertEqual(decoded.shotsTaken(by: .one), format.endsCount * format.arrowsPerEnd)
            }
        }
    }

    func testLargeMatchesAreCompressedAndSmallerThanRawForm() throws {
        let m = Fixtures.fullyPlayed(.classic)
        let encoded = MatchPayloadCodec.encode(m)
        XCTAssertTrue(encoded.hasPrefix("z."), "a 60-shot classic match must use the compressed form")
        let raw = try JSONEncoder().encode(m).base64EncodedString()
        XCTAssertLessThan(encoded.count, raw.count / 2, "LZFSE should at least halve a repetitive match")
    }

    func testEveryFullyPlayedFormatStaysUnderTheMessagesURLBudget() {
        // MSConversation.insert silently drops URLs past ~16 KB.
        for format in MatchFormat.allCases {
            for mode in TargetMode.allCases {
                let encoded = MatchPayloadCodec.encode(Fixtures.fullyPlayed(format, mode: mode))
                XCTAssertLessThan(encoded.utf8.count, 16 * 1024, "\(format) \(mode)")
            }
        }
    }

    func testLegacyRawJSONBase64PayloadStillDecodes() throws {
        // Bubbles from builds before the codec carried plain base64 JSON.
        let m = Fixtures.play([7, 8, 9], into: Fixtures.match(.tournament, mode: .animalsOnly))
        let legacy = try JSONEncoder().encode(m).base64EncodedString()
        XCTAssertFalse(legacy.hasPrefix("z."))
        XCTAssertEqual(MatchPayloadCodec.decode(legacy), m)
    }

    func testHandWrittenLegacyBubbleDecodes() throws {
        // Pre-targetMode, pre-originator, pre-fletching payload as an old
        // client would have produced it.
        let json = """
        {"id":"0B9C2D4E-1111-4222-8333-444455556666","format":"quickfire",
         "player1":{"id":"A","displayName":"You"},"player2":{"id":"B","displayName":"Challenger"},
         "endIndex":0,"arrowIndex":0,"currentShooter":"one",
         "shotsByPlayer":["one",[],"two",[]],"outcome":"inProgress","rangeSeed":5}
        """
        let decoded = try XCTUnwrap(MatchPayloadCodec.decode(Data(json.utf8).base64EncodedString()))
        XCTAssertEqual(decoded.targetMode, .olympic)
        XCTAssertNil(decoded.iMessageOriginatorId)
        XCTAssertEqual(decoded.player1.fletchingColorRaw, "white")
        XCTAssertEqual(decoded.rangeSeed, 5)
    }

    func testTinyPayloadFallsBackToRawFormAndDecodes() throws {
        // A fresh quickfire match is small; whichever form the codec picks
        // it must never be larger than raw and must decode.
        let m = Fixtures.match()
        let encoded = MatchPayloadCodec.encode(m)
        let raw = try JSONEncoder().encode(m).base64EncodedString()
        XCTAssertLessThanOrEqual(encoded.count, raw.count + 2)
        XCTAssertEqual(MatchPayloadCodec.decode(encoded), m)
    }

    func testGarbageAndTruncatedPayloadsReturnNil() throws {
        XCTAssertNil(MatchPayloadCodec.decode(""))
        XCTAssertNil(MatchPayloadCodec.decode("not base64 at all!!"))
        XCTAssertNil(MatchPayloadCodec.decode("z."))
        XCTAssertNil(MatchPayloadCodec.decode("z.!!!!"))
        XCTAssertNil(MatchPayloadCodec.decode(Data("{\"hello\":1}".utf8).base64EncodedString()))

        let full = MatchPayloadCodec.encode(Fixtures.fullyPlayed(.classic))
        XCTAssertTrue(full.hasPrefix("z."))
        // Chop the compressed stream in half (keeping valid base64 length).
        var truncated = String(full.prefix(full.count / 2))
        while (truncated.count - 2) % 4 != 0 { truncated.removeLast() }
        XCTAssertNil(MatchPayloadCodec.decode(truncated))
        // Flip bytes in the middle of a valid compressed payload.
        var bytes = try XCTUnwrap(Data(base64Encoded: String(full.dropFirst(2))))
        for i in stride(from: bytes.count / 3, to: bytes.count / 3 + 16, by: 1) { bytes[i] ^= 0xFF }
        XCTAssertNil(MatchPayloadCodec.decode("z." + bytes.base64EncodedString()))
    }
}
