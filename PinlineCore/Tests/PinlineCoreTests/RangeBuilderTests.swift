//
//  RangeBuilderTests.swift
//  PinlineCoreTests
//
//  Both clients of an online / iMessage match rebuild the range from the
//  shared `rangeSeed` — no stations travel over the wire. If the RNG, the
//  stdlib's random-range mapping, or the generation order ever changes,
//  two players on different app versions would silently shoot different
//  distances/wind for the same arrow. The golden values below were computed
//  once and pinned; a failure here means "this change desyncs in-flight
//  matches across versions", not "update the numbers".
//

import XCTest
@testable import PinlineCore

final class RangeBuilderTests: XCTestCase {

    private func match(_ seed: UInt64, _ format: MatchFormat = .quickfire,
                       _ mode: TargetMode = .olympic) -> Match {
        Match(format: format, player1: .localGuest, player2: .localChallenger,
              targetMode: mode, rangeSeed: seed)
    }

    // MARK: - Golden values

    func testSeededRNGRawOutputsArePinned() {
        var r1 = SeededRNG(seed: 1)
        XCTAssertEqual([r1.next(), r1.next(), r1.next()],
                       [10451216379200822465, 13757245211066428519, 17911839290282890590])
        var r42 = SeededRNG(seed: 42)
        XCTAssertEqual([r42.next(), r42.next(), r42.next()],
                       [13679457532755275413, 2949826092126892291, 5139283748462763858])
        // Seed 0 is remapped (splitmix of a zero state would still work, but
        // the remap is part of the wire contract now).
        var r0 = SeededRNG(seed: 0)
        XCTAssertEqual(r0.next(), 7960286522194355700)
    }

    private struct Golden {
        let seed: UInt64
        let theme: SceneTheme
        let time: TimeOfDay
        let weather: Weather
        /// (distance, heading sign, speed) for the first three stations.
        let stations: [(Double, Double, Double)]
    }

    private let goldens: [Golden] = [
        Golden(seed: 1, theme: .forestClearing, time: .sunset, weather: .snow, stations: [
            (32.2194949457847, 1, 2.2200526363141484),
            (46.07515797645354, -1, 0.11636650020850182),
            (43.40789138119378, -1, 1.109535212328275),
        ]),
        Golden(seed: 42, theme: .forestClearing, time: .sunrise, weather: .clear, stations: [
            (29.0141029287564, 1, 3.2724384125054633),
            (24.9889661987899, -1, 0.19640044573419208),
            (37.79142612339632, -1, 0.59907636013803),
        ]),
        Golden(seed: 0xDEADBEEF, theme: .desertCanyon, time: .night, weather: .clear, stations: [
            (32.55019846174052, 1, 1.4934742225602062),
            (29.27336916299975, -1, 0.0003512959956436101),
            (22.835114512338567, -1, 4.74040649161969),
        ]),
    ]

    func testGoldenStationsForFixedSeedsAcrossFormatsAndModes() {
        for g in goldens {
            for format in MatchFormat.allCases {
                for mode in TargetMode.allCases {
                    let s = RangeBuilder.stations(for: match(g.seed, format, mode))
                    let ctx = "seed \(g.seed) \(format) \(mode)"
                    XCTAssertEqual(s[0].sceneTheme, g.theme, ctx)
                    XCTAssertEqual(s[0].timeOfDay, g.time, ctx)
                    XCTAssertEqual(s[0].weather, g.weather, ctx)
                    for (i, exp) in g.stations.enumerated() {
                        XCTAssertEqual(s[i].distanceMeters, exp.0, accuracy: 1e-9, "\(ctx) station \(i)")
                        XCTAssertEqual(s[i].wind.headingRadians, exp.1 * .pi / 2, accuracy: 1e-12, "\(ctx) station \(i)")
                        XCTAssertEqual(s[i].wind.speedMetersPerSecond, exp.2, accuracy: 1e-9, "\(ctx) station \(i)")
                    }
                    let expectedTargets: [TargetKind] = mode == .olympic
                        ? [.olympic, .olympic, .olympic]
                        : [.foamWhitetail, .foamWhitetail, .foamTurkey]
                    XCTAssertEqual(s.prefix(3).map(\.target), expectedTargets, ctx)
                }
            }
        }
    }

