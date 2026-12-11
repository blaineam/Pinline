import Foundation

// Pure, fixed-step shot simulation shared bit-for-bit with the Rust core
// (`Tether/crates/shooter-core/src/sim.rs`). It is a function of
// (station, shot seed, ordered per-tick inputs) only: no wall clock, no
// system RNG, no libm transcendentals, so an iOS host, an iOS guest and the
// web client all reach the same Shot from the same recorded input script.
//
// `ShotEngine` (the live, Date()-driven engine) is untouched for Game Center /
// iMessage / pass-and-play. Cross-play matches drive this sim instead (see
// `ShotEngine.init(…, netSeed:)`) and ship the recorded `ShotSegment` script
// alongside the resulting Shot so the opponent can re-simulate and verify it.

/// Run-length segment of the per-tick input stream. `action` is applied on the
/// first tick of the segment only: 0 none, 1 begin draw, 2 release.
/// `aid` of 0 means "no change" (non-zero latches the chosen pin yards).
public struct ShotSegment: Codable, Sendable, Equatable {
    public var n: Int
    public var ax: Double
    public var ay: Double
    public var action: Int
    public var aid: Int
    public init(n: Int, ax: Double, ay: Double, action: Int, aid: Int) {
        self.n = n; self.ax = ax; self.ay = ay; self.action = action; self.aid = aid
    }

    /// Wire form used by the web client: `[n, ax, ay, action, aid]`.
    public var wireArray: [Double] { [Double(n), ax, ay, Double(action), Double(aid)] }
    public init?(wire a: [Double]) {
        // Untrusted peer input: `Int(Double)` traps on NaN / out-of-range
        // values, so range-check every field before converting.
        guard a.count == 5, a.allSatisfy({ $0.isFinite }),
              (0...Double(ShotNet.maxSegmentSteps)).contains(a[0]),
              abs(a[1]) <= 100, abs(a[2]) <= 100,
              (0...2).contains(a[3]),
              abs(a[4]) <= 1000 else { return nil }
        self.init(n: Int(a[0]), ax: a[1], ay: a[2], action: Int(a[3]), aid: Int(a[4]))
    }
}

/// Deterministic math (same algorithms as `dmath.rs`): only + − × / and floor.
enum DMath {
    static let log2e = 1.4426950408889634
    static let ln2Hi = 6.93147180369123816490e-01
    static let ln2Lo = 1.90821492927058770002e-10
    static let invFact: [Double] = [1.0, 1.0, 1.0 / 2.0, 1.0 / 6.0, 1.0 / 24.0, 1.0 / 120.0, 1.0 / 720.0, 1.0 / 5040.0,
                                    1.0 / 40320.0, 1.0 / 362880.0, 1.0 / 3628800.0, 1.0 / 39916800.0,
                                    1.0 / 479001600.0, 1.0 / 6227020800.0]

    static func exp(_ x: Double) -> Double {
        if x < -700.0 { return 0.0 }
        if x > 700.0 { return Double.infinity }
        let k = (x * log2e + 0.5).rounded(.down)
        let r = (x - k * ln2Hi) - k * ln2Lo
        var p = invFact[13]
        var i = 13
        while i > 0 { i -= 1; p = p * r + invFact[i] }
        return p * Double(bitPattern: UInt64(Int64(k) + 1023) << 52)
    }
}

/// Splitmix64 (matches `SeededRNG` and the Rust `Sm64`).
struct ShotRng {
    var state: UInt64
    init(_ seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0) }
}

public enum ShotNet {
    /// Fixed sim step, shared by every peer.
    public static let dt: Double = 1.0 / 60.0

    /// Upper bounds on a replayed input script (a remote peer controls it).
    /// 60 000 steps is ~16 minutes of sim time, far beyond any real shot.
    public static let maxSegmentSteps = 60_000
    public static let maxScriptSegments = 2_000

    /// Per-shot sway seed both peers derive from the match seed (`range::shot_seed`).
    public static func shotSeed(rangeSeed: UInt64, endIndex: Int, arrowIndex: Int,
                                slot: PlayerSlot, arrowsPerEnd: Int) -> UInt64 {
        let abs = UInt64(endIndex * arrowsPerEnd + arrowIndex)
        let k = (abs << 1) | (slot == .two ? 1 : 0)
        var r = ShotRng(rangeSeed &+ k &* 0xA24B_AED4_963E_E407)
        return r.next()
    }

