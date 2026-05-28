import Foundation
import SwiftUI

/// Imperial vs metric — chosen once in Settings, used everywhere distance is shown.
/// Pin yardages (20/30/40/50) are intrinsically imperial, so imperial is the default.
enum DistanceUnits: String, CaseIterable, Identifiable {
    case imperial   // yards
    case metric     // metres

    var id: String { rawValue }
    var displayName: String { self == .imperial ? "Imperial (yd)" : "Metric (m)" }
    var unitLabel: String { self == .imperial ? "yd" : "m" }
}

@MainActor
final class UnitsPreference: ObservableObject {
    static let key = "pinline.distanceUnits"

    @Published var units: DistanceUnits {
        didSet { UserDefaults.standard.set(units.rawValue, forKey: Self.key) }
    }

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.key) ?? DistanceUnits.imperial.rawValue
        self.units = DistanceUnits(rawValue: raw) ?? .imperial
    }

    /// Convert a distance in meters to the chosen unit + format with the right label.
    /// e.g. (18.29, imperial) -> "20 yd", (18.29, metric) -> "18 m"
    func formatDistance(meters: Double) -> String {
        switch units {
        case .imperial:
            let yards = Int((meters / 0.9144).rounded())
            return "\(yards) yd"
        case .metric:
            let m = Int(meters.rounded())
            return "\(m) m"
        }
    }

    /// Convert a wind magnitude in m/s into the chosen unit (signless — formatted
    /// with a fixed decimal). Imperial = mph (1 m/s ≈ 2.237 mph), metric = m/s.
    func formatWindSpeed(metersPerSecond: Double) -> String {
        switch units {
        case .imperial:
            let mph = metersPerSecond * 2.2369362921
            return String(format: "%.1f", mph)
        case .metric:
            return String(format: "%.1f", metersPerSecond)
        }
    }

    /// Short label for wind speed unit — used under the magnitude.
    var windSpeedUnitLabel: String {
        switch units {
        case .imperial: return "mph"
        case .metric:   return "m/s"
        }
    }
}
