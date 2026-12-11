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
        // Length-capped: Player data comes from remote peers.
        self.id = String(try c.decode(String.self, forKey: .id).prefix(256))
        self.displayName = String(try c.decode(String.self, forKey: .displayName).prefix(128))
        self.avatarSymbol = (try? c.decode(String.self, forKey: .avatarSymbol)) ?? "person.crop.circle.fill"
        self.bowColorHex = (try? c.decode(String.self, forKey: .bowColorHex)) ?? "C03030"
        self.fletchingColorRaw = (try? c.decode(String.self, forKey: .fletchingColorRaw)) ?? "white"
    }

    /// The name to SHOW for this player. `displayName` is data — it is
    /// persisted and travels in Game Center / iMessage payloads — and the
    /// built-in placeholder names ("You", "Challenger", "Opponent", "Solo")
    /// are stored as English sentinels. Rendering them raw leaked English
    /// into every localized UI, so views read this instead: sentinels map
    /// to the viewer's language, real Game Center names pass through.
    public var localizedDisplayName: String { Player.localizedName(displayName) }

    /// Localize a stored player name if it is one of the built-in
    /// sentinels; any other name (a Game Center alias) is returned as-is.
    /// PinlineCore's own resource bundle (tests with their own resources have a different `Bundle.module`).
    static var coreResourceBundle: Bundle { .module }

    public static func localizedName(_ stored: String) -> String {
        switch stored {
        case "You": return String(localized: "You", bundle: .module)
        case "Challenger": return String(localized: "Challenger", bundle: .module)
        case "Opponent": return String(localized: "Opponent", bundle: .module)
        case "Solo": return String(localized: "Solo", bundle: .module)
        default: return stored
        }
    }

    /// Results-screen headline for a win. "You won!" needs its own
    /// sentence (most languages conjugate differently for the viewer than
    /// for a named third person), so it is not built from `localizedName`.
    public static func winHeadline(for winner: Player) -> String {
        if winner.displayName == "You" {
            return String(localized: "You won!", bundle: .module)
        }
        let name = winner.localizedDisplayName
        return String(localized: "\(name) won!", bundle: .module)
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
