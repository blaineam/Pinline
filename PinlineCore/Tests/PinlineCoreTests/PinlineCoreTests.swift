import XCTest
@testable import PinlineCore

final class PinlineCoreTests: XCTestCase {

    func testOlympicBullseyeScoresTen() {
        let hit = HitPoint(xMeters: 0, yMeters: 0)
        XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: hit.radiusMeters), 10)
    }

    func testOlympicEdgeIsOne() {
        XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: 0.59), 1)
        XCTAssertEqual(Scoring.olympicScore(hitRadiusMeters: 0.62), 0)
    }

    func testAnimalKillZoneSpotIsEleven() {
        let r = TargetKind.foamWhitetail.hitDiameterMeters * 0.04
        XCTAssertEqual(Scoring.animalScore(hitRadiusMeters: r, target: .foamWhitetail), 11)
    }

    func testAnimalOffTargetIsZero() {
        let r = TargetKind.foamElk.hitDiameterMeters + 0.1
        XCTAssertEqual(Scoring.animalScore(hitRadiusMeters: r, target: .foamElk), 0)
    }

    /// Continuous bow-angle model: the bow is calibrated against the fixed
    /// 40yd baseline, so a zero-aim shot in calm wind lands dead-centre at
    /// the baseline distance — and at any other distance the player must
    /// compensate by the documented (g/2v²)·d·(40yd_m − d) drop differential.
    /// (Earlier versions of this test assumed the pre-1.0 pin-snapping model
    /// where `chosenPinYards` re-zeroed the trajectory; that parameter is now
    /// deliberately ignored by `computeHit`.)
    func testPhysicsBaselineDistanceHitsCenterInCalm() {
        let calm = Wind(headingRadians: 0, speedMetersPerSecond: 0)
        let baseline = 40.0 * 0.9144 // 40yd baseline in metres
        let hit = ArrowPhysics.computeHit(
            aimOffset: AimOffset(xMeters: 0, yMeters: 0),
            chosenPinYards: 40,
            targetDistanceMeters: baseline,
            wind: calm
        )
        XCTAssertLessThan(hit.radiusMeters, 0.001) // exact at the baseline

        // Off-baseline: compensating the aim by the documented drop
        // differential must bring the arrow back to centre.
        let d = 27.43
        let coeff = ArrowPhysics.gravity / (2 * ArrowPhysics.launchSpeed * ArrowPhysics.launchSpeed)
        let compensation = coeff * d * (baseline - d)
        let compensated = ArrowPhysics.computeHit(
            aimOffset: AimOffset(xMeters: 0, yMeters: -compensation),
            chosenPinYards: 30,
            targetDistanceMeters: d,
            wind: calm
        )
        XCTAssertLessThan(compensated.radiusMeters, 0.001)
    }

    func testPhysicsCrosswindPushesArrow() {
        let crosswind = Wind(headingRadians: .pi / 2, speedMetersPerSecond: 8)
        let hit = ArrowPhysics.computeHit(
            aimOffset: AimOffset(xMeters: 0, yMeters: 0),
            chosenPinYards: 30,
            targetDistanceMeters: 27.43,
            wind: crosswind
        )
        XCTAssertGreaterThan(hit.xMeters, 0.05)
    }

    /// Regression: a strong breeze (5 m/s ≈ 11 mph) at 16m must not blow the
    /// arrow off a 1.22m olympic target. Earlier the bug produced ~1m of drift.
    /// At the game-tuned launch speed (55 m/s) and windDragFactor 0.30,
    /// 5 m/s × 0.30 × (16/55) ≈ 0.44m. That's enough to push the arrow off
    /// the 10-ring but it must still land somewhere on the 0.61m-radius face.
    func testRealisticBreezeDoesNotBlowArrowOffTarget() {
        let breeze = Wind(headingRadians: .pi / 2, speedMetersPerSecond: 5)
        let hit = ArrowPhysics.computeHit(
            aimOffset: AimOffset(xMeters: 0, yMeters: 0),
            chosenPinYards: 20,
            targetDistanceMeters: 16.0,
            wind: breeze
        )
        // Target radius is 0.61m. Drift should still keep the arrow on the face.
        XCTAssertLessThan(abs(hit.xMeters), 0.60, "5 m/s crosswind drifted arrow \(hit.xMeters)m at 16m")
    }

    /// The trajectory's final point MUST equal the computed hit point. If they
    /// disagree, the user sees an arrow land somewhere and get scored elsewhere.
    func testTrajectoryEndsAtComputedHitPoint() {
        let wind = Wind(headingRadians: .pi / 3, speedMetersPerSecond: 4)
        let aim = AimOffset(xMeters: 0.10, yMeters: -0.05)
        let hit = ArrowPhysics.computeHit(
            aimOffset: aim,
            chosenPinYards: 30,
            targetDistanceMeters: 22.0,
            wind: wind
        )
        let traj = ArrowPhysics.trajectory(
            aimOffset: aim,
            chosenPinYards: 30,
            targetDistanceMeters: 22.0,
            wind: wind,
            samples: 16
        )
        let last = traj.last!
        XCTAssertEqual(Double(last.x), hit.xMeters, accuracy: 0.001, "trajectory end x \(last.x) != computed hit \(hit.xMeters)")
        XCTAssertEqual(Double(last.y), hit.yMeters, accuracy: 0.001, "trajectory end y \(last.y) != computed hit \(hit.yMeters)")
    }

    /// A focused (correctly compensated) shot in calm wind scores ≥9 at a
    /// short station. Under the continuous bow-angle model "focused" means
    /// the player aligned the right pin — i.e. aim.y cancels the drop
    /// differential between the station distance and the 40yd baseline.
    /// (Zero-aim at 20yd is intentionally HIGH by ~21cm — that's the skill
    /// mechanic — so the old zero-aim expectation of ≥9 was a test bug.)
    func testFocusedShotInCalmWindHitsHighScore() {
        let calm = Wind(headingRadians: 0, speedMetersPerSecond: 0)
        let d = 18.29 // 20yd station
        let baseline = 40.0 * 0.9144
        let coeff = ArrowPhysics.gravity / (2 * ArrowPhysics.launchSpeed * ArrowPhysics.launchSpeed)
        let compensation = coeff * d * (baseline - d)
        // A real player lands within ~±2cm of the perfect pin alignment.
        let hit = ArrowPhysics.computeHit(
            aimOffset: AimOffset(xMeters: 0.01, yMeters: -compensation + 0.02),
            chosenPinYards: 20,
            targetDistanceMeters: d,
            wind: calm
        )
        let score = Scoring.olympicScore(hitRadiusMeters: hit.radiusMeters)
        XCTAssertGreaterThanOrEqual(score, 9, "focused calm shot scored only \(score)")
    }

    func testMatchEngineRecordsAndAdvances() {
        var match = Match(
            format: .quickfire,
            player1: .localGuest,
            player2: .localChallenger,
            rangeSeed: 42
        )
        let station = MatchEngine.currentStation(for: match)!
        let shot = Shot(
            endIndex: 0,
            arrowIndex: 0,
            station: station,
            chosenPinYards: 30,
            aimOffset: AimOffset(xMeters: 0, yMeters: 0),
            hitPoint: HitPoint(xMeters: 0, yMeters: 0),
            score: 10,
            holdSeconds: 1.5
        )
        match = MatchEngine.recordShot(shot, in: match)
        XCTAssertEqual(match.score(for: .one), 10)
        XCTAssertEqual(match.currentShooter, .two)
        XCTAssertEqual(match.arrowIndex, 0) // p2 still on arrow 0 of end 0
    }

    func testDeterministicRangeGeneratesSameStations() {
        let m1 = Match(format: .classic, player1: .localGuest, player2: .localChallenger, rangeSeed: 12345)
        let m2 = Match(format: .classic, player1: .localGuest, player2: .localChallenger, rangeSeed: 12345)
        let s1 = RangeBuilder.stations(for: m1)
        let s2 = RangeBuilder.stations(for: m2)
        XCTAssertEqual(s1, s2)
    }
}
