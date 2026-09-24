import SwiftUI
import UIKit
import PinlineCore

/// Fletching (vane) colours the player can pick in Settings. The raw
/// values double as the UserDefaults storage key — short stable
/// strings so a future rename doesn't break someone's saved
/// preference.
///
/// Lives in `Pinline/Game/` (not `Pinline/UI/`) so the iMessage
/// extension target — which cross-compiles `ArcheryScene` to render
/// the in-bubble game — can also read the player's preference. The
/// host app's `SettingsView` is what writes it; both ends share the
/// same UserDefaults key (`fletchingColor`).
///
/// **White is the historical default** — the arrow vanes were
/// hardcoded white before this was customisable, so a missing
/// preference reads as a no-op visual change.
enum FletchingColor: String, CaseIterable, Identifiable {
    case white, amber, green, red, blue, purple

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .white:  return String(localized: "White")
        case .amber:  return String(localized: "Amber")
        case .green:  return String(localized: "Green")
        case .red:    return String(localized: "Red")
        case .blue:   return String(localized: "Blue")
        case .purple: return String(localized: "Purple")
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .white:  return .white
        case .amber:  return Color(red: 1.0, green: 0.65, blue: 0.20)
        case .green:  return Color(red: 0.30, green: 1.0, blue: 0.30)
        case .red:    return Color(red: 1.0, green: 0.25, blue: 0.20)
        case .blue:   return Color(red: 0.30, green: 0.55, blue: 1.0)
        case .purple: return Color(red: 0.75, green: 0.40, blue: 1.0)
        }
    }

    var uiColor: UIColor {
        switch self {
        case .white:  return UIColor.white
        case .amber:  return UIColor(red: 1.0, green: 0.65, blue: 0.20, alpha: 1.0)
        case .green:  return UIColor(red: 0.30, green: 1.0, blue: 0.30, alpha: 1.0)
        case .red:    return UIColor(red: 1.0, green: 0.25, blue: 0.20, alpha: 1.0)
        case .blue:   return UIColor(red: 0.30, green: 0.55, blue: 1.0, alpha: 1.0)
        case .purple: return UIColor(red: 0.75, green: 0.40, blue: 1.0, alpha: 1.0)
        }
    }

    /// Hex string suitable for `Player.bowColorHex` so the riser +
    /// limbs paint in the same hue family as the fletching. The
    /// values are slightly darker / more saturated than `uiColor`
    /// because the bow occupies a much larger area of the screen
    /// during aim — a pure-bright tint there reads as cartoonish,
    /// where a deeper version reads as "bow finish".
    var bowColorHex: String {
        switch self {
        case .white:  return "D8D8D8"   // light gunmetal — neutral
        case .amber:  return "D98C26"   // burnt amber
        case .green:  return "33B833"   // forest green
        case .red:    return "C03030"   // classic recurve red
        case .blue:   return "2E63C8"   // classic recurve blue
        case .purple: return "8E44C2"   // muted royal purple
        }
    }

    /// Current player preference. Reads UserDefaults each call so a
    /// mid-match Settings change in the host app applies to the next
    /// match without a publisher wired all the way through SceneKit.
    static func current() -> FletchingColor {
        let raw = UserDefaults.standard.string(forKey: "pinline.fletchingColor") ?? "white"
        return FletchingColor(rawValue: raw) ?? .white
    }

    /// Pick a randomised colour distinct from `other`. Used when the
    /// challenger would otherwise collide with the seeder's
    /// preference — the joiner gets bumped to a different (random)
    /// vane colour so the two players' arrows always read as
    /// visually distinct in the cinematic close-up.
    static func differentFrom(_ other: FletchingColor) -> FletchingColor {
        let alternatives = FletchingColor.allCases.filter { $0 != other }
        return alternatives.randomElement() ?? .amber
    }

    /// Resolve a Player's stored raw fletching colour to the enum,
    /// with a safe fallback. Centralises the rawValue → enum hop so
    /// callers don't repeat the optional cascade.
    static func forPlayer(_ player: Player) -> FletchingColor {
        FletchingColor(rawValue: player.fletchingColorRaw) ?? .white
    }

    /// Stamp distinct fletching colours on a P1/P2 pair at
    /// match-creation time. P1 takes the local device's setting; P2
    /// is forced to a randomised contrasting colour. Called from
    /// every match-creation path so the two players' arrows are
    /// visually distinguishable even when both players run off the
    /// same device with the same SharedDefaults preference (pass-
    /// and-play).
    static func stampDistinctColors(p1: inout Player, p2: inout Player) {
        let p1Color = FletchingColor.current()
        p1.fletchingColorRaw = p1Color.rawValue
        // **Bow colour follows the fletching pick.** Earlier the
        // riser + limbs always painted in the slot-default red/blue
        // (whatever `Player.bowColorHex` was initialised with),
        // regardless of which fletching the player picked — so the
        // bow felt mismatched against the user's chosen vane
        // colour. Derive both from `FletchingColor.bowColorHex`
        // here at match-creation time so the whole rig (bow +
        // fletching) reads as one coherent player kit.
        p1.bowColorHex = p1Color.bowColorHex

        let p2Color: FletchingColor
        if p2.fletchingColorRaw == p1Color.rawValue || p2.fletchingColorRaw.isEmpty {
            // Joiner collides with seeder (or hasn't been stamped
            // yet) — pick a randomised different colour.
            p2Color = FletchingColor.differentFrom(p1Color)
            p2.fletchingColorRaw = p2Color.rawValue
        } else {
            p2Color = FletchingColor(rawValue: p2.fletchingColorRaw) ?? .amber
        }
        p2.bowColorHex = p2Color.bowColorHex
    }
}
