import Foundation
import GameKit
import UIKit
import PinlineCore

/// Wraps GKLocalPlayer authentication and GKTurnBasedMatch matchmaking.
///
/// Match state is serialized as Codable Match → Data and stored by Game Center
/// (no backend required). Each turn we end with `endTurn(withNextParticipants:turnTimeout:matchData:)`.
@MainActor
final class GameCenterManager: ObservableObject {

    // MARK: - Leaderboard IDs (must match what asc-leaderboards.swift creates)

    static let winsLeaderboardID         = "pinline.global.wins"
    static let highScoreLeaderboardID    = "pinline.global.highScore"
    static let bullseyesLeaderboardID    = "pinline.global.bullseyes"
    static let streakLeaderboardID       = "pinline.global.streak"
    static let avgScoreLeaderboardID     = "pinline.global.avgScore"
    /// Universal solo-round board (gating + score mapping live in
    /// PinlineCore.SoloLeaderboard so they're hermetically testable).
    static let soloBestRoundLeaderboardID = SoloLeaderboard.boardID

    @Published var isAuthenticated = false
    @Published var localPlayer: Player?
    @Published var lastError: String?

    // No NSObject inheritance: we don't currently conform to any GK delegate
    // protocols (which would require @objc). Dropping NSObject also avoids the
    // ambiguous-init compile error you'd otherwise get because the inherited
    // NSObject.init() is non-isolated while our class is @MainActor.
    init() {}

    func authenticate() async {
        #if DEBUG
        // UI tests never sign in (or hit the network) — stay signed out.
        if UITestMode.isActive { return }
        #endif
        // Fast path: already authenticated. Don't touch the auth handler — just sync
        // state and return. Avoids the whole continuation dance + any double-resume risk.
        if GKLocalPlayer.local.isAuthenticated {
            isAuthenticated = true
            localPlayer = Player(
                id: GKLocalPlayer.local.gamePlayerID,
                displayName: GKLocalPlayer.local.displayName,
                avatarSymbol: "person.crop.circle.fill"
            )
            return
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            // Single-shot resume guard. authenticateHandler can be called multiple
            // times by GameKit (initial fire, sign-in completion, errors) — each call
            // would otherwise hit cont.resume() again and crash withCheckedContinuation.
            let guardBox = ResumeOnce()

            GKLocalPlayer.local.authenticateHandler = { [weak self] vc, error in
                // If GameKit handed us a sign-in VC, present it and WAIT — the
                // handler will fire again when the user finishes (or cancels).
                if let vc = vc {
                    UIApplication.shared.firstKeyWindow?.rootViewController?
                        .present(vc, animated: true)
                    return
                }

                guard let self else {
                    guardBox.resumeIfNeeded(cont)
                    return
                }

                if GKLocalPlayer.local.isAuthenticated {
                    self.isAuthenticated = true
                    self.localPlayer = Player(
                        id: GKLocalPlayer.local.gamePlayerID,
                        displayName: GKLocalPlayer.local.displayName,
                        avatarSymbol: "person.crop.circle.fill"
                    )
                } else {
                    self.lastError = error?.localizedDescription
                }
                guardBox.resumeIfNeeded(cont)
            }
        }
    }

    /// Quick auto-matchmake — Game Center picks whoever's available.
    /// The richer "lobby" UX (`GKTurnBasedMatchmakerViewController`) lives in
    /// TurnBasedLobbyView and feeds matches into `resolveMatch` directly.
    ///
    /// `targetMode` is the seeder's target preference — baked into the
    /// seeded `Match` payload so the joiner sees the same target kind
    /// regardless of their own SharedDefaults pick.
    func findMatch(format: MatchFormat, localPlayer: Player, targetMode: TargetMode = .olympic) async throws -> Match {
        guard isAuthenticated else { throw GameCenterError.notAuthenticated }

        let request = GKMatchRequest()
        request.minPlayers = 2
        request.maxPlayers = 2
        request.defaultNumberOfPlayers = 2
        // Disjoint matchmaking pools per target mode — see
        // `TargetMode.gameCenterPlayerGroup`.
        request.playerGroup = targetMode.gameCenterPlayerGroup

        let gkMatch = try await GKTurnBasedMatch.find(for: request)
        return try await resolveMatch(gkMatch, format: format, localPlayer: localPlayer, targetMode: targetMode)
    }

