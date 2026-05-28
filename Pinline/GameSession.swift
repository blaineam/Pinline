import Foundation
import Combine
@preconcurrency import GameKit
import PinlineCore

/// Top-level app state: which screen, who's the local player, current match.
@MainActor
final class GameSession: ObservableObject {

    enum Route: Equatable {
        case menu
        case lobby(MatchFormat)
        case leaderboard
        case game(Match)
        case results(Match)
    }

    /// How the current match was originated. Drives the post-arrow flow:
    ///   * `.local` — pass-and-play on one device. After each arrow, show
    ///     handoff overlay between shooters.
    ///   * `.gameCenter` — turn-based online via GKTurnBasedMatch. After
    ///     each arrow, call `endTurn` on the GK match and surface a
    ///     "Waiting on opponent" overlay.
    ///   * `.iMessage` — opened from a Pinline bubble. After each arrow,
    ///     stash the updated match in App Group storage and bounce the
    ///     user back to Messages to send the next bubble.
    enum MatchOrigin: Equatable {
        case local
        case gameCenter
        case iMessage
    }

    @Published var route: Route = .menu
    @Published var localPlayer: Player = .localGuest
    @Published var gameCenter = GameCenterManager()
    @Published var tutorialSeen: Bool = UserDefaults.standard.bool(forKey: "pinline.tutorialSeen")

    /// Origin of the currently-active match. Reset to `.local` whenever the
    /// user lands back on the main menu.
    @Published var matchOrigin: MatchOrigin = .local

    /// The Game Center match handle for the currently-active online match.
    /// Held strongly through the entire `.game` route so GameView can call
    /// `endTurn` on it after each arrow. Nil for local / iMessage matches.
    var currentGKMatch: GKTurnBasedMatch?

