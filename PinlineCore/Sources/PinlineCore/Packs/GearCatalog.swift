import Foundation

/// Cosmetic gear. Nothing here touches the arrow, the sight or the score.
public enum GearCatalog {

    // MARK: Vanes (fletching)

    /// Vane colours that were already in the app before packs: free forever.
    public static let freeVanes: [String] = ["white", "amber", "green", "red", "blue", "purple"]
    /// Vane colours in the Vanes pack.
    public static let paidVanes: [String] = ["orange", "teal", "pink", "gold", "cyan"]

    public static func isPaid(vane raw: String) -> Bool { paidVanes.contains(raw) }

    /// The vane colour to actually use for a saved choice. A saved paid colour
    /// falls back to white while the pack is locked (refund, lapsed
    /// subscription) WITHOUT overwriting the saved choice.
    public static func effectiveVane(saved raw: String, unlocked: Set<PackID>) -> String {
        isPaid(vane: raw) && !unlocked.contains(.vanes) ? "white" : raw
    }

    // MARK: Bow finishes

    /// `matchVanes` is the default and today's behaviour: the riser and limbs
    /// follow the vane colour. The others are paid finishes (riser hex).
    public enum BowFinish: String, CaseIterable, Sendable {
        case matchVanes = "match"
        case walnut, carbon, gold, teal, copper

        public var isPaid: Bool { self != .matchVanes }

        public var hex: String? {
            switch self {
            case .matchVanes: return nil
            case .walnut: return "6B4423"
            case .carbon: return "2A2D33"
            case .gold: return "C9A227"
            case .teal: return "1F7A7A"
            case .copper: return "B8643C"
            }
        }
    }

    public static func effectiveFinish(saved raw: String, unlocked: Set<PackID>) -> BowFinish {
        let finish = BowFinish(rawValue: raw) ?? .matchVanes
        return finish.isPaid && !unlocked.contains(.finishes) ? .matchVanes : finish
    }

    /// Riser colour for a player: the chosen finish when owned, else the
    /// vane-matched hex (today's behaviour).
    public static func bowHex(finishRaw: String, unlocked: Set<PackID>, vaneMatchedHex: String) -> String {
        effectiveFinish(saved: finishRaw, unlocked: unlocked).hex ?? vaneMatchedHex
    }
}
