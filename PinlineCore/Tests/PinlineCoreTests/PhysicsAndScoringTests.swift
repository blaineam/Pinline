//
//  PhysicsAndScoringTests.swift
//  PinlineCoreTests
//
//  Ring-by-ring Olympic scoring, every animal's zones, wind decomposition
//  and compass labels, the pin-independent continuous aim model, and the
//  format constants the rules engine and marketing copy depend on.
//

import XCTest
@testable import PinlineCore

final class PhysicsAndScoringTests: XCTestCase {

    // MARK: - Olympic rings

    func testEveryOlympicRingBoundary() {
        let w = 0.061
        XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: 0), 10)
        for k in 0..<10 {
            let expected = 10 - k
            let inner = Double(k) * w + 1e-4        // just inside the ring's inner edge
            let outer = Double(k + 1) * w - 1e-4    // just inside the ring's outer edge
            if k > 0 {
                XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: inner), expected, "inner edge of \(expected)")
            }
            XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: outer), expected, "outer edge of \(expected)")
            // And just past the outer edge is the next ring out (or a miss).
            XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: outer + 2e-4), max(0, expected - 1),
                           "just outside \(expected)")
        }
        XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: 5), 0)
    }

    func testScoreDispatchUsesHitRadius() {
        // 3-4-5 triangle: radius 0.05 → inside the 10 ring.
        let hit = HitPoint(xMeters: 0.03, yMeters: -0.04)
        XCTAssertEqual(hit.radiusMeters, 0.05, accuracy: 1e-12)
        XCTAssertEqual(Scoring.score(hit: hit, target: .olympic), 10)
        XCTAssertEqual(Scoring.score(hit: HitPoint(xMeters: 0.3, yMeters: 0), target: .olympic), 6)
    }

    // MARK: - Animal zones

    func testEveryAnimalZoneForEveryAnimal() {
        for kind in TargetKind.allCases where kind.isAnimal {
            let kz = kind.hitDiameterMeters / 2
            let cases: [(Double, Int)] = [
                (0, 11), (0.09, 11), (0.11, 10), (0.21, 10),
                (0.23, 8), (0.54, 8), (0.56, 5), (0.99, 5), (1.01, 0), (3, 0),
            ]
            for (fraction, expected) in cases {
                XCTAssertEqual(Scoring.animalScore(hitRadiusMeters: kz * fraction, target: kind), expected,
                               "\(kind) at \(fraction) of kill zone")
                XCTAssertEqual(Scoring.score(hit: HitPoint(xMeters: kz * fraction, yMeters: 0), target: kind),
                               expected, "\(kind) dispatch at \(fraction)")
            }
        }
    }

    func testTurkeyIsTheSmallestAndElkTheLargestAnimal() {
        // A 10 cm miss scores differently by animal — the turkey's small
        // vitals are the hard target.
        XCTAssertEqual(Scoring.animalScore(hitRadiusMeters: 0.10, target: .foamTurkey), 5)
        XCTAssertEqual(Scoring.animalScore(hitRadiusMeters: 0.10, target: .foamElk), 8)
        XCTAssertEqual(Scoring.animalScore(hitRadiusMeters: 0.17, target: .foamTurkey), 0)
        XCTAssertEqual(Scoring.animalScore(hitRadiusMeters: 0.17, target: .foamElk), 8)
    }

    // MARK: - Target model

    func testTargetKindModel() {
        XCTAssertFalse(TargetKind.olympic.isAnimal)
        XCTAssertTrue([TargetKind.foamWhitetail, .foamElk, .foamTurkey, .foamBoar].allSatisfy(\.isAnimal))
        XCTAssertEqual(TargetKind.olympic.hitDiameterMeters, 1.22)
        for kind in TargetKind.allCases {
            XCTAssertGreaterThan(kind.bullseyeHeightMeters, 0.5)
            XCTAssertLessThan(kind.bullseyeHeightMeters, 1.5)
        }
        XCTAssertLessThan(TargetKind.foamBoar.bullseyeHeightMeters, TargetKind.foamWhitetail.bullseyeHeightMeters)
    }

    func testMatchFormatConstants() {
        XCTAssertEqual(MatchFormat.quickfire.endsCount, 3)
        XCTAssertEqual(MatchFormat.quickfire.arrowsPerEnd, 3)
        XCTAssertEqual(MatchFormat.quickfire.winThreshold, 18)
        XCTAssertEqual(MatchFormat.classic.endsCount, 6)
        XCTAssertEqual(MatchFormat.classic.arrowsPerEnd, 5)
        XCTAssertEqual(MatchFormat.classic.winThreshold, 30)
        XCTAssertEqual(MatchFormat.tournament.endsCount, 10)
        XCTAssertEqual(MatchFormat.tournament.arrowsPerEnd, 3)
        XCTAssertEqual(MatchFormat.tournament.winThreshold, 30)
        let m = Match(format: .classic, player1: .localGuest, player2: .localChallenger)
        XCTAssertEqual(m.totalArrowsPerPlayer, 30)
    }

    func testFivePinsFrom20To60Yards() {
        XCTAssertEqual(ArrowPhysics.pinDistancesYards, [20, 30, 40, 50, 60])
    }

    // MARK: - Wind

    func testWindComponents() {
        let right = Wind(headingRadians: .pi / 2, speedMetersPerSecond: 4)
        XCTAssertEqual(right.lateralComponent, 4, accuracy: 1e-12)
        XCTAssertEqual(right.headOnComponent, 0, accuracy: 1e-12)
        let left = Wind(headingRadians: -.pi / 2, speedMetersPerSecond: 4)
        XCTAssertEqual(left.lateralComponent, -4, accuracy: 1e-12)
        let head = Wind(headingRadians: 0, speedMetersPerSecond: 3)
        XCTAssertEqual(head.headOnComponent, 3, accuracy: 1e-12)
        XCTAssertEqual(head.lateralComponent, 0, accuracy: 1e-12)
        let diag = Wind(headingRadians: .pi / 4, speedMetersPerSecond: 2)
        XCTAssertEqual(diag.lateralComponent, 2.0.squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(diag.headOnComponent, 2.0.squareRoot(), accuracy: 1e-12)
    }

    func testCompassLabelEveryOctantAndWraparound() {
        let deg = { (d: Double) in Wind(headingRadians: d * .pi / 180, speedMetersPerSecond: 1).compassLabel }
        XCTAssertEqual(deg(0), "N")
        XCTAssertEqual(deg(45), "NE")
        XCTAssertEqual(deg(90), "E")
        XCTAssertEqual(deg(135), "SE")
        XCTAssertEqual(deg(180), "S")
        XCTAssertEqual(deg(225), "SW")
        XCTAssertEqual(deg(270), "W")
        XCTAssertEqual(deg(315), "NW")
        XCTAssertEqual(deg(22), "N")
        XCTAssertEqual(deg(23), "NE")
        XCTAssertEqual(deg(350), "N")
        XCTAssertEqual(deg(-90), "W", "negative headings normalise")
        XCTAssertEqual(deg(360 + 90), "E", "headings past a full turn normalise")
    }

    // MARK: - Physics

    private let calm = Wind(headingRadians: 0, speedMetersPerSecond: 0)

    func testChosenPinDoesNotAffectTrajectory() {
        let wind = Wind(headingRadians: .pi / 2, speedMetersPerSecond: 3)
        let hits = ArrowPhysics.pinDistancesYards.map {
            ArrowPhysics.computeHit(aimOffset: AimOffset(xMeters: 0.1, yMeters: -0.05),
                                    chosenPinYards: $0, targetDistanceMeters: 41, wind: wind)
        }
        XCTAssertTrue(hits.allSatisfy { $0 == hits[0] })
    }

    func testCloserThanBaselineHitsHighFurtherHitsLow() {
        let near = ArrowPhysics.computeHit(aimOffset: .init(xMeters: 0, yMeters: 0), chosenPinYards: 20,
                                           targetDistanceMeters: 20 * 0.9144, wind: calm)
        let far = ArrowPhysics.computeHit(aimOffset: .init(xMeters: 0, yMeters: 0), chosenPinYards: 60,
                                          targetDistanceMeters: 60 * 0.9144, wind: calm)
        XCTAssertGreaterThan(near.yMeters, 0.05)
        XCTAssertLessThan(far.yMeters, -0.1)
        XCTAssertEqual(near.xMeters, 0, accuracy: 1e-12)
    }

    func testSixtyYardPinCompensationLandsOnCentre() {
        let d = 60 * 0.9144
        let coeff = ArrowPhysics.gravity / (2 * ArrowPhysics.launchSpeed * ArrowPhysics.launchSpeed)
        let comp = coeff * d * (40 * 0.9144 - d)
        let hit = ArrowPhysics.computeHit(aimOffset: .init(xMeters: 0, yMeters: -comp), chosenPinYards: 60,
                                          targetDistanceMeters: d, wind: calm)
        XCTAssertLessThan(hit.radiusMeters, 1e-9)
    }

    func testHeadWindDropsArrowButTailWindDoesNotLiftIt() {
        let d = 40 * 0.9144
        let aim = AimOffset(xMeters: 0, yMeters: 0)
        let head = ArrowPhysics.computeHit(aimOffset: aim, chosenPinYards: 40, targetDistanceMeters: d,
                                           wind: Wind(headingRadians: 0, speedMetersPerSecond: 8))
        let tail = ArrowPhysics.computeHit(aimOffset: aim, chosenPinYards: 40, targetDistanceMeters: d,
                                           wind: Wind(headingRadians: .pi, speedMetersPerSecond: 8))
        let expectedDrop = 8 * ArrowPhysics.windDragFactor * 0.25 * (d / ArrowPhysics.launchSpeed)
        XCTAssertEqual(head.yMeters, -expectedDrop, accuracy: 1e-9)
        XCTAssertEqual(tail.yMeters, 0, accuracy: 1e-9)
    }

    func testLeftWindPushesLeftByDocumentedDrift() {
        let d = 30.0
        let hit = ArrowPhysics.computeHit(aimOffset: .init(xMeters: 0, yMeters: 0), chosenPinYards: 30,
                                          targetDistanceMeters: d,
                                          wind: Wind(headingRadians: -.pi / 2, speedMetersPerSecond: 5))
        XCTAssertEqual(hit.xMeters, -5 * ArrowPhysics.windDragFactor * d / ArrowPhysics.launchSpeed, accuracy: 1e-9)
    }

    func testTrajectoryStartsAtMuzzleAndEndsAtHit() {
        let wind = Wind(headingRadians: .pi / 2, speedMetersPerSecond: 4)
        let aim = AimOffset(xMeters: 0.02, yMeters: 0.1)
        let pts = ArrowPhysics.trajectory(aimOffset: aim, chosenPinYards: 30, targetDistanceMeters: 35,
                                          wind: wind, samples: 16)
        let hit = ArrowPhysics.computeHit(aimOffset: aim, chosenPinYards: 30, targetDistanceMeters: 35, wind: wind)
        XCTAssertEqual(pts.count, 16)
        XCTAssertEqual(pts[0].x, 0, accuracy: 1e-6)
        XCTAssertEqual(pts[0].y, 0, accuracy: 1e-6)
        XCTAssertEqual(pts[0].z, 0, accuracy: 1e-6)
        XCTAssertEqual(Double(pts.last!.x), hit.xMeters, accuracy: 1e-5)
        XCTAssertEqual(Double(pts.last!.y), hit.yMeters, accuracy: 1e-5)
        XCTAssertEqual(pts.last!.z, -35, accuracy: 1e-5)
        // Arrow travels away monotonically and rises before it falls.
        for i in 1..<pts.count { XCTAssertLessThan(pts[i].z, pts[i - 1].z) }
        XCTAssertGreaterThan(pts.map(\.y).max()!, max(pts.first!.y, pts.last!.y))
    }
}