    /// Turn a `GKTurnBasedMatch` (either freshly created or resumed from the
    /// lobby) into our domain `Match`. Brand-new matches with no matchData get
    /// a fresh `Match` payload seeded into them via saveCurrentTurn so the
    /// opponent's side receives an initial state on first open.
    ///
    /// **Seeding rule:** both devices independently assign player1/player2
    /// by lexically comparing the two participants' `gamePlayerID`s — the
    /// smaller one is always player1. Without this, the slot assignment
    /// was "whoever opened the bubble first wins player1", which both
    /// devices could disagree on in the rare two-simultaneous-opens race.
    /// We also refuse to seed without a real opponent `gamePlayerID` so
    /// we never stamp the literal `"opponent"` into `match.player2.id` —
    /// when that placeholder was carried into endTurn, participant-vs-
    /// player2.id matching failed and Game Center credited the wrong
    /// player with the win.
    func resolveMatch(
        _ gkMatch: GKTurnBasedMatch,
        format: MatchFormat,
        localPlayer: Player,
        targetMode: TargetMode = .olympic
    ) async throws -> Match {
        if let data = gkMatch.matchData, !data.isEmpty {
            return try JSONDecoder().decode(Match.self, from: data)
        }

        // Brand-new match — seed it with a fresh `Match` and persist so the
        // opponent receives the initial state on their next open. Require
        // a real opponent gamePlayerID before seeding.
        guard let oppPlayer = gkMatch.participants
                .first(where: { $0.player?.gamePlayerID != localPlayer.id })?.player,
              !oppPlayer.gamePlayerID.isEmpty else {
            throw GameCenterError.notAuthenticated
        }
        let opp = Player(
            id: oppPlayer.gamePlayerID,
            displayName: oppPlayer.displayName.isEmpty ? "Opponent" : oppPlayer.displayName
        )
        // Deterministic slot assignment so both devices converge on the
        // same player1/player2 regardless of who opens the bubble first.
        var (p1, p2) = Self.orderedPlayers(local: localPlayer, opponent: opp)
        // Stamp distinct fletching colours so the two players' arrow
        // cock vanes always read as different in the cinematic close-up.
        FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
        let newMatch = Match(format: format, player1: p1, player2: p2, targetMode: targetMode)
        let data = try JSONEncoder().encode(newMatch)
        try await gkMatch.saveCurrentTurn(withMatch: data)
        return newMatch
    }

    /// Hand control to the opponent. If the match is now complete (one
    /// player has hit the winning score), call `endMatchInTurn` instead
    /// of `endTurn` so Game Center marks the match as finished and both
    /// participants receive the final state via the listener.
    func endTurn(_ gkMatch: GKTurnBasedMatch, match: Match) async throws {
        let data = try JSONEncoder().encode(match)
        if match.isComplete {
            // Decide the winning slot from `match.outcome`, then assign
            // every participant the right outcome based on whether
            // they're the LOCAL participant (slot known via
            // `localPlayerSlot(matching:)`) or the remote one. This
            // is robust against legacy bubbles where `player2.id` is
            // the literal `"opponent"` placeholder from a pre-fix
            // seeding race — we never directly compare participant
            // gamePlayerID against player1.id/player2.id.
            let localId = GKLocalPlayer.local.gamePlayerID
            let localSlot = match.localPlayerSlot(matching: localId)
            let winningSlot = Self.winningSlot(for: match.outcome)
            for participant in gkMatch.participants {
                guard let pid = participant.player?.gamePlayerID else { continue }
                participant.matchOutcome = Self.participantOutcome(
                    isLocal: pid == localId,
                    localSlot: localSlot,
                    winningSlot: winningSlot
                )
            }
            try await gkMatch.endMatchInTurn(withMatch: data)
            return
        }
        let nextParticipants = gkMatch.participants.filter { $0.player?.gamePlayerID != GKLocalPlayer.local.gamePlayerID }
        try await gkMatch.endTurn(
            withNextParticipants: nextParticipants,
            turnTimeout: GKTurnTimeoutDefault,
            match: data
        )
    }

    // MARK: - Turn event listener

    /// Lightweight event surface for the session layer. Wraps the three
    /// GKTurnBasedEventListener callbacks we care about so GameSession
    /// doesn't have to inherit NSObject just to conform to the GK
    /// listener protocol.
    enum TurnEvent {
        /// Opponent ended their turn — match data has been updated.
        case turnEnded(GKTurnBasedMatch)
        /// One player won (or the match was forfeited) — final state.
        case matchEnded(GKTurnBasedMatch)
        /// Match was deleted from the GK side — local refs should drop.
        case matchRemoved
    }

