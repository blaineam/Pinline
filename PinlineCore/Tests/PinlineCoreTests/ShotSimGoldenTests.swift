import XCTest
@testable import PinlineCore

/// Bit-for-bit parity of the pure fixed-step sim with the Rust core
/// (`Tether/crates/shooter-core/tests/golden.json`, trimmed to Pinline).
final class ShotSimGoldenTests: XCTestCase {

    struct Seg: Codable { var n: Int; var ax: Double; var ay: Double; var action: Int; var aid: Int }
    struct Trace: Codable { var step: Int; var stage: String; var hold: Double; var sx: Double; var sy: Double; var mx: Double; var my: Double }
    struct SG: Codable {
        var seed: String; var end: Int; var shot: Int; var stationJson: String
        var script: [Seg]; var trace: [Trace]; var fired: Bool
        var hit: [Double]; var aim: [Double]; var score: Int; var hold: Double; var aid: Int; var finalStage: String
    }
    struct PS: Codable { var slotTwo: Bool; var shot: SG; var shotJson: String; var afterJson: String? }
    struct PT: Codable { var initialJson: String; var steps: [PS] }
    struct DM: Codable { var x: Double; var exp: Double }
    struct MG: Codable { var seed: String; var matchJson: String; var stationsJson: String }
    struct Golden: Codable { var dmath: [DM]; var shots: [SG]; var playthroughs: [PT]; var matches: [MG] }

    private func golden() throws -> Golden {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "shooter-golden-pinline", withExtension: "json", subdirectory: "Resources")
                                ?? Bundle.module.url(forResource: "shooter-golden-pinline", withExtension: "json"))
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }

    func testDexpBitsMatchRust() throws {
        for d in try golden().dmath {
            XCTAssertEqual(DMath.exp(d.x).bitPattern, d.exp.bitPattern, "exp(\(d.x))")
        }
    }

    private func runShot(_ sg: SG) throws -> (ShotSim, Int) {
        let station = try JSONDecoder().decode(ShotStation.self, from: Data(sg.stationJson.utf8))
        let seed = try XCTUnwrap(UInt64(sg.seed))
        let sim = ShotSim(station: station, endIndex: sg.end, arrowIndex: sg.shot, seed: seed)
        var step = 0, ti = 0
        outer: for seg in sg.script {
            for i in 0..<seg.n {
                sim.step(ax: seg.ax, ay: seg.ay, action: i == 0 ? seg.action : 0, aid: seg.aid)
                if ti < sg.trace.count, sg.trace[ti].step == step {
                    let t = sg.trace[ti]
                    XCTAssertEqual(sim.stage.rawValue, t.stage, "stage @\(step)")
                    XCTAssertEqual(sim.hold.bitPattern, t.hold.bitPattern, "hold @\(step)")
                    XCTAssertEqual(sim.sight.x.bitPattern, t.sx.bitPattern, "sway x @\(step)")
                    XCTAssertEqual(sim.sight.y.bitPattern, t.sy.bitPattern, "sway y @\(step)")
                    XCTAssertEqual(sim.aimAdjust.x.bitPattern, t.mx.bitPattern, "aim x @\(step)")
                    XCTAssertEqual(sim.aimAdjust.y.bitPattern, t.my.bitPattern, "aim y @\(step)")
                    ti += 1
                }
                step += 1
                if sim.stage == .fired { break outer }
            }
        }
        XCTAssertEqual(ti, sg.trace.count, "all trace points visited")
        XCTAssertEqual(sim.stage.rawValue, sg.finalStage)
        return (sim, step)
    }

    func testScriptedShotsMatchRustBitForBit() throws {
        var fired = 0
        let g = try golden()
        for sg in g.shots {
            let (sim, _) = try runShot(sg)
            XCTAssertEqual(sim.shot != nil, sg.fired)
            if let s = sim.shot {
                fired += 1
                XCTAssertEqual(s.hitPoint.xMeters.bitPattern, sg.hit[0].bitPattern)
                XCTAssertEqual(s.hitPoint.yMeters.bitPattern, sg.hit[1].bitPattern)
                XCTAssertEqual(s.aimOffset.xMeters.bitPattern, sg.aim[0].bitPattern)
                XCTAssertEqual(s.aimOffset.yMeters.bitPattern, sg.aim[1].bitPattern)
                XCTAssertEqual(s.score, sg.score)
                XCTAssertEqual(s.chosenPinYards, sg.aid)
                XCTAssertEqual(s.holdSeconds.bitPattern, sg.hold.bitPattern)
            }
        }
        XCTAssertGreaterThan(fired, g.shots.count / 2)
    }

    func testPlaythroughsProduceIdenticalShotsAndSeeds() throws {
        for pt in try golden().playthroughs {
            var match = try JSONDecoder().decode(Match.self, from: Data(pt.initialJson.utf8))
            for ps in pt.steps {
                XCTAssertEqual(MatchEngine.currentStation(for: match), try JSONDecoder().decode(ShotStation.self, from: Data(ps.shot.stationJson.utf8)))
                XCTAssertEqual(match.currentShooter == .two, ps.slotTwo)
                XCTAssertEqual(String(ShotNet.shotSeed(for: match)), ps.shot.seed, "shot seed")
                // replay() is what a peer runs on a received script
                let station = try XCTUnwrap(MatchEngine.currentStation(for: match))
                let script = ps.shot.script.map { ShotSegment(n: $0.n, ax: $0.ax, ay: $0.ay, action: $0.action, aid: $0.aid) }
                let mine = try XCTUnwrap(ShotNet.replay(station: station, endIndex: match.endIndex, arrowIndex: match.arrowIndex,
                                                       seed: ShotNet.shotSeed(for: match), script: script))
                let want = try JSONDecoder().decode(Shot.self, from: Data(ps.shotJson.utf8))
                XCTAssertEqual(mine, want, "shot differs (incl. deterministic id)")
                match = MatchEngine.recordShot(want, in: match)
            }
        }
    }

    func testStationsMatchRealRangeBuilder() throws {
        for m in try golden().matches {
            let match = try JSONDecoder().decode(Match.self, from: Data(m.matchJson.utf8))
            let want = try JSONDecoder().decode([ShotStation].self, from: Data(m.stationsJson.utf8))
            XCTAssertEqual(RangeBuilder.stations(for: match), want)
        }
    }

    // MARK: engine recording

    @MainActor
    func testDeterministicEngineRecordsAReplayableScript() throws {
        let station = ShotStation(distanceMeters: 30, target: .olympic, wind: Wind(headingRadians: .pi / 2, speedMetersPerSecond: 2),
                                  sceneTheme: .forestClearing, timeOfDay: .noon, weather: .clear)
        let seed: UInt64 = 0xDEADBEEF
        let engine = ShotEngine(station: station, endIndex: 1, arrowIndex: 2, deterministicSeed: seed)
        var clock = Date(timeIntervalSince1970: 1000)
        engine.now = { clock }
        engine.chosenPinYards = 30
        engine.beginDraw()
        for i in 0..<150 {
            clock.addTimeInterval(1.0 / 60.0)
            if i == 40 { engine.aimAdjustTarget = SIMD2(0.0123456, -0.0456789) }
            engine.tick()
        }
        let shot = try XCTUnwrap(engine.release())
        let again = try XCTUnwrap(ShotNet.replay(station: station, endIndex: 1, arrowIndex: 2, seed: seed, script: engine.recordedScript))
        XCTAssertEqual(shot, again)
        XCTAssertEqual(shot.chosenPinYards, 30)
        XCTAssertLessThan(engine.recordedScript.count, 40, "run-length encoded")
    }
}
