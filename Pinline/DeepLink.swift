import Foundation
import PinlineCore

/// Parsing for the app's URL scheme. Kept out of `PinlineApp` (whose
/// `handleDeepLink` just routes the result) so it is unit-testable.
enum DeepLink {

    /// Decode `pinline://match?payload=<codec string>` — the link the
    /// iMessage extension opens for "Take my turn". Routes through
    /// `MatchPayloadCodec` so both compressed (current) and legacy
    /// raw-JSON-base64 payloads decode. Any other scheme/host, a missing
    /// payload, or an undecodable one yields nil.
    static func match(from url: URL) -> Match? {
        guard url.scheme == "pinline" else { return nil }
        guard url.host == "match" else { return nil }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let payload = comps.queryItems?.first(where: { $0.name == "payload" })?.value,
              let match = MatchPayloadCodec.decode(payload) else {
            return nil
        }
        return match
    }
}