    // MARK: - Invariants

    func testStationCountIsEndsTimesArrows() {
        XCTAssertEqual(RangeBuilder.stations(for: match(5, .quickfire)).count, 9)
        XCTAssertEqual(RangeBuilder.stations(for: match(5, .classic)).count, 30)
        XCTAssertEqual(RangeBuilder.stations(for: match(5, .tournament)).count, 30)
    }

    func testSameSeedSameStationsDifferentSeedDifferentStations() {
        let a = RangeBuilder.stations(for: match(777, .classic))
        XCTAssertEqual(a, RangeBuilder.stations(for: match(777, .classic)))
        XCTAssertNotEqual(a.map(\.distanceMeters), RangeBuilder.stations(for: match(778, .classic)).map(\.distanceMeters))
    }

    func testThemeTimeAndWeatherAreLockedForTheWholeMatch() {
        for seed: UInt64 in 1...200 {
            let s = RangeBuilder.stations(for: match(seed, .classic))
            XCTAssertEqual(Set(s.map(\.sceneTheme)).count, 1, "seed \(seed)")
            XCTAssertEqual(Set(s.map(\.timeOfDay)).count, 1, "seed \(seed)")
            XCTAssertEqual(Set(s.map(\.weather)).count, 1, "seed \(seed)")
        }
    }

    func testDistanceBandWindAndWeatherRulesHoldOverManySeeds() {
        var themesSeen = Set<SceneTheme>()
        for seed: UInt64 in 0..<500 {
            let s = RangeBuilder.stations(for: match(seed &* 0x9E3779B97F4A7C15, .tournament))
            themesSeen.insert(s[0].sceneTheme)
            if s[0].sceneTheme == .desertCanyon || s[0].sceneTheme == .coastalBluff {
                XCTAssertNotEqual(s[0].weather, .snow, "\(s[0].sceneTheme) must never snow (seed \(seed))")
            }
            for st in s {
                XCTAssertGreaterThanOrEqual(st.distanceMeters, 18.0)
                XCTAssertLessThanOrEqual(st.distanceMeters, 50.0)
                // Lateral-only wind: exactly ±90°, so no head/tail component.
                XCTAssertEqual(abs(st.wind.headingRadians), .pi / 2, accuracy: 1e-12)
                XCTAssertEqual(st.wind.headOnComponent, 0, accuracy: 1e-9)
                XCTAssertGreaterThanOrEqual(st.wind.speedMetersPerSecond, 0)
                XCTAssertLessThanOrEqual(st.wind.speedMetersPerSecond, 5.0)
            }
        }
        XCTAssertEqual(themesSeen, Set(SceneTheme.allCases), "every theme should be reachable")
    }

    func testAnimalRotationIsTwoStationsPerAnimal() {
        let s = RangeBuilder.stations(for: match(3, .classic, .animalsOnly))
        let expected: [TargetKind] = (0..<30).map { [.foamWhitetail, .foamTurkey, .foamBoar][($0 / 2) % 3] }
        XCTAssertEqual(s.map(\.target), expected)
        XCTAssertFalse(s.contains { $0.target == .foamElk }, "elk is not in the rotation")
    }

    func testFormatDoesNotChangeTheSharedPrefix() {
        // A quickfire and a classic match on the same seed share their
        // first nine stations — station i depends only on (seed, i, mode).
        let q = RangeBuilder.stations(for: match(31337, .quickfire))
        let c = RangeBuilder.stations(for: match(31337, .classic))
        XCTAssertEqual(q, Array(c.prefix(9)))
    }

    func testSeedZeroIsHandled() {
        let s = RangeBuilder.stations(for: match(0, .quickfire))
        XCTAssertEqual(s.count, 9)
        XCTAssertEqual(s, RangeBuilder.stations(for: match(0, .quickfire)))
    }
}
