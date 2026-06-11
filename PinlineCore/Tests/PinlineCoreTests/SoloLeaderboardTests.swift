import XCTest
@testable import PinlineCore

/// Hermetic tests for the universal solo Game Center board: the board-id
/// constant, the score mapping from a finished solo match, and the
/// submission gating (authenticated → submits the right id + score;
/// unauthenticated → skips silently). The "Game Center" here is a recorded
/// closure — no GameKit, no network.
final class SoloLeaderboardTests: XCTestCase {

    // MARK: - Helpers

    private func soloMatch(format: MatchFormat = .quickfire,
                           targetMode: TargetMode = .olympic) -> Match {
        Match(
            format: format,
            player1: .localGuest,
            player2: .soloGhost,
            targetMode: targetMode,
            rangeSeed: 7
        )
    }

    private func shot(for match: Match, score: Int) -> Shot {
        let station = MatchEngine.currentStation(for: match) ?? ShotStation(
            distanceMeters: 30,
            target: .olympic,
            wind: Wind(headingRadians: 0, speedMetersPerSecond: 0),
            sceneTheme: .forestClearing
        )
        return Shot(
            endIndex: match.endIndex,
            arrowIndex: match.arrowIndex,
            station: station,
            chosenPinYards: 30,
            aimOffset: AimOffset(xMeters: 0, yMeters: 0),
            hitPoint: HitPoint(xMeters: 0, yMeters: 0),
            score: score,
            holdSeconds: 1.5
        )
    }

    /// Play a solo round to completion, every arrow scoring `arrowScore`.
    private func completedSoloMatch(format: MatchFormat = .quickfire,
                                    targetMode: TargetMode = .olympic,
                                    arrowScore: Int = 8) -> Match {
        var match = soloMatch(format: format, targetMode: targetMode)
        for _ in 0..<(format.endsCount * format.arrowsPerEnd) {
            match = MatchEngine.recordShot(shot(for: match, score: arrowScore), in: match)
        }
        return match
    }

    /// Mock Game Center: records every (boardID, score) handed to it.
    private final class SubmissionRecorder {
        var submissions: [(boardID: String, score: Int)] = []
        func submitter(_ boardID: String, _ score: Int) async {
            submissions.append((boardID, score))
        }
    }

    // MARK: - Board id constant

    func testBoardIDIsTheUniversalSoloBoard() {
        // Must match AppStore/gamecenter.json and the ASC vendor id.
        XCTAssertEqual(SoloLeaderboard.boardID, "pinline.solo.bestRound")
    }

    // MARK: - Score mapping

    func testSubmissionMapsCompletedOlympicSoloRoundToRoundTotal() {
        let match = completedSoloMatch(format: .quickfire, arrowScore: 8)
        XCTAssertTrue(match.isComplete)
        // 3 ends × 3 arrows × 8 points
        XCTAssertEqual(SoloLeaderboard.submission(for: match), 72)
    }

    func testSubmissionUsesFullRoundTotalPastTheOneVOneThreshold() {
        // Quickfire's 1v1 threshold is 18; solo plays all 9 arrows, so a
        // perfect round maps to 90 — proof the solo board's scale is the
        // full-round scale, not the threshold-capped 1v1 scale.
        let match = completedSoloMatch(format: .quickfire, arrowScore: 10)
        XCTAssertEqual(SoloLeaderboard.submission(for: match), 90)
    }

    func testSubmissionNilForIncompleteSoloRound() {
        var match = soloMatch()
        match = MatchEngine.recordShot(shot(for: match, score: 10), in: match)
        XCTAssertFalse(match.isComplete)
        XCTAssertNil(SoloLeaderboard.submission(for: match))
    }

    func testSubmissionNilForNonSoloMatch() {
        var match = Match(format: .quickfire, player1: .localGuest, player2: .localChallenger)
        match.outcome = .player1Won
        XCTAssertNil(SoloLeaderboard.submission(for: match))
    }

    func testSubmissionNilForAnimalModeRound() {
        // 3D-animal arrows score on the IBO 11-point scale (≠ Olympic 10)
        // AND the mode is age-gated — animal rounds never post to the
        // public board. Local personal bests still record them.
        let match = completedSoloMatch(targetMode: .animalsOnly, arrowScore: 11)
        XCTAssertTrue(match.isComplete)
        XCTAssertNil(SoloLeaderboard.submission(for: match))
    }

    func testEligibilityByTargetMode() {
        XCTAssertTrue(SoloLeaderboard.isEligible(.olympic))
        XCTAssertFalse(SoloLeaderboard.isEligible(.animalsOnly))
    }

    // MARK: - Submission gating

    func testAuthenticatedSubmitsCorrectBoardAndScore() async {
        let match = completedSoloMatch(format: .quickfire, arrowScore: 9)
        let recorder = SubmissionRecorder()
        let submitted = await SoloLeaderboard.submit(
            match: match, isAuthenticated: true, using: recorder.submitter)
        XCTAssertTrue(submitted)
        XCTAssertEqual(recorder.submissions.count, 1)
        XCTAssertEqual(recorder.submissions.first?.boardID, "pinline.solo.bestRound")
        XCTAssertEqual(recorder.submissions.first?.score, 81)
    }

    func testUnauthenticatedSkipsSilently() async {
        let match = completedSoloMatch()
        let recorder = SubmissionRecorder()
        let submitted = await SoloLeaderboard.submit(
            match: match, isAuthenticated: false, using: recorder.submitter)
        XCTAssertFalse(submitted)
        XCTAssertTrue(recorder.submissions.isEmpty, "unauthenticated must not touch Game Center")
    }

    func testAuthenticatedButIneligibleModeSkips() async {
        let match = completedSoloMatch(targetMode: .animalsOnly)
        let recorder = SubmissionRecorder()
        let submitted = await SoloLeaderboard.submit(
            match: match, isAuthenticated: true, using: recorder.submitter)
        XCTAssertFalse(submitted)
        XCTAssertTrue(recorder.submissions.isEmpty)
    }

    func testAuthenticatedButIncompleteRoundSkips() async {
        let match = soloMatch()
        let recorder = SubmissionRecorder()
        let submitted = await SoloLeaderboard.submit(
            match: match, isAuthenticated: true, using: recorder.submitter)
        XCTAssertFalse(submitted)
        XCTAssertTrue(recorder.submissions.isEmpty)
    }
}
