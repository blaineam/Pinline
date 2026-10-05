//
//  MatchEngineTests.swift
//  PinlineCoreTests
//
//  Full 1v1 rules coverage for MatchEngine.recordShot: turn alternation,
//  arrow/end rollover, the equal-arrows early-win threshold, full-round
//  finishes, ties, and currentStation bounds. (The solo branch is covered by
//  SoloModeTests.)
//

import XCTest
@testable import PinlineCore

final class MatchEngineTests: XCTestCase {

    // MARK: - Fixtures

    static let station = ShotStation(
        distanceMeters: 30,
        target: .olympic,
        wind: Wind(headingRadians: 0, speedMetersPerSecond: 0),
        sceneTheme: .alpineMeadow
    )

    static func shot(_ score: Int, end: Int = 0, arrow: Int = 0) -> Shot {
        Shot(
            endIndex: end, arrowIndex: arrow, station: station,
            chosenPinYards: 30,
            aimOffset: AimOffset(xMeters: 0, yMeters: 0),
            hitPoint: HitPoint(xMeters: 0, yMeters: 0),
            score: score, holdSeconds: 1
        )
    }

    static func newMatch(_ format: MatchFormat = .quickfire, seed: UInt64 = 7) -> Match {
        Match(
            format: format,
            player1: Player(id: "p1", displayName: "One"),
            player2: Player(id: "p2", displayName: "Two"),
            rangeSeed: seed
        )
    }

    /// Record a sequence of scores, alternating shooters starting at
    /// whoever the match says is up.
    static func play(_ scores: [Int], into match: Match) -> Match {
        scores.reduce(match) { MatchEngine.recordShot(shot($1), in: $0) }
    }

    // MARK: - Alternation + rollover

    func testShootersAlternateAndArrowsRollIntoEndsAcrossAWholeQuickfire() {
        var m = Self.newMatch(.quickfire)
        // Low scores so neither player trips the 18-point threshold early.
        var expectedEnd = 0
        var expectedArrow = 0
        for pair in 0..<9 {
            XCTAssertEqual(m.currentShooter, .one, "pair \(pair) should open with player1")
            XCTAssertEqual(m.endIndex, expectedEnd)
            XCTAssertEqual(m.arrowIndex, expectedArrow)

            m = MatchEngine.recordShot(Self.shot(1), in: m)
            XCTAssertEqual(m.currentShooter, .two, "player2 answers player1's arrow")
            // Indexes do NOT advance until both players have shot this arrow.
            XCTAssertEqual(m.endIndex, expectedEnd)
            XCTAssertEqual(m.arrowIndex, expectedArrow)

            m = MatchEngine.recordShot(Self.shot(1), in: m)
            expectedArrow += 1
            if expectedArrow == 3 { expectedArrow = 0; expectedEnd += 1 }
            XCTAssertEqual(m.arrowIndex, expectedArrow)
            XCTAssertEqual(m.endIndex, expectedEnd)
        }
        XCTAssertEqual(m.shotsTaken(by: .one), 9)
        XCTAssertEqual(m.shotsTaken(by: .two), 9)
        XCTAssertEqual(m.endIndex, 3)
    }

    func testShotIsAppendedToTheCurrentShootersList() {
        var m = Self.newMatch()
        m = MatchEngine.recordShot(Self.shot(7), in: m)
        m = MatchEngine.recordShot(Self.shot(4), in: m)
        XCTAssertEqual(m.shotsByPlayer[.one]?.map(\.score), [7])
        XCTAssertEqual(m.shotsByPlayer[.two]?.map(\.score), [4])
        XCTAssertEqual(m.score(for: .one), 7)
        XCTAssertEqual(m.score(for: .two), 4)
    }

    // MARK: - Threshold early win

    func testPlayer1CannotWinMidEndBeforeOpponentAnswers() {
        // p1: 10, p2: 0, p1: 10 → p1 has 20 ≥ 18 but has shot one more
        // arrow than p2, so the match must stay open.
        var m = Self.play([10, 0, 10], into: Self.newMatch(.quickfire))
        XCTAssertEqual(m.score(for: .one), 20)
        XCTAssertEqual(m.outcome, .inProgress,
                       "a player must not win while the opponent still has an arrow to answer")
        // Opponent answers with a miss → arrows equal, p1 over threshold → win.
        m = MatchEngine.recordShot(Self.shot(0), in: m)
        XCTAssertEqual(m.outcome, .player1Won)
        XCTAssertTrue(m.isComplete)
    }

    func testPlayer2WinsOnThresholdWithEqualArrows() {
        let m = Self.play([0, 10, 0, 10], into: Self.newMatch(.quickfire))
        XCTAssertEqual(m.score(for: .two), 20)
        XCTAssertEqual(m.outcome, .player2Won)
    }

