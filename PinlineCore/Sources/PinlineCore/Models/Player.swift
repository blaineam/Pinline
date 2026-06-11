import Foundation

public struct Player: Codable, Sendable, Equatable, Identifiable {
    public let id: String          // GameCenter playerID or local UUID string
    public var displayName: String
    public var avatarSymbol: String  // SF Symbol name used for avatar tile
    /// Hex string (without `#`) for the player's preferred bow colour — riser/limbs
    /// render in this colour when they're shooting. Default for P1 is red, P2 is blue.
    public var bowColorHex: String
    /// Raw value of the player's `FletchingColor`. Stamped from
    /// SharedDefaults at match-creation time so the active shooter's
    /// nocked + in-flight arrow renders with their preferred vane
    /// colour. Lives as a `String` (not the enum) in the core model
    /// so the iMessage extension can round-trip matches without a
    /// UI-layer dependency on `FletchingColor`.
    ///
    /// **Default `"white"`** because the previous arrow vane was a
    /// hardcoded white plane — keeping the default lossless means
    /// every legacy match payload still decodes to the same visual.
    public var fletchingColorRaw: String

    public init(
        id: String,
        displayName: String,
        avatarSymbol: String = "person.crop.circle.fill",
        bowColorHex: String = "C03030",
        fletchingColorRaw: String = "white"
    ) {
        self.id = id
        self.displayName = displayName
        self.avatarSymbol = avatarSymbol
        self.bowColorHex = bowColorHex
        self.fletchingColorRaw = fletchingColorRaw
    }

    // Custom decoder so older Match payloads (pre-fletchingColor) still
    // decode cleanly — missing field defaults to "white".
    private enum CodingKeys: String, CodingKey {
        case id, displayName, avatarSymbol, bowColorHex, fletchingColorRaw
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.avatarSymbol = (try? c.decode(String.self, forKey: .avatarSymbol)) ?? "person.crop.circle.fill"
        self.bowColorHex = (try? c.decode(String.self, forKey: .bowColorHex)) ?? "C03030"
        self.fletchingColorRaw = (try? c.decode(String.self, forKey: .fletchingColorRaw)) ?? "white"
    }

    public static let localGuest = Player(
        id: "local.guest",
        displayName: "You",
        avatarSymbol: "person.crop.circle.fill",
        bowColorHex: "C03030"  // red
    )

    public static let localChallenger = Player(
        id: "local.challenger",
        displayName: "Challenger",
        avatarSymbol: "person.crop.circle.fill.badge.checkmark",
        bowColorHex: "2E63C8"  // blue
    )

    /// Sentinel for the unused second slot of a SOLO match. Solo rounds
    /// reuse the full Match/MatchEngine machinery with one local shooter:
    /// `MatchEngine` never advances the turn to this slot and the UI
    /// renders single-player HUD/results when `match.isSolo`. Never sent
    /// over Game Center or iMessage — solo matches are device-local.
    public static let soloGhost = Player(
        id: "local.solo",
        displayName: "Solo",
        avatarSymbol: "person.fill",
        bowColorHex: "2E63C8"
    )
}
