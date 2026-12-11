import Foundation

/// One station on a curated range.
public struct RangeStep: Sendable, Equatable {
    public let distanceMeters: Double
    public let target: TargetKind
    /// Lateral wind in m/s; the sign picks the side (positive pushes right).
    public let crossWindMetersPerSecond: Double

    public init(_ distance: Double, _ target: TargetKind = .olympic, wind: Double = 0) {
        self.distanceMeters = distance
        self.target = target
        self.crossWindMetersPerSecond = wind
    }
}

/// A curated range: a fixed scene and an ordered list of stations that repeats
/// to fill the match. Both clients derive identical stations from the slug
/// alone, so a range needs no seed and travels as one short string.
public struct RangeDefinition: Sendable, Equatable {
    public let pack: PackID
    public let scene: SceneTheme
    public let timeOfDay: TimeOfDay
    public let weather: Weather
    public let steps: [RangeStep]

    public var containsAnimalTargets: Bool { steps.contains { $0.target.isAnimal } }

    public func stations(total: Int) -> [ShotStation] {
        (0..<total).map { index in
            let step = steps[index % steps.count]
            let speed = abs(step.crossWindMetersPerSecond)
            let heading: Double = step.crossWindMetersPerSecond < 0 ? -.pi / 2 : .pi / 2
            return ShotStation(
                distanceMeters: step.distanceMeters,
                target: step.target,
                wind: Wind(headingRadians: heading, speedMetersPerSecond: speed),
                sceneTheme: scene,
                timeOfDay: timeOfDay,
                weather: weather
            )
        }
    }
}

/// The shipped ranges. Distances stay inside the 18...50 m span the sight
/// pins and the free random ranges already cover.
public enum RangeCatalog {
    public static let distanceBounds: ClosedRange<Double> = 18...50

    public static func definition(for pack: PackID) -> RangeDefinition? {
        switch pack {
        case .ladder:
            // Calm morning, nine rungs from 18 m to 50 m: learn each pin.
            return RangeDefinition(pack: pack, scene: .alpineMeadow, timeOfDay: .noon, weather: .clear,
                                   steps: [18, 22, 26, 30, 34, 38, 42, 46, 50].map { RangeStep($0) })
        case .crosswind:
            // A fixed middle distance, wind swinging both ways and building.
            return RangeDefinition(pack: pack, scene: .coastalBluff, timeOfDay: .noon, weather: .clear,
                                   steps: [
                                    RangeStep(30, wind: 1.5), RangeStep(30, wind: -2.0), RangeStep(30, wind: 3.0),
                                    RangeStep(30, wind: -3.5), RangeStep(30, wind: 4.5), RangeStep(30, wind: -5.0),
                                   ])
        case .nightfall:
            // Forest after dark, light air, four distances.
            return RangeDefinition(pack: pack, scene: .forestClearing, timeOfDay: .night, weather: .clear,
                                   steps: [
                                    RangeStep(20, wind: 0.5), RangeStep(28, wind: -1.0),
                                    RangeStep(36, wind: 1.0), RangeStep(44, wind: -1.5),
                                   ])
        case .trail:
            // Foam animals on a woodland walk; adult-verified players only.
            return RangeDefinition(pack: pack, scene: .forestClearing, timeOfDay: .sunrise, weather: .clear,
                                   steps: [
                                    RangeStep(22, .foamWhitetail, wind: 0.5), RangeStep(28, .foamWhitetail, wind: -1.0),
                                    RangeStep(18, .foamTurkey, wind: 1.0), RangeStep(24, .foamTurkey, wind: -0.5),
                                    RangeStep(30, .foamBoar, wind: 1.5), RangeStep(36, .foamBoar, wind: -1.5),
                                    RangeStep(40, .foamElk, wind: 2.0), RangeStep(46, .foamElk, wind: -2.0),
                                   ])
        case .finishes, .vanes:
            return nil
        }
    }

    public static func definition(slug: String?) -> RangeDefinition? {
        slug.flatMap(PackID.init(rawValue:)).flatMap(definition(for:))
    }
}
