import Foundation

/// The universal Game Center board for SOLO rounds.
///
/// One public board for the whole game (`pinline.solo.bestRound`) — best
/// FULL-round total, INTEGER, descending. Deliberately not per-target-mode:
/// a mode-specific public board would advertise the existence of the
/// age-gated 3D-Animals content to players who can't (or shouldn't) see it.
///
/// **Scale eligibility** — only modes whose per-arrow scale tops out at 10
/// submit here. Olympic arrows score 0–10 (`Scoring.olympicScore`); 3D-animal
/// arrows score {0, 5, 8, 10, 11} (`Scoring.animalScore`, IBO 11-point X) —
/// a different scale whose perfect round always beats a perfect Olympic
/// round, so animal rounds keep their local personal bests but never post
/// to the public board. Coexists with `SoloPersonalBests` (offline,
/// per-format/per-mode) and with the cumulative `pinline.global.*` boards
/// (bullseyes / average), which continue to accrue from solo play unchanged.
///
/// Pure logic — no GameKit import — so the gating and score mapping are
/// hermetically testable; the app's GameCenterManager injects the real
/// `GKLeaderboard.submitScore` call as the `submitter`.
public enum SoloLeaderboard {

    /// Vendor identifier of the board (mirrored in AppStore/gamecenter.json
    /// and created in App Store Connect via `rocket gc Pinline`).
    public static let boardID = "pinline.solo.bestRound"

    /// Whether rounds in `mode` are scored on the universal 10-points-per-
    /// arrow scale and may post to the public solo board.
    public static func isEligible(_ mode: TargetMode) -> Bool {
        switch mode {
        case .olympic:     return true
        case .animalsOnly: return false  // 11-max IBO scale + age-gated content
        }
    }

    /// The score to submit for `match`, or nil when the match doesn't
    /// qualify: not a solo round, round not finished, or an ineligible
    /// target mode. A finished solo round is `outcome == .player1Won`
    /// ("round complete" in solo semantics) with the full arrow count shot.
    public static func submission(for match: Match) -> Int? {
        guard match.isSolo, match.isComplete else { return nil }
        guard isEligible(match.targetMode) else { return nil }
        return match.score(for: .one)
    }

    /// Submit `match`'s round total through `submitter` — but only when the
    /// player is authenticated AND the match qualifies (see `submission(for:)`).
    /// Unauthenticated or ineligible rounds are skipped silently (local
    /// personal bests still work offline). Returns true when a score was
    /// handed to `submitter`.
    @discardableResult
    public static func submit(
        match: Match,
        isAuthenticated: Bool,
        using submitter: (_ boardID: String, _ score: Int) async -> Void
    ) async -> Bool {
        guard isAuthenticated, let score = submission(for: match) else { return false }
        await submitter(boardID, score)
        return true
    }
}