    func testBothOverThresholdButTiedKeepsPlaying() {
        // 20–20 after two arrows each: nobody is strictly ahead.
        let m = Self.play([10, 10, 10, 10], into: Self.newMatch(.quickfire))
        XCTAssertEqual(m.outcome, .inProgress)
    }

    func testThresholdIsPerFormat() {
        // Classic threshold is 30: 2 × 10 (=20) must NOT end a classic match
        // even though it would end a quickfire one.
        let classic = Self.play([10, 0, 10, 0], into: Self.newMatch(.classic))
        XCTAssertEqual(classic.outcome, .inProgress)
        let won = Self.play([10, 0], into: classic)
        XCTAssertEqual(won.score(for: .one), 30)
        XCTAssertEqual(won.outcome, .player1Won)
    }

    // MARK: - Full-round finish

    func testHigherScoreWinsAtFullRoundWithoutReachingThreshold() {
        // p1 shoots all 1s (9), p2 shoots all 1s except a 2 on the last (10).
        var scores: [Int] = []
        for i in 0..<9 {
            scores.append(1)
            scores.append(i == 8 ? 2 : 1)
        }
        let beforeLast = Self.play(Array(scores.dropLast()), into: Self.newMatch(.quickfire))
        XCTAssertEqual(beforeLast.outcome, .inProgress, "match is open until the final arrow lands")
        let m = MatchEngine.recordShot(Self.shot(scores.last!), in: beforeLast)
        XCTAssertEqual(m.score(for: .one), 9)
        XCTAssertEqual(m.score(for: .two), 10)
        XCTAssertEqual(m.outcome, .player2Won)
    }

    func testTieAtFullRoundAwaitsShootOffAndCountsAsComplete() {
        let m = Self.play(Array(repeating: 1, count: 18), into: Self.newMatch(.quickfire))
        XCTAssertEqual(m.outcome, .tiedAwaitingShootOff)
        XCTAssertTrue(m.isComplete)
    }

    // MARK: - currentStation

    func testCurrentStationTracksAbsoluteArrowAndIsNilPastTheEnd() {
        var m = Self.newMatch(.quickfire, seed: 99)
        let stations = RangeBuilder.stations(for: m)
        XCTAssertEqual(MatchEngine.currentStation(for: m), stations[0])
        m = Self.play([1, 1, 1, 1], into: m)   // two full arrows each
        XCTAssertEqual(m.arrowIndex, 2)
        XCTAssertEqual(MatchEngine.currentStation(for: m), stations[2])
        m = Self.play([1, 1], into: m)          // end 0 done
        XCTAssertEqual(MatchEngine.currentStation(for: m), stations[3])

        let done = Self.play(Array(repeating: 1, count: 18), into: Self.newMatch(.quickfire, seed: 99))
        XCTAssertNil(MatchEngine.currentStation(for: done))
    }

    // MARK: - startShootOff

    func testStartShootOffReopensTheMatchDeterministically() {
        let tied = Self.play(Array(repeating: 1, count: 18), into: Self.newMatch(.quickfire, seed: 1234))
        let a = MatchEngine.startShootOff(in: tied, station: Self.station)
        let b = MatchEngine.startShootOff(in: tied, station: Self.station)
        XCTAssertEqual(a.outcome, .inProgress)
        XCTAssertEqual(a.endIndex, tied.format.endsCount)
        XCTAssertEqual(a.arrowIndex, 0)
        XCTAssertNotEqual(a.rangeSeed, tied.rangeSeed)
        XCTAssertEqual(a.rangeSeed, b.rangeSeed, "both clients must derive the same shoot-off seed")
        // Shots and scores are preserved — a shoot-off doesn't reset the round.
        XCTAssertEqual(a.score(for: .one), 9)
        XCTAssertEqual(a.score(for: .two), 9)
    }

    /// KNOWN GAP (reported, not fixed): `startShootOff` is never called by
    /// the app, and even if it were, the engine can't run a sudden-death
    /// arrow — RangeBuilder only generates ends × arrows stations, so the
    /// shoot-off has no station, and `checkOutcome` decides the match the
    /// moment player1's shoot-off arrow lands (both players are already
    /// "done"), before player2 can answer. Marketing copy promises "Tie and
    /// we go to sudden death". When that feature is built, these
    /// expectations should start passing and the XCTExpectFailure removed.
    func testShootOffGivesBothPlayersAnArrow() {
        let tied = Self.play(Array(repeating: 1, count: 18), into: Self.newMatch(.quickfire, seed: 1234))
        let shootOff = MatchEngine.startShootOff(in: tied, station: Self.station)
        XCTExpectFailure("Sudden-death shoot-off is not implemented (no station, decided after one arrow)")
        XCTAssertNotNil(MatchEngine.currentStation(for: shootOff),
                        "a shoot-off needs a station to shoot at")
        let afterP1 = MatchEngine.recordShot(Self.shot(10), in: shootOff)
        XCTAssertEqual(afterP1.outcome, .inProgress,
                       "player2 must get to answer player1's sudden-death arrow")
    }
}