    /// Local preference for what kind of targets new matches use. Saved to
    /// UserDefaults so it sticks across launches; the actual mode of an
    /// in-flight match lives on `Match.targetMode` so both clients agree.
    @Published var preferredTargetMode: TargetMode {
        didSet {
            UserDefaults.standard.set(preferredTargetMode.rawValue, forKey: Self.targetModeKey)
        }
    }
    private static let targetModeKey = "pinline.preferredTargetMode"

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.targetModeKey)
        // Legacy stored value "standard" (from earlier mixed-mode versions)
        // and an absent setting both default to .olympic — the new "classic"
        // default.
        let resolved = TargetMode(rawValue: raw ?? "")
        self.preferredTargetMode = (resolved == nil || raw == "standard") ? .olympic : resolved!
    }

    func completeTutorial() {
        tutorialSeen = true
        UserDefaults.standard.set(true, forKey: "pinline.tutorialSeen")
    }

    func resetTutorial() {
        tutorialSeen = false
        UserDefaults.standard.set(false, forKey: "pinline.tutorialSeen")
    }

    func bootstrap() async {
        await gameCenter.authenticate()
        if let player = gameCenter.localPlayer {
            self.localPlayer = player
        }
        // Register the GameCenter turn-event listener once auth completes
        // so we can react when opponents end their turn (or when the user
        // launches the app from a Game Center push). The listener also
        // delivers "match removed" events so we can drop stale GK refs.
        gameCenter.registerTurnListener(onEvent: { [weak self] event in
            await self?.handleGameCenterTurnEvent(event)
        })
    }

    // MARK: - Match lifecycle

    func startLocalMatch(format: MatchFormat) {
        let match = Match(
            format: format,
            player1: localPlayer,
            player2: .localChallenger,
            targetMode: preferredTargetMode
        )
        matchOrigin = .local
        currentGKMatch = nil
        route = .game(match)
    }

    func startOnlineMatch(format: MatchFormat) async {
        do {
            let match = try await gameCenter.findMatch(format: format, localPlayer: localPlayer)
            matchOrigin = .gameCenter
            // findMatch via the no-UI quick-match path doesn't currently
            // surface the underlying GKTurnBasedMatch; for the lobby path
            // (TurnBasedLobbyView) we capture the GK match separately via
            // `enterOnlineMatch`.
            route = .game(match)
        } catch {
            // Fallback to local on auth/matchmaking failure.
            startLocalMatch(format: format)
        }
    }

    /// Entry point used by TurnBasedLobbyView when the matchmaker hands us
    /// both a domain Match and the underlying GKTurnBasedMatch. Captures
    /// the GK reference so GameView can submit `endTurn` after each arrow.
    func enterOnlineMatch(_ match: Match, gkMatch: GKTurnBasedMatch) {
        matchOrigin = .gameCenter
        currentGKMatch = gkMatch
        route = .game(match)
    }

    /// Entry point used by the URL-scheme handler when the user taps "Take
    /// my turn" from an iMessage bubble. Routes directly to .game(match)
    /// with iMessage origin so GameView knows to bounce back to Messages
    /// instead of advancing locally after the arrow lands.
    func enterIMessageMatch(_ match: Match) {
        matchOrigin = .iMessage
        currentGKMatch = nil
        route = .game(match)
    }

    func finishMatch(_ match: Match) {
        // Drop the GK match reference once we hit results — the match is
        // closed out and any further updates from Game Center for this
        // match aren't actionable.
        currentGKMatch = nil
        // Submit the leaderboard score for the winner.
        if case .gameCenter = matchOrigin {
            let localId = gameCenter.localPlayer?.id ?? localPlayer.id
            let won: Bool = {
                switch match.outcome {
                case .player1Won: return match.player1.id == localId
                case .player2Won: return match.player2.id == localId
                default: return false
                }
            }()
            if won {
                Task { await gameCenter.submitWin() }
            }
        }
        route = .results(match)
    }

    func returnToMenu() {
        matchOrigin = .local
        currentGKMatch = nil
        route = .menu
    }

    func rematch(from match: Match) {
        // Preserve the original match's targetMode so a rematch always uses
        // the same target style (changing it mid-series would be jarring).
        let rematch = Match(
            format: match.format,
            player1: match.player1,
            player2: match.player2,
            targetMode: match.targetMode
        )
        // Rematch is always a local match — pulling the opponent back into
        // a fresh online series requires another lobby trip.
        matchOrigin = .local
        currentGKMatch = nil
        route = .game(rematch)
    }

    // MARK: - Online turn submission

    /// Submit a single-arrow turn over Game Center. Called by GameView
    /// after `handleArrowLanded` records the shot, but only when the
    /// match origin is `.gameCenter` and the match isn't yet complete.
    /// Returns once GameKit has accepted the turn so the caller can
    /// transition to a "Waiting for opponent" state.
    func submitOnlineTurn(_ match: Match) async {
        guard let gk = currentGKMatch else { return }
        do {
            try await gameCenter.endTurn(gk, match: match)
        } catch {
            // Surface failure as a banner — the user's next attempt at the
            // back button will get them out cleanly.
            gameCenter.lastError = error.localizedDescription
        }
    }

    /// Called by the GameCenter turn listener when an event arrives.
    /// Handles three cases:
    ///   1. Opponent ended their turn — update the in-flight match if it's
    ///      the same GK match we're already viewing, else surface as a
    ///      new active match (route to .game).
    ///   2. Match was completed by the opponent — route to .results.
    ///   3. Match was deleted — drop the local ref.
    private func handleGameCenterTurnEvent(_ event: GameCenterManager.TurnEvent) async {
        switch event {
        case .turnEnded(let gkMatch):
            guard let data = gkMatch.matchData, !data.isEmpty,
                  let updated = try? JSONDecoder().decode(Match.self, from: data) else { return }
            currentGKMatch = gkMatch
            matchOrigin = .gameCenter
            if updated.isComplete {
                finishMatch(updated)
            } else {
                route = .game(updated)
            }
        case .matchEnded(let gkMatch):
            guard let data = gkMatch.matchData, !data.isEmpty,
                  let final = try? JSONDecoder().decode(Match.self, from: data) else { return }
            finishMatch(final)
        case .matchRemoved:
            currentGKMatch = nil
            if case .game = route { route = .menu }
        }
    }
}