    public static func shotSeed(for match: Match) -> UInt64 {
        shotSeed(rangeSeed: match.rangeSeed, endIndex: match.endIndex, arrowIndex: match.arrowIndex,
                 slot: match.currentShooter, arrowsPerEnd: match.format.arrowsPerEnd)
    }

    /// Deterministic shot id (the web derives the identical UUID).
    static func uuid(from seed: UInt64) -> UUID {
        var r = ShotRng(seed ^ 0x5555_AAAA_5555_AAAA)
        let hi = (r.next() & 0xFFFF_FFFF_FFFF_0FFF) | 0x0000_0000_0000_4000
        let lo = (r.next() & 0x3FFF_FFFF_FFFF_FFFF) | 0x8000_0000_0000_0000
        func h(_ v: UInt64, _ w: Int) -> String {
            let s = String(v, radix: 16, uppercase: true)
            return String(repeating: "0", count: max(0, w - s.count)) + s
        }
        let str = "\(h(hi >> 32, 8))-\(h((hi >> 16) & 0xFFFF, 4))-\(h(hi & 0xFFFF, 4))-\(h((lo >> 48) & 0xFFFF, 4))-\(h(lo & 0xFFFF_FFFF_FFFF, 12))"
        return UUID(uuidString: str) ?? UUID()
    }

    /// Aim inputs are quantised to 1 mm (what the web recorder sends).
    public static func quantise(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    /// Re-simulate a recorded script for one shot. Returns nil if it never fires.
    public static func replay(station: ShotStation, endIndex: Int, arrowIndex: Int,
                              seed: UInt64, script: [ShotSegment]) -> Shot? {
        guard script.count <= maxScriptSegments else { return nil }
        let sim = ShotSim(station: station, endIndex: endIndex, arrowIndex: arrowIndex, seed: seed)
        var totalSteps = 0
        outer: for seg in script {
            guard seg.n > 0 else { continue }
            totalSteps += min(seg.n, maxSegmentSteps)
            if totalSteps > maxSegmentSteps { return nil }   // CPU-exhaustion guard
            for i in 0..<seg.n {
                sim.step(ax: seg.ax, ay: seg.ay, action: i == 0 ? seg.action : 0, aid: seg.aid)
                if sim.stage == .fired { break outer }
            }
        }
        return sim.shot
    }
}

public final class ShotSim {
    public enum Stage: String, Sendable { case idle, raising, holding, fired, overheld }

    // Pinline constants (Ridgeshot differs; see DESIGN.md table).
    static let aimRamp = 0.3
    static let holdToOver = 6.0
    static let baseSway = 0.012
    static let swayGrowth = 0.040
    static let lagFresh = 4.0, lagSlope = 2.8, lagMin = 1.0

    public let station: ShotStation
    public let endIndex: Int
    public let arrowIndex: Int
    public private(set) var stage: Stage = .idle
    public private(set) var hold = 0.0
    public private(set) var sight: (x: Double, y: Double) = (0, 0)
    public private(set) var aimAdjust: (x: Double, y: Double) = (0, 0)
    public private(set) var shot: Shot?
    public private(set) var aid = 0

    private var aimProgress = 0.0
    public var drawProgress: Double { aimProgress }
    private var aimTarget: (x: Double, y: Double) = (0, 0)
    private var vel: (x: Double, y: Double) = (0, 0)
    private var pos: (x: Double, y: Double) = (0, 0)
    private var anchor: (x: Double, y: Double) = (0, 0)
    private var rng: ShotRng
    private let seed: UInt64
    private let dt = ShotNet.dt

    public init(station: ShotStation, endIndex: Int, arrowIndex: Int, seed: UInt64) {
        self.station = station
        self.endIndex = endIndex
        self.arrowIndex = arrowIndex
        self.seed = seed
        self.rng = ShotRng(seed)
    }

    /// One tick. `action`: 0 none, 1 begin, 2 release; applied before the tick advances.
    @discardableResult
    public func step(ax: Double, ay: Double, action: Int, aid aidYards: Int) -> Bool {
        aimTarget = (ax, ay)
        if aidYards != 0 { aid = aidYards }
        if action == 1 { begin() } else if action == 2 { release() }
        tick()
        return stage == .fired
    }

