import Foundation
import XCTest
import PinlineCore
@testable import Pinline

/// A throwaway UserDefaults suite, wiped on creation and on `tearDown()`.
final class ScratchDefaults {
    let name: String
    let defaults: UserDefaults

    init(_ label: String = #function) {
        name = "pinline.tests.\(label).\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: name)
    }
}

/// Snapshot/restore keys in `UserDefaults.standard` (the test host app's
/// own domain) for code paths that are hard-wired to it.
final class StandardDefaultsSnapshot {
    private let keys: [String]
    private var saved: [String: Any] = [:]

    init(keys: [String]) {
        self.keys = keys
        for key in keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func restore() {
        for key in keys {
            if let v = saved[key] {
                UserDefaults.standard.set(v, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}

enum Fixtures {
    static func station(_ target: TargetKind = .olympic) -> ShotStation {
        ShotStation(distanceMeters: 31.4, target: target,
                    wind: Wind(headingRadians: .pi / 2, speedMetersPerSecond: 1.7),
                    sceneTheme: .coastalBluff, timeOfDay: .sunset, weather: .rain)
    }

    static func shot(_ score: Int, target: TargetKind = .olympic) -> Shot {
        Shot(endIndex: 0, arrowIndex: 0, station: station(target), chosenPinYards: 30,
             aimOffset: AimOffset(xMeters: 0.0123, yMeters: -0.0456),
             hitPoint: HitPoint(xMeters: 0.0789, yMeters: 0.0321),
             score: score, holdSeconds: 2.345)
    }

    static func match(_ format: MatchFormat = .quickfire,
                      mode: TargetMode = .olympic,
                      p1: String = "p1", p2: String = "p2",
                      seed: UInt64 = 42,
                      originator: String? = nil,
                      id: UUID = UUID()) -> Match {
        Match(id: id, format: format,
              player1: Player(id: p1, displayName: "One"),
              player2: Player(id: p2, displayName: "Two"),
              targetMode: mode, rangeSeed: seed, iMessageOriginatorId: originator)
    }

    /// Record `scores` alternately through the real rules engine.
    static func play(_ scores: [Int], into match: Match) -> Match {
        let target: TargetKind = match.targetMode == .olympic ? .olympic : .foamBoar
        return scores.reduce(match) { MatchEngine.recordShot(shot($1, target: target), in: $0) }
    }

    /// A fully played match: every arrow for both players, low enough
    /// scores that no threshold ends it early (the worst case for payload
    /// size).
    static func fullyPlayed(_ format: MatchFormat, mode: TargetMode = .olympic) -> Match {
        let total = format.endsCount * format.arrowsPerEnd
        var scores: [Int] = []
        for i in 0..<total { scores.append(0); scores.append(i == total - 1 ? 1 : 0) }
        return play(scores, into: match(format, mode: mode, p1: "G:1234567890", p2: "G:0987654321",
                                        seed: 0xFEEDFACECAFEBEEF, originator: UUID().uuidString))
    }
}
