import Foundation
import Combine
import simd

/// Owns the live state for ONE arrow: draw stage, sway, wind, and produces the final Shot record.
/// SwiftUI observes this and the SceneKit layer reads sway + aim to drive the visual.
@MainActor
public final class ShotEngine: ObservableObject {

    public let station: ShotStation
    public let endIndex: Int
    public let arrowIndex: Int
    private let config: DrawConfig
    private let sway = SwayCalculator()

    @Published public private(set) var stage: DrawStage = .idle
    @Published public private(set) var holdSeconds: Double = 0
    @Published public private(set) var sightOffset: SIMD2<Double> = .zero
    @Published public private(set) var completedShot: Shot?
    /// Where the bow is *actually* pointing right now — laggy follower of `aimAdjustTarget`.
    @Published public private(set) var aimAdjust: SIMD2<Double> = .zero
    /// What the player is *trying* to aim at via finger drag. The bow follows this with inertia
    /// so the reticle feels heavy — you're fighting a drawn compound bow, not nudging a cursor.
    public var aimAdjustTarget: SIMD2<Double> = .zero
    /// `nil` until the player explicitly taps a pin. Earlier this defaulted
    /// to 20yd which meant the 20yd pin always glowed as if it were the
    /// "correct" choice — but for a 40yd target the player needs the 40yd
    /// pin. With this Optional, no pin highlights on first draw; the player
    /// must read the HUD distance and tap the matching pin. Falls back to
    /// 20yd inside `finalizeShot` so a hot-trigger release still has a
    /// trajectory (which will almost certainly miss).
    @Published public var chosenPinYards: Int?

    private var drawProgress: Double = 0
    private var lastTick: Date?

    // MARK: Deterministic (cross-play) mode
    // When `deterministicSeed` is set the engine does not use the wall-clock
    // dt or the system RNG: it accumulates real time into fixed 1/60 s steps
    // of the pure `ShotSim` and records every step as a run-length
    // `ShotSegment` script. Anyone holding the station + seed + script (iOS
    // peer or the web client) re-simulates the identical Shot.
    private var sim: ShotSim?
    private var accumulator: Double = 0
    private var simStep = 0
    private var sampledAim: (Double, Double) = (0, 0)
    private var sentAid = 0
    /// Input recording for the current shot; empty unless deterministic.
    public private(set) var recordedScript: [ShotSegment] = []
    public var isDeterministic: Bool { sim != nil }
    /// Time source for `tick()`'s dt measurement. Production always uses
    /// the wall clock; tests swap in a manual clock so the draw → hold →
    /// overdraw timeline is driven deterministically without sleeping.
    var now: () -> Date = Date.init

    public init(
        station: ShotStation,
        endIndex: Int,
        arrowIndex: Int,
        config: DrawConfig = .default,
        deterministicSeed: UInt64? = nil
    ) {
        self.station = station
        self.endIndex = endIndex
        self.arrowIndex = arrowIndex
        self.config = config
        // Pin starts UNSELECTED. The player must read the HUD distance
        // and tap the matching pin on the on-screen picker. No pin gets
        // an auto-highlight, so the player can't just trust whatever's
        // glowing — they have to make the call themselves.
        self.chosenPinYards = nil
        if let seed = deterministicSeed {
            sim = ShotSim(station: station, endIndex: endIndex, arrowIndex: arrowIndex, seed: seed)
        }
    }

    // MARK: - Input

    public func beginDraw() {
        guard case .idle = stage else { return }
        if sim != nil {
            lastTick = now()
            stepSim(action: 1)
            return
        }
        drawProgress = 0
        holdSeconds = 0
        sway.reset()
        // Seed sightOffset to the sway's anchor offset RIGHT NOW so that an
        // instant tap-release shot has the random anchor offset applied —
        // sway.step() only runs during .fullDraw ticks, and the player can
        // release on the .drawing → .fullDraw transition tick BEFORE any
        // .fullDraw tick happens. Previously sightOffset stayed at .zero
        // in that case → arrow lands at exact bullseye every time, which
        // is what reproduced "tap and immediate release = bullseye" in
        // the user's testing.
        sightOffset = sway.currentOffset
        stage = .drawing(power: 0)
        lastTick = now()
    }

    @discardableResult
    public func release() -> Shot? {
        defer { lastTick = nil }
        if sim != nil { return releaseDeterministic() }
        switch stage {
        case .fullDraw, .overdraw:
            let shot = finalizeShot()
            completedShot = shot
            return shot
        case .drawing:
            stage = .idle
            return nil
        case .idle, .released:
            return nil
        }
    }