    private func unitDir() -> (Double, Double) {
        while true {
            let x = rng.unit() * 2.0 - 1.0
            let y = rng.unit() * 2.0 - 1.0
            let r2 = x * x + y * y
            if r2 > 1e-4 && r2 <= 1.0 { let r = r2.squareRoot(); return (x / r, y / r) }
        }
    }

    private func gaussian() -> Double {
        var s = 0.0
        for _ in 0..<12 { s += rng.unit() }
        return s - 6.0
    }

    private func begin() {
        if stage != .idle { return }
        aimProgress = 0.0; hold = 0.0
        let mag = 0.04 + 0.04 * rng.unit()
        let (dx, dy) = unitDir()
        anchor = (mag * dx, mag * dy)
        pos = anchor; vel = (0, 0); sight = pos
        stage = .raising
    }

    private func release() {
        switch stage {
        case .holding, .overheld: finalize()
        case .raising: stage = .idle
        default: break
        }
    }

    private func tick() {
        switch stage {
        case .idle, .fired: break
        case .raising:
            aimProgress = min(1.0, aimProgress + dt / Self.aimRamp)
            if aimProgress >= 1.0 { stage = .holding; hold = 0.0 }
        case .holding:
            hold += dt
            sight = swayStep(hold)
            aimLag()
            if hold >= Self.holdToOver { stage = .overheld }
        case .overheld:
            hold += dt
            sight = swayStep(hold)
            aimLag()
            if hold >= Self.holdToOver + 1.0 { finalize() }
        }
    }

    private func aimLag() {
        let n = hold / Self.holdToOver
        let fatigue = n < 1.0 ? n : 1.0 + (n - 1.0) * 2.0
        let stiffness = max(Self.lagMin, Self.lagFresh - fatigue * Self.lagSlope)
        let dx = aimTarget.x - aimAdjust.x
        let dy = aimTarget.y - aimAdjust.y
        let k = 1.0 - DMath.exp(-stiffness * dt)
        aimAdjust = (aimAdjust.x + dx * k, aimAdjust.y + dy * k)
    }

    private func swayStep(_ hold: Double) -> (x: Double, y: Double) {
        let n = hold / Self.holdToOver
        let fatigue = n < 1.0 ? n : 1.0 + (n - 1.0) * 3.0
        let amplitude = Self.baseSway + fatigue * Self.swayGrowth * hold
        let stiffness = max(0.3, 2.4 - fatigue * 2.0)
        let damping = 1.0
        let ix = gaussian() * amplitude * 1.5
        let iy = gaussian() * amplitude * 1.5
        let jerkRate = 0.05 + fatigue * 0.45
        let jerkP = 1.0 - DMath.exp(-jerkRate * dt)
        var jx = 0.0, jy = 0.0
        if rng.unit() < jerkP {
            let (dx, dy) = unitDir()
            let m = amplitude * (1.0 + fatigue * 3.0)
            jx = m * dx; jy = m * dy
        }
        let rx = (anchor.x - pos.x) * stiffness
        let ry = (anchor.y - pos.y) * stiffness
        let drx = -vel.x * damping
        let dry = -vel.y * damping
        vel.x += (((rx + drx) + ix) + jx) * dt
        vel.y += (((ry + dry) + iy) + jy) * dt
        pos.x += vel.x * dt
        pos.y += vel.y * dt
        let maxOff = max(amplitude * 4.0, 0.6)
        let mag = (pos.x * pos.x + pos.y * pos.y).squareRoot()
        if mag > maxOff { pos = (pos.x / mag * maxOff, pos.y / mag * maxOff) }
        return pos
    }

    private func finalize() {
        let aim = AimOffset(xMeters: aimAdjust.x + sight.x, yMeters: aimAdjust.y + sight.y)
        let pin = aid != 0 ? aid : 40
        let hit = ArrowPhysics.computeHit(aimOffset: aim, chosenPinYards: pin,
                                          targetDistanceMeters: station.distanceMeters, wind: station.wind)
        shot = Shot(id: ShotNet.uuid(from: seed), endIndex: endIndex, arrowIndex: arrowIndex,
                    station: station, chosenPinYards: pin, aimOffset: aim, hitPoint: hit,
                    score: Scoring.score(hit: hit, target: station.target), holdSeconds: hold)
        stage = .fired
    }
}