    /// Register a turn-based event listener once the local player is
    /// authenticated. The handler runs on @MainActor (because we hop onto
    /// it explicitly inside the GK callbacks). Safe to call multiple times
    /// — addListener replaces our previous registration.
    func registerTurnListener(onEvent: @escaping @MainActor (TurnEvent) async -> Void) {
        // Hold the handler on the manager so the GKListenerProxy can call
        // through to it. Replacing onTurnEvent here is fine — GK lets us
        // re-register listeners idempotently.
        self.onTurnEvent = onEvent
        if turnListener == nil {
            let listener = TurnListener(owner: self)
            turnListener = listener
            GKLocalPlayer.local.register(listener)
        }
    }

    @MainActor
    fileprivate var onTurnEvent: ((TurnEvent) async -> Void)?

    private var turnListener: TurnListener?

    /// Submit a leaderboard score (called when the local player wins a match).
    func submitWin() async {
        guard isAuthenticated else { return }
        do {
            try await GKLeaderboard.submitScore(
                1,
                context: 0,
                player: GKLocalPlayer.local,
                leaderboardIDs: [Self.winsLeaderboardID]
            )
        } catch {
            // Telemetry only; ignore submission failures.
        }
    }

    /// Push the full bag of post-match leaderboard values. Called after
    /// `LeaderboardStats.recordMatch(...)` has rolled the match into the
    /// persisted stats. Each individual submitScore call swallows its
    /// error so a transient network blip on one leaderboard doesn't
    /// abort the rest.
    ///
    /// All five leaderboards use BEST_SCORE submission, so resubmitting
    /// the same value (or a lower one) on every match completion is safe
    /// — Game Center keeps the player's max and ignores regressions.
    func submitMatchLeaderboards(_ submission: LeaderboardStats.Submission) async {
        guard isAuthenticated else { return }

        for push in Self.leaderboardPushes(for: submission) {
            do {
                try await GKLeaderboard.submitScore(
                    push.value,
                    context: 0,
                    player: GKLocalPlayer.local,
                    leaderboardIDs: [push.id]
                )
            } catch {
                // Per-leaderboard failures are non-fatal — telemetry only.
            }
        }
    }

    /// Submit a completed SOLO round's full-round total to the universal
    /// solo board. All gating (solo? complete? eligible target mode?
    /// authenticated?) lives in `SoloLeaderboard.submit` — unauthenticated
    /// players and animal-mode rounds are skipped silently, and the local
    /// `SoloPersonalBests` store keeps working offline either way. The
    /// board is BEST_SCORE so resubmitting lower totals is harmless.
    func submitSoloRound(_ match: Match) async {
        await SoloLeaderboard.submit(match: match, isAuthenticated: isAuthenticated) { boardID, score in
            do {
                try await GKLeaderboard.submitScore(
                    score,
                    context: 0,
                    player: GKLocalPlayer.local,
                    leaderboardIDs: [boardID]
                )
            } catch {
                // Telemetry only; ignore submission failures.
            }
        }
    }

    // MARK: - Pure helpers (unit-tested in PinlineTests)

    /// Deterministic player1/player2 assignment for a freshly seeded Game
    /// Center match: the lexically smaller `gamePlayerID` is always
    /// player1, so both devices converge on the same slots no matter who
    /// opens the match first.
    static func orderedPlayers(local: Player, opponent: Player) -> (Player, Player) {
        local.id <= opponent.id ? (local, opponent) : (opponent, local)
    }

    /// Winning slot for a finished match, nil for a tie (or a match that
    /// isn't actually finished).
    static func winningSlot(for outcome: MatchOutcome) -> PlayerSlot? {
        switch outcome {
        case .player1Won: return .one
        case .player2Won: return .two
        case .tiedAwaitingShootOff, .inProgress: return nil
        }
    }

    /// Game Center outcome for one participant, decided from the LOCAL
    /// player's slot only (never by comparing participant ids against
    /// player1/player2 ids, which legacy "opponent" placeholders broke).
    static func participantOutcome(
        isLocal: Bool,
        localSlot: PlayerSlot?,
        winningSlot: PlayerSlot?
    ) -> GKTurnBasedMatch.Outcome {
        guard let winningSlot else { return .tied }
        let localWon = localSlot == winningSlot
        if isLocal {
            return localWon ? .won : .lost
        }
        return localWon ? .lost : .won
    }

