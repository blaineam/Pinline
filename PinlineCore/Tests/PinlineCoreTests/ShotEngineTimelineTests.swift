//
//  ShotEngineTimelineTests.swift
//  PinlineCoreTests
//
//  Drives ShotEngine's draw → full draw → overdraw → auto-release timeline
//  with a manual clock (the internal `now` seam) so the 6 s / 7 s rules are
//  asserted exactly, with no sleeping.
//

import XCTest
@testable import PinlineCore

@MainActor
final class ShotEngineTimelineTests: XCTestCase {

    private final class ManualClock {
        var t = Date(timeIntervalSinceReferenceDate: 1_000_000)
        func advance(_ s: Double) { t = t.addingTimeInterval(s) }
    }

    private func makeEngine(target: TargetKind = .olympic,
                            wind: Wind = Wind(headingRadians: 0, speedMetersPerSecond: 0),
                            distance: Double = 40 * 0.9144) -> (ShotEngine, ManualClock) {
        let station = ShotStation(distanceMeters: distance, target: target, wind: wind, sceneTheme: .alpineMeadow)
        let engine = ShotEngine(station: station, endIndex: 1, arrowIndex: 2)
        let clock = ManualClock()
        engine.now = { clock.t }
        return (engine, clock)
    }

    func testDrawReachesFullDrawAfterDrawDuration() {
        let (engine, clock) = makeEngine()
        engine.beginDraw()
        clock.advance(0.1)
        engine.tick()
        guard case .drawing(let p) = engine.stage else { return XCTFail("expected drawing, got \(engine.stage)") }
        XCTAssertEqual(p, 0.1 / DrawConfig.default.drawDuration, accuracy: 1e-9)
        clock.advance(0.25)   // past the 0.3 s draw
        engine.tick()
        XCTAssertEqual(engine.stage, .fullDraw(holdSeconds: 0))
        clock.advance(1.5)
        engine.tick()
        XCTAssertEqual(engine.stage, .fullDraw(holdSeconds: 1.5))
        XCTAssertEqual(engine.holdSeconds, 1.5, accuracy: 1e-9)
    }

    func testHoldingPastSixSecondsOverdrawsThenAutoReleasesAtSeven() {
        let (engine, clock) = makeEngine()
        engine.beginDraw()
        clock.advance(0.5); engine.tick()               // → fullDraw
        for _ in 0..<59 { clock.advance(0.1); engine.tick() }   // 5.9 s held
        guard case .fullDraw = engine.stage else { return XCTFail("still holding at 5.9 s, got \(engine.stage)") }
        clock.advance(0.2); engine.tick()               // 6.1 s
        XCTAssertEqual(engine.stage, .overdraw)
        XCTAssertNil(engine.completedShot, "overdraw is a warning, not yet a shot")
        for _ in 0..<8 { clock.advance(0.1); engine.tick() }    // 6.9 s
        XCTAssertEqual(engine.stage, .overdraw)
        XCTAssertNil(engine.completedShot)
        clock.advance(0.2); engine.tick()               // 7.1 s → auto-release
        XCTAssertEqual(engine.stage, .released)
        let shot = try? XCTUnwrap(engine.completedShot)
        XCTAssertEqual(shot?.holdSeconds ?? 0, 7.1, accuracy: 1e-6)
        XCTAssertEqual(shot?.endIndex, 1)
        XCTAssertEqual(shot?.arrowIndex, 2)
        // Further ticks after release do nothing.
        clock.advance(1); engine.tick()
        XCTAssertEqual(engine.stage, .released)
        XCTAssertNil(engine.release(), "a released arrow can't be released again")
    }

    func testChosenPinIsCarriedIntoShotAndDefaultsTo40() {
        let (engine, clock) = makeEngine()
        XCTAssertNil(engine.chosenPinYards, "no pin is pre-selected")
        engine.beginDraw()
        clock.advance(0.5); engine.tick()
        engine.chosenPinYards = 50
        XCTAssertEqual(engine.release()?.chosenPinYards, 50)

        let (other, c2) = makeEngine()
        other.beginDraw()
        c2.advance(0.5); other.tick()
        XCTAssertEqual(other.release()?.chosenPinYards, 40)
    }

    func testReleasedShotIsScoredFromAimAndSway() {
        let wind = Wind(headingRadians: .pi / 2, speedMetersPerSecond: 3)
        let (engine, clock) = makeEngine(wind: wind, distance: 30)
        engine.beginDraw()
        clock.advance(0.5); engine.tick()
        let shot = try! XCTUnwrap(engine.release())
        // The shot's aim is the sway offset (no drag) and the hit/score are
        // exactly what the physics + scoring would compute for that aim.
        XCTAssertEqual(shot.aimOffset.xMeters, engine.sightOffset.x, accuracy: 1e-12)
        XCTAssertEqual(shot.aimOffset.yMeters, engine.sightOffset.y, accuracy: 1e-12)
        let hit = ArrowPhysics.computeHit(aimOffset: shot.aimOffset, chosenPinYards: 40,
                                          targetDistanceMeters: 30, wind: wind)
        XCTAssertEqual(shot.hitPoint, hit)
        XCTAssertEqual(shot.score, Scoring.score(hit: hit, target: .olympic))
    }

    func testAimAdjustFollowsTargetWithLagWhileHolding() {
        let (engine, clock) = makeEngine()
        engine.beginDraw()
        clock.advance(0.5); engine.tick()
        engine.aimAdjustTarget = SIMD2(0.2, -0.1)
        clock.advance(0.05); engine.tick()
        // Moved toward the target but not all the way (inertia).
        XCTAssertGreaterThan(engine.aimAdjust.x, 0)
        XCTAssertLessThan(engine.aimAdjust.x, 0.2)
        XCTAssertLessThan(engine.aimAdjust.y, 0)
        XCTAssertGreaterThan(engine.aimAdjust.y, -0.1)
        for _ in 0..<40 { clock.advance(0.05); engine.tick() }
        XCTAssertEqual(engine.aimAdjust.x, 0.2, accuracy: 0.005)
        XCTAssertEqual(engine.aimAdjust.y, -0.1, accuracy: 0.005)
        // Release adds the aim adjust to the sway.
        let shot = try! XCTUnwrap(engine.release())
        XCTAssertEqual(shot.aimOffset.xMeters, engine.aimAdjust.x + engine.sightOffset.x, accuracy: 1e-12)
    }

    func testBeginDrawIsIgnoredUnlessIdle() {
        let (engine, clock) = makeEngine()
        engine.beginDraw()
        clock.advance(0.5); engine.tick()
        engine.beginDraw()   // already at full draw — no restart
        guard case .fullDraw = engine.stage else { return XCTFail("beginDraw restarted a drawn bow") }
    }
}
