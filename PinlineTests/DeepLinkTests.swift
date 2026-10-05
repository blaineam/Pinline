import XCTest
import PinlineCore
@testable import Pinline

/// pinline://match?payload=… is how the iMessage extension hands a match
/// to the full app.
final class DeepLinkTests: XCTestCase {

    /// Build the URL the same way the extension does (URLComponents query
    /// items), so '+' / '/' / '=' in base64 survive the trip.
    private func url(scheme: String = "pinline", host: String = "match",
                     payload: String?) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        c.host = host
        if let payload { c.queryItems = [URLQueryItem(name: "payload", value: payload)] }
        return c.url!
    }

    func testCompressedAndLegacyPayloadsDecode() throws {
        let big = Fixtures.fullyPlayed(.classic, mode: .animalsOnly)
        let encoded = MatchPayloadCodec.encode(big)
        XCTAssertTrue(encoded.hasPrefix("z."))
        XCTAssertEqual(DeepLink.match(from: url(payload: encoded)), big)

        let small = Fixtures.play([3, 4], into: Fixtures.match())
        let legacy = try JSONEncoder().encode(small).base64EncodedString()
        XCTAssertEqual(DeepLink.match(from: url(payload: legacy)), small)
    }

    func testBase64ReservedCharactersSurviveTheURL() throws {
        // Find a payload that actually contains '+' and '/' so the test
        // proves the query-item round trip doesn't mangle them.
        var found: (Match, String)?
        for _ in 0..<50 {
            let m = Fixtures.fullyPlayed(.tournament)
            let e = MatchPayloadCodec.encode(m)
            if e.contains("+") && e.contains("/") { found = (m, e); break }
        }
        let (m, e) = try XCTUnwrap(found)
        XCTAssertEqual(DeepLink.match(from: url(payload: e)), m)
    }

    func testRejectsWrongSchemeHostMissingAndCorruptPayload() {
        let good = MatchPayloadCodec.encode(Fixtures.match())
        XCTAssertNotNil(DeepLink.match(from: url(payload: good)))
        XCTAssertNil(DeepLink.match(from: url(scheme: "https", payload: good)))
        XCTAssertNil(DeepLink.match(from: url(scheme: "pinlinex", payload: good)))
        XCTAssertNil(DeepLink.match(from: url(host: "open", payload: good)))
        XCTAssertNil(DeepLink.match(from: url(payload: nil)))
        XCTAssertNil(DeepLink.match(from: url(payload: "")))
        XCTAssertNil(DeepLink.match(from: url(payload: "z.garbage")))
        XCTAssertNil(DeepLink.match(from: URL(string: "pinline://match?other=\(good)")!))
        XCTAssertNil(DeepLink.match(from: URL(string: "pinline://open")!))
    }
}
