//
//  ShotEngineTests.swift
//  PinlineCoreTests
//
//  Hermetic tests for the live shot loop: SwayCalculator invariants and the
//  ShotEngine draw → hold → release state machine. No UI, no timers beyond
//  ShotEngine's own Date()-based tick (driven in a tight bounded loop with a
//  near-instant DrawConfig so the whole cycle finishes in milliseconds).
//

import XCTest
@testable import PinlineCore

final class ShotEngineTests: XCTestCase {

    private static func station() -> ShotStation {
        ShotStation(
            distanceMeters: 40.0 * 0.9144,
            target: .olympic,
            wind: Wind(headingRadians: 0, speedMetersPerSecond: 0),
            sceneTheme: .alpineMeadow
        )
    }

    // MARK: - SwayCalculator invariants

    /// reset() must pick a per-shot anchor 4–8 cm off the bullseye (the
    /// "instant tap-release can't score 10" rule) and start the position there.
    func testSwayResetPicksAnchorWithinConfiguredBand() {
        let sway = SwayCalculator()
        for _ in 0..<50 {
            sway.reset()
            let mag = (sway.currentOffset.x * sway.currentOffset.x
                       + sway.currentOffset.y * sway.currentOffset.y).squareRoot()
            XCTAssertGreaterThanOrEqual(mag, 0.04 - 1e-9)
            XCTAssertLessThanOrEqual(mag, 0.08 + 1e-9)
        }
    }

    /// The random walk must stay finite and inside the documented clamp
    /// (max(amplitude*4, 0.6) — 0.6 dominates for short holds). Runs 12
    /// simulated seconds, well past overdraw, so the fatigue ramp AND the
    /// Poisson muscle-jerk branch both execute (expected jerk count ≈ 7;
    /// the chance of zero jerks in a run is < 0.1%).
    func testSwayStepStaysFiniteAndClampedThroughOverdraw() {
        let sway = SwayCalculator()
        sway.reset()
        var hold = 0.0
        let dt = 1.0 / 60.0
        for step in 0..<720 {   // 12 simulated seconds at full draw
            hold += dt
            let p = sway.step(dt: dt, holdSeconds: hold)
            XCTAssertTrue(p.x.isFinite && p.y.isFinite)
            let mag = (p.x * p.x + p.y * p.y).squareRoot()
            // Inside the first 2s the 0.6 m floor dominates the clamp; past
            // overdraw the amplitude term grows, so use the loose bound.
            XCTAssertLessThanOrEqual(mag, step < 120 ? 0.6 + 1e-6 : 5.0)
        }
    }

    // MARK: - ShotEngine state machine

    @MainActor
    func testBeginDrawSeedsAnchorOffsetAndEntersDrawing() {
        let engine = ShotEngine(station: Self.station(), endIndex: 0, arrowIndex: 0)
        XCTAssertEqual(engine.stage, .idle)
        engine.beginDraw()
        XCTAssertEqual(engine.stage, .drawing(power: 0))
        // sightOffset must already carry the sway anchor (non-zero) so an
        // instant release can't land a perfect bullseye.
        let mag = (engine.sightOffset.x * engine.sightOffset.x
                   + engine.sightOffset.y * engine.sightOffset.y).squareRoot()
        XCTAssertGreaterThan(mag, 0.0)
    }

    @MainActor
    func testReleaseWhileStillDrawingCancelsShot() {
        let engine = ShotEngine(station: Self.station(), endIndex: 0, arrowIndex: 0)
        engine.beginDraw()
        let shot = engine.release()
        XCTAssertNil(shot, "Releasing before full draw is a let-down, not a shot")
        XCTAssertEqual(engine.stage, .idle)
        XCTAssertNil(engine.completedShot)
    }

    @MainActor
    func testFullCycleProducesScoredShot() {
        // Near-instant draw so the bounded tick loop reaches full draw fast.
        let config = DrawConfig(drawDuration: 0.0005)
        let engine = ShotEngine(station: Self.station(), endIndex: 2, arrowIndex: 1, config: config)
        engine.beginDraw()
        var spins = 0
        while case .drawing = engine.stage {
            usleep(300)      // give Date()-based dt something to measure
            engine.tick()
            spins += 1
            XCTAssertLessThan(spins, 10_000, "never reached full draw")
        }
        guard case .fullDraw = engine.stage else {
            return XCTFail("expected fullDraw, got \(engine.stage)")
        }
        guard let shot = engine.release() else {
            return XCTFail("release at full draw must produce a Shot")
        }
        XCTAssertEqual(shot.endIndex, 2)
        XCTAssertEqual(shot.arrowIndex, 1)
        XCTAssertGreaterThanOrEqual(shot.score, 0)
        XCTAssertEqual(engine.completedShot, shot)
    }
}