    /// Drive the simulation forward — called from a CADisplayLink or Timer.
    public func tick() {
        if sim != nil { tickDeterministic(); return }
        let now = self.now()
        guard let last = lastTick else { lastTick = now; return }
        let dt = now.timeIntervalSince(last)
        lastTick = now
        switch stage {
        case .idle, .released:
            break
        case .drawing:
            drawProgress = min(1.0, drawProgress + dt / config.drawDuration)
            stage = drawProgress >= 1.0
                ? .fullDraw(holdSeconds: 0)
                : .drawing(power: drawProgress)
        case .fullDraw:
            holdSeconds += dt
            sightOffset = sway.step(dt: dt, holdSeconds: holdSeconds)
            applyAimLag(dt: dt)
            if holdSeconds >= config.holdToOverdraw {
                stage = .overdraw
            } else {
                stage = .fullDraw(holdSeconds: holdSeconds)
            }
        case .overdraw:
            holdSeconds += dt
            sightOffset = sway.step(dt: dt, holdSeconds: holdSeconds)
            applyAimLag(dt: dt)
            // Auto-release after 1.0s of overdraw.
            if holdSeconds >= config.holdToOverdraw + 1.0 {
                completedShot = finalizeShot()
            }
        }
    }

    /// Inertia model: actual aim is a critically-damped follower of the target. Stiffness
    /// decreases with hold time, so adjustments take noticeably longer the more fatigued
    /// the shooter gets.
    private func applyAimLag(dt: Double) {
        let normalized = holdSeconds / config.holdToOverdraw
        let fatigue = normalized < 1 ? normalized : (1 + (normalized - 1) * 2.0)
        // Stiffness 4.0 fresh → 1.2 at overdraw. Lower = more sluggish.
        let stiffness = max(1.0, 4.0 - fatigue * 2.8)
        let dx = aimAdjustTarget.x - aimAdjust.x
        let dy = aimAdjustTarget.y - aimAdjust.y
        let k = 1 - exp(-stiffness * dt)
        aimAdjust = SIMD2<Double>(
            x: aimAdjust.x + dx * k,
            y: aimAdjust.y + dy * k
        )
    }

    // MARK: - Deterministic stepping

    private func releaseDeterministic() -> Shot? {
        guard let sim else { return nil }
        switch sim.stage {
        case .holding, .overheld, .raising:
            stepSim(action: 2)
            return completedShot
        default:
            return nil
        }
    }

    private func tickDeterministic() {
        guard let sim else { return }
        let t = now()
        guard let last = lastTick else { lastTick = t; return }
        accumulator = min(accumulator + t.timeIntervalSince(last), 0.25)
        lastTick = t
        while accumulator >= ShotNet.dt {
            accumulator -= ShotNet.dt
            if sim.stage == .idle || sim.stage == .fired { accumulator = 0; break }
            stepSim(action: 0)
        }
    }

    /// One recorded sim step (aim sampled at 20 Hz, quantised to 1 mm).
    private func stepSim(action: Int) {
        guard let sim, sim.stage != .fired else { return }
        if simStep % 3 == 0 {
            sampledAim = (ShotNet.quantise(aimAdjustTarget.x), ShotNet.quantise(aimAdjustTarget.y))
        }
        simStep += 1
        let pin = chosenPinYards ?? 0
        let aid = pin != sentAid ? pin : 0
        if aid != 0 { sentAid = aid }
        if action == 0, aid == 0, let l = recordedScript.last, l.ax == sampledAim.0, l.ay == sampledAim.1, l.aid == 0 {
            recordedScript[recordedScript.count - 1].n += 1
        } else {
            recordedScript.append(ShotSegment(n: 1, ax: sampledAim.0, ay: sampledAim.1, action: action, aid: aid))
        }
        sim.step(ax: sampledAim.0, ay: sampledAim.1, action: action, aid: aid)
        holdSeconds = sim.hold
        sightOffset = SIMD2(sim.sight.x, sim.sight.y)
        aimAdjust = SIMD2(sim.aimAdjust.x, sim.aimAdjust.y)
        switch sim.stage {
        case .idle: stage = .idle
        case .raising: stage = .drawing(power: sim.drawProgress)
        case .holding: stage = .fullDraw(holdSeconds: sim.hold)
        case .overheld: stage = .overdraw
        case .fired:
            completedShot = sim.shot
            stage = .released
        }
    }

    // MARK: - Resolution

    private func finalizeShot() -> Shot {
        let aim = AimOffset(
            xMeters: aimAdjust.x + sightOffset.x,
            yMeters: aimAdjust.y + sightOffset.y
        )
        // chosenPin no longer affects trajectory (continuous model with
        // fixed 40yd baseline). Record 40 in the Shot for legacy
        // compatibility — display tools that show the pin distance can
        // still infer which pin the player aligned from aim.y if needed.
        let effectivePin = chosenPinYards ?? 40
        let hit = ArrowPhysics.computeHit(
            aimOffset: aim,
            chosenPinYards: effectivePin,
            targetDistanceMeters: station.distanceMeters,
            wind: station.wind
        )
        let score = Scoring.score(hit: hit, target: station.target)
        let shot = Shot(
            endIndex: endIndex,
            arrowIndex: arrowIndex,
            station: station,
            chosenPinYards: effectivePin,
            aimOffset: aim,
            hitPoint: hit,
            score: score,
            holdSeconds: holdSeconds
        )
        stage = .released
        return shot
    }
}