    /// The (leaderboardID, value) pairs to submit after a match. The
    /// average board is withheld until the player has shot
    /// `avgScoreSubmitThreshold` arrows so a single lucky arrow can't top
    /// the global average.
    static func leaderboardPushes(
        for submission: LeaderboardStats.Submission
    ) -> [(id: String, value: Int)] {
        var pushes: [(id: String, value: Int)] = [
            (highScoreLeaderboardID, submission.bestMatchScore),
            (bullseyesLeaderboardID, submission.totalBullseyes),
            (streakLeaderboardID,    submission.bestStreak),
        ]
        if submission.totalArrowsAfter >= LeaderboardStats.avgScoreSubmitThreshold {
            pushes.append((avgScoreLeaderboardID, submission.averageScoreTimes100))
        }
        return pushes
    }

    enum GameCenterError: LocalizedError {
        case notAuthenticated
        var errorDescription: String? {
            switch self {
            case .notAuthenticated: return String(localized: "Sign into Game Center to play online.")
            }
        }
    }
}

extension TargetMode {
    /// Matchmaking pool separator for auto-match requests. Olympic and
    /// 3D-Animals seeders use disjoint `playerGroup`s so Game Center can
    /// never pair a player into a target mode they didn't ask for — which,
    /// combined with the age gate sanitising the requested mode, means a
    /// non-adult-verified user can't be auto-matched into an animal-targets
    /// match. (Legacy pre-gate builds used the default group 0; those
    /// matches are additionally gated at decode time via
    /// `ContentGate.isMatchPlayable`.)
    var gameCenterPlayerGroup: Int {
        switch self {
        case .olympic:     return 1
        case .animalsOnly: return 2
        }
    }
}

extension UIApplication {
    var firstKeyWindow: UIWindow? {
        connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow })
    }
}

/// Class-typed single-shot guard for resuming a CheckedContinuation. Closures
/// capture this by reference so multiple invocations share the `resumed` flag and
/// only the first call actually resumes — the rest are no-ops.
private final class ResumeOnce {
    private var resumed = false
    func resumeIfNeeded(_ cont: CheckedContinuation<Void, Never>) {
        if resumed { return }
        resumed = true
        cont.resume()
    }
}

/// NSObject proxy that adopts `GKLocalPlayerListener` (which inherits from
/// GKTurnBasedEventListener) and forwards the callbacks we care about into
/// our @MainActor-isolated `onTurnEvent` closure on the GameCenterManager.
/// We need a separate class because `GKLocalPlayer.register(_:)` takes a
/// `GKLocalPlayerListener` (not the bare event protocol) and that protocol
/// is rooted in NSObject — GameCenterManager itself stays NSObject-free
/// so it can be @MainActor-isolated cleanly.
private final class TurnListener: NSObject, GKLocalPlayerListener {
    weak var owner: GameCenterManager?
    init(owner: GameCenterManager) {
        self.owner = owner
        super.init()
    }

    /// Opponent ended their turn — match data is fresh. Fires for every
    /// match the local player is a participant in (we don't filter — the
    /// session layer decides what to do with each).
    func player(_ player: GKPlayer, receivedTurnEventFor match: GKTurnBasedMatch, didBecomeActive: Bool) {
        // didBecomeActive=true means the player tapped a Game Center push
        // / banner and we're activating to that match. We treat both cases
        // identically — the session decodes the latest match data and routes.
        _ = didBecomeActive
        let owner = self.owner
        Task { @MainActor in
            await owner?.onTurnEvent?(.turnEnded(match))
        }
    }

    /// The match was completed by another participant.
    func player(_ player: GKPlayer, matchEnded match: GKTurnBasedMatch) {
        let owner = self.owner
        Task { @MainActor in
            await owner?.onTurnEvent?(.matchEnded(match))
        }
    }

    /// A match the local player was in was removed (timed out, deleted, etc).
    func player(_ player: GKPlayer, wantsToQuitMatch match: GKTurnBasedMatch) {
        let owner = self.owner
        Task { @MainActor in
            await owner?.onTurnEvent?(.matchRemoved)
        }
    }
}
