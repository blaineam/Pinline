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
        case crossPlayLobby(MatchFormat)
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
        /// Turn-based match against a friend on iOS or in a browser,
        /// over a Tether relay lobby (invite by link). See CrossPlaySession.
        case crossPlay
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
    /// Live cross-play (invite-by-link) session while `matchOrigin == .crossPlay`
    /// or while its lobby screen is open. Nil otherwise: the app stays fully
    /// offline-capable and never touches the network unless this is created.
    @Published var crossPlay: CrossPlaySession?
    /// True iff the app was launched with `-pinlineScreenshotRoute`
    /// (i.e. the App Store capture script is running). Used to
    /// suppress the opponent-shot replay in gameplay routes so the
    /// capture lands on the intended UI state (mid-match HUD)
    /// instead of the WATCHING banner.
    var isScreenshotMode: Bool = false

    /// Age gate driving the animal-target content filter. Created here so
    /// every match-seeding path can consult it; PinlineApp injects it into
    /// the environment for the UI layer.
    let ageGate: AgeGateService

    /// An incoming match (iMessage deep link or Game Center turn) that uses
    /// 3D animal targets while the local user is NOT adult-verified. We
    /// can't substitute targets — both clients derive identical stations
    /// from the shared seed + mode — so the match is held here and the UI
    /// surfaces a decline-or-verify alert instead of entering the game.
    /// The origin + GK handle ride along so a successful verification can
    /// resume the match exactly as it would have entered originally.
    struct BlockedAnimalMatch {
        let match: Match
        let origin: MatchOrigin
        let gkMatch: GKTurnBasedMatch?
    }
    @Published var blockedAnimalMatch: BlockedAnimalMatch?

    /// Outcome of the most recently completed SOLO round — score, the
    /// stored personal best after recording, and whether this round set
    /// it. Published so ResultsView can render the solo summary. Nil
    /// whenever the last completed match wasn't solo.
    struct SoloResult: Equatable {
        let score: Int
        let best: Int
        let isNewBest: Bool
    }
    @Published var lastSoloResult: SoloResult?

    /// Local personal-best store for solo rounds, keyed per format +
    /// target mode. Solo scores deliberately do NOT feed the Game Center
    /// single-match-score leaderboard: 1v1 matches end early at the win
    /// threshold so their totals top out just past it, while a solo round
    /// plays the full arrow count — the scores aren't comparable.
    private let soloBests = SoloPersonalBests(keyPrefix: "pinline.solo.personalBest")

    /// Local preference for what kind of targets new matches use. Saved to
    /// UserDefaults so it sticks across launches; the actual mode of an
    /// in-flight match lives on `Match.targetMode` so both clients agree.
    @Published var preferredTargetMode: TargetMode {
        didSet {
            UserDefaults.standard.set(preferredTargetMode.rawValue, forKey: Self.targetModeKey)
        }
    }
    private static let targetModeKey = "pinline.preferredTargetMode"

    /// The target mode every NEW match actually uses: the stored preference
    /// run through the age gate, so a non-verified user always seeds
    /// Olympic regardless of what an old install left in UserDefaults.
    var effectiveTargetMode: TargetMode {
        ContentGate.sanitizedTargetMode(preferredTargetMode, isAdultVerified: ageGate.isAdultVerified)
    }

    /// The curated range the player picked for NEW matches, or nil for the
    /// free random range. Only used when the pack is unlocked and any age
    /// gate allows it (`effectiveRange`); the saved pick is never rewritten
    /// when a pack locks, so it comes back with the pack.
    @Published var preferredRange: PackID? {
        didSet {
            if let preferredRange {
                UserDefaults.standard.set(preferredRange.rawValue, forKey: Self.rangeKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.rangeKey)
            }
        }
    }
    private static let rangeKey = "pinline.preferredRange"

    /// Pack source the range check reads; injectable for tests.
    var packStore: PackStore = .shared

    /// Range pack every NEW match started here uses: the saved pick, run
    /// through the age gate and the pack check. Only the player who CREATES
    /// a match needs the pack; incoming matches never call this.
    var effectiveRange: PackID? {
        let allowed = ContentGate.sanitizedRange(preferredRange, isAdultVerified: ageGate.isAdultVerified)
        guard PackAccess.canStartMatch(onRange: allowed, unlocked: packStore.unlocked) else { return nil }
        return allowed
    }

    /// Local bests for curated ranges, one per pack and format.
    static func rangeBests(for slug: String) -> SoloPersonalBests {
        SoloPersonalBests(keyPrefix: "pinline.rangeBest.\(slug)")
    }

    init(ageGate: AgeGateService? = nil) {
        // Default created here (not as a default argument) so the
        // MainActor-isolated AgeGateService init runs in this isolated
        // context; tests/previews can still inject a mocked service.
        #if DEBUG
        self.ageGate = ageGate ?? UITestMode.makeAgeGateService() ?? AgeGateService()
        #else
        self.ageGate = ageGate ?? AgeGateService()
        #endif
        let raw = UserDefaults.standard.string(forKey: Self.targetModeKey)
        // Legacy stored value "standard" (from earlier mixed-mode versions)
        // and an absent setting both default to .olympic — the new "classic"
        // default.
        let resolved = TargetMode(rawValue: raw ?? "")
        let stored = (resolved == nil || raw == "standard") ? TargetMode.olympic : resolved!
        // Age-gate coercion: a stored 3D-Animals preference from before the
        // gate existed (or from a previously-verified state that no longer
        // holds) must not survive into a non-verified session.
        self.preferredTargetMode = ContentGate.sanitizedTargetMode(
            stored, isAdultVerified: self.ageGate.isAdultVerified)
        self.preferredRange = UserDefaults.standard.string(forKey: Self.rangeKey).flatMap(PackID.init(rawValue:))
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
        // Screenshot-mode short circuit. The capture-appstore-previews.sh
        // script launches the app with `-pinlineScreenshotRoute <name>` so
        // we can fly directly to a specific screen for an App Store
        // capture, skipping the user-interaction needed to get there.
        // Recognised values: menu, lobby, game-olympic, game-animals,
        // results, waiting. If unset, this falls through to the normal
        // bootstrap path.
        #if DEBUG
        // Functional UI tests (`-UITestMode`): never touch Game Center, so
        // `isAuthenticated` stays false and the signed-out lobby /
        // leaderboard states are deterministic; optionally jump to a
        // seeded fixture route.
        if UITestMode.isActive {
            tutorialSeen = UITestMode.tutorialSeen
            if let name = UITestMode.argument("UITestRoute") {
                applyUITestRoute(name)
            }
            return
        }
        #endif
        if let screenshotRoute = UserDefaults.standard.string(forKey: "pinlineScreenshotRoute") {
            tutorialSeen = true   // suppress first-launch coachmarks
            applyScreenshotRoute(screenshotRoute)
            return
        }

        await gameCenter.authenticate()
        if let player = gameCenter.localPlayer {
            self.localPlayer = player
        }
        // Register the GameCenter turn-event listener once auth completes
        // so we can react when opponents end their turn (or when the user
        // launches the app from a Game Center push). The listener also
        // delivers "match removed" events so we can drop stale GK refs.
        //
        // Events route through the scene-phase gate, NOT straight into
        // handling: GameKit delivers turn events while the app is
        // backgrounded, and handling one there started the opponent-shot
        // replay (SceneKit transactions + SFX) without foreground GPU
        // access — the background crash. The gate defers them to the
        // next didBecomeActive.
        gameCenter.registerTurnListener(onEvent: { [weak self] event in
            self?.turnEventGate.submit(event)
        })
    }

    // MARK: - Match lifecycle

    func startLocalMatch(format: MatchFormat) {
        // Stamp distinct fletching colours on the two players so the
        // cock vanes are visually distinguishable. Pass-and-play
        // matches otherwise share the device's SharedDefaults pick
        // for both slots.
        var p1 = localPlayer
        var p2 = Player.localChallenger
        FletchingColor.stampDistinctColors(p1: &p1, p2: &p2)
        let match = Match(
            format: format,
            player1: p1,
            player2: p2,
            targetMode: effectiveTargetMode,
            rangePack: effectiveRange?.rawValue
        )
        matchOrigin = .local
        currentGKMatch = nil
        route = .game(match)
    }

    /// Start a single-player SOLO round: one local shooter, the same
    /// formats and deterministic station rotation as any match (run
    /// through the age gate like every other seeding path), no opponent,
    /// no networking. Completion records a local personal best per
    /// format + target mode.
    func startSoloMatch(format: MatchFormat) {
        var p1 = localPlayer
        let color = FletchingColor.current()
        p1.fletchingColorRaw = color.rawValue
        p1.bowColorHex = FletchingColor.currentBowHex(vane: color)
        let match = Match(
            format: format,
            player1: p1,
            player2: .soloGhost,
            targetMode: effectiveTargetMode,
            rangePack: effectiveRange?.rawValue
        )
        matchOrigin = .local
        currentGKMatch = nil
        route = .game(match)
    }

    func startOnlineMatch(format: MatchFormat) async {
        do {
            let match = try await gameCenter.findMatch(format: format, localPlayer: localPlayer, targetMode: effectiveTargetMode)
            // Joining an existing auto-match seeded as 3D Animals (e.g. a
            // legacy pre-playerGroup match) while not adult-verified:
            // decline rather than render animal targets.
            guard ContentGate.isMatchPlayable(match, isAdultVerified: ageGate.isAdultVerified) else {
                blockedAnimalMatch = BlockedAnimalMatch(match: match, origin: .gameCenter, gkMatch: nil)
                return
            }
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
        guard ContentGate.isMatchPlayable(match, isAdultVerified: ageGate.isAdultVerified) else {
            blockedAnimalMatch = BlockedAnimalMatch(match: match, origin: .gameCenter, gkMatch: gkMatch)
            return
        }
        matchOrigin = .gameCenter
        currentGKMatch = gkMatch
        route = .game(match)
    }

    /// Entry point used by the URL-scheme handler when the user taps "Take
    /// my turn" from an iMessage bubble. Routes directly to .game(match)
    /// with iMessage origin so GameView knows to bounce back to Messages
    /// instead of advancing locally after the arrow lands.
    func enterIMessageMatch(_ match: Match) {
        // Content gate: an animal-targets challenge can't be played without
        // adult verification. Hold it and let the UI offer verify/decline —
        // substitution isn't an option because both clients derive the same
        // stations from the shared seed + mode.
        guard ContentGate.isMatchPlayable(match, isAdultVerified: ageGate.isAdultVerified) else {
            blockedAnimalMatch = BlockedAnimalMatch(match: match, origin: .iMessage, gkMatch: nil)
            return
        }
        matchOrigin = .iMessage
        currentGKMatch = nil
        route = .game(match)
    }

    /// Retry a previously-blocked animal-targets match after the user
    /// completed age verification from the blocked-match alert. Re-enters
    /// through the same origin the match originally arrived on.
    ///
    /// The alert's "Verify Age" button must pass the match it captured
    /// BEFORE starting the async verification: dismissing the alert runs
    /// its isPresented setter, which clears `blockedAnimalMatch` while the
    /// age check is still in flight — retrying from the cleared property
    /// silently dropped the match after a successful verification.
    func retryBlockedAnimalMatch(_ captured: BlockedAnimalMatch? = nil) {
        guard let blocked = captured ?? blockedAnimalMatch,
              ContentGate.isMatchPlayable(blocked.match, isAdultVerified: ageGate.isAdultVerified) else {
            return
        }
        blockedAnimalMatch = nil
        switch blocked.origin {
        case .iMessage:
            enterIMessageMatch(blocked.match)
        case .gameCenter:
            if let gk = blocked.gkMatch {
                enterOnlineMatch(blocked.match, gkMatch: gk)
            } else {
                matchOrigin = .gameCenter
                currentGKMatch = nil
                route = .game(blocked.match)
            }
        case .local, .crossPlay:
            matchOrigin = .local
            route = .game(blocked.match)
        }
    }

    func finishMatch(_ match: Match) {
        // Drop the GK match reference once we hit results — the match is
        // closed out and any further updates from Game Center for this
        // match aren't actionable.
        currentGKMatch = nil

        // SOLO round complete: record the local personal best and roll
        // the round into the cumulative stats (arrows, bullseyes,
        // average) — but NOT into best-match-score, whose Game Center
        // board tracks threshold-capped 1v1 totals that a full solo
        // round would dwarf. Wins/streak boards are online-only and
        // untouched (wasLocalWin: nil).
        // A curated range pack (distances and wind are fixed, so scores are
        // not comparable with the free random range) never touches Game
        // Center or the cumulative stats that roll up to it. A solo round
        // keeps a local best for that range; everything else just ends.
        if !match.countsForGlobalBoards {
            if match.isSolo, let slug = match.rangePack {
                let bests = Self.rangeBests(for: slug)
                let score = match.score(for: .one)
                let isNewBest = bests.record(score: score, format: match.format, targetMode: .olympic)
                lastSoloResult = SoloResult(score: score,
                                            best: bests.best(format: match.format, targetMode: .olympic) ?? score,
                                            isNewBest: isNewBest)
            } else {
                lastSoloResult = nil
            }
            route = .results(match)
            return
        }

        if match.isSolo {
            let score = match.score(for: .one)
            let isNewBest = soloBests.record(
                score: score, format: match.format, targetMode: match.targetMode)
            lastSoloResult = SoloResult(
                score: score,
                best: soloBests.best(format: match.format, targetMode: match.targetMode) ?? score,
                isNewBest: isNewBest
            )
            let localId = gameCenter.localPlayer?.id ?? localPlayer.id
            let submission = LeaderboardStats.recordMatch(
                match,
                wasLocalWin: nil,
                localPlayerId: localId,
                countsForBestMatchScore: false
            )
            Task {
                await gameCenter.submitMatchLeaderboards(submission)
                // Dedicated SOLO board: full-round total. Gated inside
                // (auth + eligible target mode) — see SoloLeaderboard.
                await gameCenter.submitSoloRound(match)
            }
            route = .results(match)
            return
        }
        lastSoloResult = nil

        // Roll the just-completed match into the persisted leaderboard
        // stats (best match score, total bullseyes, win streak, etc.) and
        // push the resulting bag of values to Game Center.
        //
        // wasLocalWin is only meaningful for online matches — pass-and-play
        // and iMessage matches pass nil so the streak counter isn't touched
        // (those wins aren't competitive against the global pool).
        let localId = gameCenter.localPlayer?.id ?? localPlayer.id
        let wasLocalWin: Bool?
        switch matchOrigin {
        case .gameCenter:
            switch match.outcome {
            case .player1Won: wasLocalWin = match.player1.id == localId
            case .player2Won: wasLocalWin = match.player2.id == localId
            default:          wasLocalWin = false
            }
        case .local, .iMessage, .crossPlay:
            wasLocalWin = nil
        }
        let submission = LeaderboardStats.recordMatch(
            match,
            wasLocalWin: wasLocalWin,
            localPlayerId: localId
        )
        // Most-wins leaderboard fires only on an online win — the other
        // four submit on every match completion (BEST_SCORE keeps the
        // user's max, so resubmitting on every match is safe).
        Task {
            if wasLocalWin == true {
                await gameCenter.submitWin()
            }
            await gameCenter.submitMatchLeaderboards(submission)
        }

        route = .results(match)
    }

    func returnToMenu() {
        closeCrossPlay()
        matchOrigin = .local
        currentGKMatch = nil
        route = .menu
    }

    // MARK: - Cross-play (invite by link)

    /// Display name for the host in a cross-play lobby: the Game Center alias
    /// when signed in, otherwise a neutral localized "Archer".
    var crossPlayName: String {
        let gc = gameCenter.localPlayer?.displayName ?? ""
        return gc.isEmpty ? String(localized: "Archer") : String(gc.prefix(16))
    }

    /// Open a cross-play session (host or guest) and route to its lobby screen.
    func openCrossPlayLobby(format: MatchFormat, asGuest: Bool = false) {
        closeCrossPlay()
        let cp = CrossPlaySession(displayName: crossPlayName, asGuest: asGuest)
        cp.isPlayable = { [weak self] m in
            guard let self else { return false }
            return ContentGate.isMatchPlayable(m, isAdultVerified: self.ageGate.isAdultVerified)
        }
        cp.rangeForRematch = { [weak self] old in self?.rangeForNewMatch(from: old) }
        cp.onMatch = { [weak self, weak cp] match, isNew in
            guard let self, cp != nil else { return }
            self.matchOrigin = .crossPlay
            self.currentGKMatch = nil
            // An opponent shot that completes the match goes straight to results
            // (the local player's own final shot is finished by GameView).
            if match.isComplete, !isNew { self.finishMatch(match) } else { self.route = .game(match) }
        }
        crossPlay = cp
        route = .crossPlayLobby(format)
    }

    func startCrossPlayMatch(format: MatchFormat) {
        guard let cp = crossPlay else { return }
        cp.hostStart(format: format, targetMode: effectiveTargetMode, host: localPlayer,
                     rangePack: effectiveRange?.rawValue)
    }

    func closeCrossPlay() {
        crossPlay?.onMatch = nil
        crossPlay?.close()
        crossPlay = nil
    }

    /// The range a rematch may keep: the old one when it is still allowed for
    /// the local player, else the free random range.
    func rangeForNewMatch(from match: Match) -> String? {
        let pack = match.rangePack.flatMap(PackID.init(rawValue:))
        let allowed = ContentGate.sanitizedRange(pack, isAdultVerified: ageGate.isAdultVerified)
        return PackAccess.canStartMatch(onRange: allowed, unlocked: packStore.unlocked) ? allowed?.rawValue : nil
    }

    func rematch(from match: Match) {
        if matchOrigin == .crossPlay, let cp = crossPlay {
            cp.requestRematch()
            return
        }
        // Preserve the original match's targetMode so a rematch always uses
        // the same target style (changing it mid-series would be jarring) —
        // unless the age gate forbids animal targets, in which case the
        // fresh match is coerced to Olympic (a rematch is a NEW match, so
        // substitution is clean here).
        let rematch = Match(
            format: match.format,
            player1: match.player1,
            player2: match.player2,
            targetMode: ContentGate.sanitizedTargetMode(
                match.targetMode, isAdultVerified: ageGate.isAdultVerified),
            // Same range if the pack is still unlocked here; the rematch is a
            // NEW game, so the creator needs the pack (never a joiner).
            rangePack: rangeForNewMatch(from: match)
        )
        // Rematch is always a local match — pulling the opponent back into
        // a fresh online series requires another lobby trip.
        matchOrigin = .local
        currentGKMatch = nil
        route = .game(rematch)
    }

    // MARK: - Scene-phase gate (background-replay crash fix)

    /// Queue-until-active gate for Game Center turn events. Events that
    /// arrive while the app is backgrounded (push-delivered opponent
    /// turns) used to start the SceneKit replay + SFX immediately — iOS
    /// kills background GPU access, which crashed the app during the
    /// opponent's replay animation. ALL turn events now funnel through
    /// this gate: handled inline when active, queued and replayed in
    /// arrival order on the next didBecomeActive otherwise.
    /// Internal (not private) only so unit tests can submit events.
    lazy var turnEventGate = ScenePhaseGate<GameCenterManager.TurnEvent>(
        isActive: true
    ) { [weak self] event in
        self?.handleGameCenterTurnEvent(event)
    }

    /// Scene-phase hook (PinlineApp observes `\.scenePhase`). Only
    /// `.active` opens the gate — `.inactive` and `.background` both
    /// defer turn-event handling.
    func setScenePhaseActive(_ active: Bool) {
        turnEventGate.setActive(active)
    }

    /// Diagnostic surface: number of turn events deferred while inactive.
    var pendingTurnEventCount: Int { turnEventGate.pendingCount }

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

    /// Called by the scene-phase gate when a GameCenter turn event is
    /// released for handling (immediately while active; deferred to the
    /// next didBecomeActive when the event arrived in the background).
    /// Handles three cases:
    ///   1. Opponent ended their turn — update the in-flight match if it's
    ///      the same GK match we're already viewing, else surface as a
    ///      new active match (route to .game).
    ///   2. Match was completed by the opponent — route to .results.
    ///   3. Match was deleted — drop the local ref.
    private func handleGameCenterTurnEvent(_ event: GameCenterManager.TurnEvent) {
        switch event {
        case .turnEnded(let gkMatch):
            guard let data = gkMatch.matchData, !data.isEmpty,
                  let updated = try? JSONDecoder().decode(Match.self, from: data) else { return }
            // Content gate: never route a non-verified user into an
            // animal-targets game, even via a Game Center push. (Results
            // screens are fine — they show scores, not targets.)
            guard ContentGate.isMatchPlayable(updated, isAdultVerified: ageGate.isAdultVerified) else {
                blockedAnimalMatch = BlockedAnimalMatch(match: updated, origin: .gameCenter, gkMatch: gkMatch)
                return
            }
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

    // MARK: - Screenshot routing

    /// Route the app to a specific screen for App Store screenshot capture.
    /// Used by capture-appstore-previews.sh. Read from UserDefaults so the
    /// caller can set it once via `-pinlineScreenshotRoute <name>` launch
    /// argument and we pick it up at bootstrap time.
    /// Screenshot route "packs": the menu presents the pack sheet on appear.
    var screenshotShowsPacks = false
    /// Pack-sheet artwork: hold the bow mid-draw so its colours are visible.
    var screenshotShowsRig = false

    private func applyScreenshotRoute(_ name: String) {
        // Mark the session as screenshot-driven for ANY route — the
        // GameView's replay queue checks this and skips queuing the
        // opponent-shot cinematic so the capture lands on the
        // intended UI state (mid-match HUD / results / etc.)
        // instead of the WATCHING banner.
        isScreenshotMode = true
        // Deterministic players so the framing reads the same across runs.
        let hero = Player(
            id: "screenshot.local",
            displayName: "You",
            bowColorHex: "FF6D2A"
        )
        let villain = Player(
            id: Player.localChallenger.id,
            displayName: "Challenger",
            bowColorHex: "2E63C8"
        )

        switch name {
        case "menu":
            route = .menu

        case "lobby":
            route = .lobby(.classic)

        case "packs":
            // The pack sheet over the menu (IAP review screenshots).
            route = .menu
            screenshotShowsPacks = true

        case "pack-ladder", "pack-crosswind", "pack-nightfall", "pack-trail":
            // A real round on each paid range, for the pack-sheet artwork.
            let slug = String(name.dropFirst("pack-".count))
            let match = Match(format: .classic, player1: hero, player2: villain,
                              targetMode: slug == "trail" ? .animalsOnly : .olympic,
                              rangeSeed: 4242, rangePack: slug)
            matchOrigin = .local
            route = .game(match)

        case "pack-finishes", "pack-vanes":
            // The game with the paid finish / vane colour on the hero's bow.
            var star = hero
            if name == "pack-finishes" { star.bowColorHex = GearCatalog.BowFinish.gold.hex ?? "C9A227" }
            else { star.fletchingColorRaw = "pink"; star.bowColorHex = "E0457B" }
            let match = Match(format: .classic, player1: star, player2: villain,
                              targetMode: .olympic, rangeSeed: 4242)
            matchOrigin = .local
            screenshotShowsRig = true
            route = .game(match)

        case "game-olympic":
            // Mid-match Olympic shot. A few arrows recorded so the
            // HUD shows a real-looking running score.
            var match = Match(
                format: .classic,
                player1: hero,
                player2: villain,
                targetMode: .olympic,
                rangeSeed: 4242
            )
            match = seedPracticeShots(into: match, p1Total: 25, p2Total: 22)
            matchOrigin = .local
            route = .game(match)

        case "game-animals":
            // Same idea, but in 3D Animals so an animal target is in
            // the frame for the more memorable screenshot. Seed 54 lands
            // the captured station (end 3, arrow 1) on a daytime, clear
            // Forest Clearing with a wild boar at 29 m — the old seed
            // (9999) rolled NIGHT, and the store shot was a black field
            // with the target barely visible.
            var match = Match(
                format: .classic,
                player1: hero,
                player2: villain,
                targetMode: .animalsOnly,
                rangeSeed: 54
            )
            match = seedPracticeShots(into: match, p1Total: 18, p2Total: 15)
            matchOrigin = .local
            route = .game(match)

        case "results":
            // A completed Classic match with the hero winning. Lets the
            // capture frame the results screen with realistic totals.
            var match = Match(
                format: .classic,
                player1: hero,
                player2: villain,
                targetMode: .olympic,
                rangeSeed: 1337
            )
            match = seedPracticeShots(into: match, p1Total: 30, p2Total: 27)
            match.outcome = .player1Won
            matchOrigin = .local
            route = .results(match)

        default:
            route = .menu
        }
    }

    /// Manufacture a small number of recorded shots so the HUD and Results
    /// screens have realistic numbers during screenshot capture. Distributes
    /// totals roughly evenly across the format's arrows-per-end.
    private func seedPracticeShots(into match: Match, p1Total: Int, p2Total: Int) -> Match {
        var m = match
        let endsTaken = 2
        let perEnd = m.format.arrowsPerEnd
        m.endIndex = endsTaken
        m.arrowIndex = 0
        m.currentShooter = .one
        var p1: [Shot] = []
        var p2: [Shot] = []
        var p1Remaining = p1Total
        var p2Remaining = p2Total
        for endIdx in 0..<endsTaken {
            for arrowIdx in 0..<perEnd {
                let p1Score = min(p1Remaining, max(0, p1Total / (endsTaken * perEnd) + (arrowIdx.isMultiple(of: 2) ? 1 : 0)))
                let p2Score = min(p2Remaining, max(0, p2Total / (endsTaken * perEnd) + (arrowIdx == 1 ? 1 : 0)))
                p1Remaining -= p1Score
                p2Remaining -= p2Score
                let station = ShotStation(
                    distanceMeters: 30,
                    target: .olympic,
                    wind: Wind(headingRadians: 0, speedMetersPerSecond: 0),
                    sceneTheme: .forestClearing,
                    timeOfDay: .noon,
                    weather: .clear
                )
                p1.append(Shot(
                    endIndex: endIdx, arrowIndex: arrowIdx,
                    station: station,
                    chosenPinYards: 30,
                    aimOffset: AimOffset(xMeters: 0, yMeters: 0),
                    hitPoint: HitPoint(xMeters: 0, yMeters: 0),
                    score: p1Score,
                    holdSeconds: 2.0
                ))
                p2.append(Shot(
                    endIndex: endIdx, arrowIndex: arrowIdx,
                    station: station,
                    chosenPinYards: 30,
                    aimOffset: AimOffset(xMeters: 0, yMeters: 0),
                    hitPoint: HitPoint(xMeters: 0, yMeters: 0),
                    score: p2Score,
                    holdSeconds: 2.0
                ))
            }
        }
        m.shotsByPlayer = [.one: p1, .two: p2]
        return m
    }
}

// MARK: - UI-test fixture routes (DEBUG only)

#if DEBUG
extension GameSession {

    /// Seeded fixtures for `PinlineUITests`, selected by `-UITestRoute`.
    /// Every fixture is deterministic (fixed players, range seed and shot
    /// history) and sits one arrow away from the state under test so a
    /// single real shot exercises the transition — whatever that shot
    /// scores. Opponent replays are suppressed (`isScreenshotMode`) except
    /// in `game-replay`, which exists to show the replay banner.
    func applyUITestRoute(_ name: String) {
        let you = localPlayer
        let challenger = Player.localChallenger
        let remote = Player(id: "uitest.remote", displayName: "Robin", bowColorHex: "2E63C8")
        isScreenshotMode = true

        switch name {
        case "menu", "lobby", "game-olympic", "game-animals", "results":
            // The App Store capture fixtures, reused verbatim.
            applyScreenshotRoute(name)

        case "solo-last-arrow":
            // Solo Quickfire with 8 of 9 arrows shot: the next arrow ends
            // the round → solo results + personal best.
            var m = Match(format: .quickfire, player1: you, player2: .soloGhost,
                          targetMode: .olympic, rangeSeed: 4242)
            m.shotsByPlayer = [.one: Self.uiTestShots(ends: 0..<3, arrows: 3, score: 1, dropLast: 1)]
            m.endIndex = 2; m.arrowIndex = 2; m.currentShooter = .one
            matchOrigin = .local
            route = .game(m)

        case "results-solo":
            // A finished solo round whose score did NOT beat the stored
            // personal best → "Personal best: 25".
            var m = Match(format: .quickfire, player1: you, player2: .soloGhost,
                          targetMode: .olympic, rangeSeed: 4242)
            m.shotsByPlayer = [.one: Self.uiTestShots(ends: 0..<3, arrows: 3, score: 2)]
            m.endIndex = 3; m.arrowIndex = 0; m.outcome = .player1Won
            lastSoloResult = SoloResult(score: 18, best: 25, isNewBest: false)
            matchOrigin = .local
            route = .results(m)

        case "local-end-last-arrow":
            // Pass-and-play Quickfire, end 1, Challenger's last arrow of
            // the end → End summary → handoff back to player 1.
            var m = Match(format: .quickfire, player1: you, player2: challenger,
                          targetMode: .olympic, rangeSeed: 4242)
            m.shotsByPlayer = [
                .one: Self.uiTestShots(ends: 0..<1, arrows: 3, score: 1),
                .two: Self.uiTestShots(ends: 0..<1, arrows: 3, score: 1, dropLast: 1),
            ]
            m.endIndex = 0; m.arrowIndex = 2; m.currentShooter = .two
            matchOrigin = .local
            route = .game(m)

        case "local-match-last-arrow":
            // Pass-and-play Quickfire, final arrow of the match for the
            // Challenger. Player 1 has 17 (under the 18 early-win
            // threshold) and the Challenger 0, so any score (max 11) ends
            // the match with player 1 the winner.
            var m = Match(format: .quickfire, player1: you, player2: challenger,
                          targetMode: .olympic, rangeSeed: 4242)
            m.shotsByPlayer = [
                .one: Self.uiTestShots(ends: 0..<3, arrows: 3, score: 2, firstScore: 1),  // 1 + 8×2 = 17
                .two: Self.uiTestShots(ends: 0..<3, arrows: 3, score: 0, dropLast: 1),
            ]
            m.endIndex = 2; m.arrowIndex = 2; m.currentShooter = .two
            matchOrigin = .local
            route = .game(m)

        case "game-waiting":
            // Online match where the remote opponent is up → the
            // "Waiting for opponent" overlay.
            var m = Match(format: .quickfire, player1: you, player2: remote,
                          targetMode: .olympic, rangeSeed: 4242)
            m.shotsByPlayer = [.one: Self.uiTestShots(ends: 0..<1, arrows: 1, score: 5)]
            m.currentShooter = .two
            matchOrigin = .gameCenter
            currentGKMatch = nil
            route = .game(m)

        case "game-replay":
            // Online match, local player's turn, with the opponent's
            // unwatched arrow queued → opponent replay banner.
            isScreenshotMode = false
            var m = Match(format: .quickfire, player1: remote, player2: you,
                          targetMode: .olympic, rangeSeed: 4242)
            m.shotsByPlayer = [.one: Self.uiTestShots(ends: 0..<1, arrows: 1, score: 7)]
            m.currentShooter = .two
            matchOrigin = .gameCenter
            currentGKMatch = nil
            route = .game(m)

        case "deeplink-imessage":
            // An iMessage challenge arriving through the real URL path
            // (`pinline://match?payload=…` → DeepLink → enterIMessageMatch).
            let m = Match(format: .quickfire, player1: you, player2: remote,
                          targetMode: .olympic, rangeSeed: 4242)
            openUITestDeepLink(for: m)

        case "deeplink-animals":
            // Same, but a 3D Animals challenge — blocked (with an alert)
            // unless the age gate is adult-verified.
            let m = Match(format: .quickfire, player1: you, player2: remote,
                          targetMode: .animalsOnly, rangeSeed: 54)
            openUITestDeepLink(for: m)

        default:
            route = .menu
        }
    }

    /// Round-trip a fixture through the production deep-link encoding and
    /// parser, then hand it to the same entry point `onOpenURL` uses.
    private func openUITestDeepLink(for match: Match) {
        var comps = URLComponents()
        comps.scheme = "pinline"
        comps.host = "match"
        comps.queryItems = [URLQueryItem(name: "payload", value: MatchPayloadCodec.encode(match))]
        guard let url = comps.url, let parsed = DeepLink.match(from: url) else {
            route = .menu
            return
        }
        enterIMessageMatch(parsed)
    }

    /// `arrows` shots per end over `ends`, each scoring `score` (the first
    /// one `firstScore` when given), at a fixed
    /// 20 m calm Olympic station; `dropLast` trims the tail so a fixture
    /// can sit mid-end.
    private static func uiTestShots(ends: Range<Int>, arrows: Int, score: Int,
                                    firstScore: Int? = nil, dropLast: Int = 0) -> [Shot] {
        let station = ShotStation(
            distanceMeters: 20,
            target: .olympic,
            wind: Wind(headingRadians: 0, speedMetersPerSecond: 0),
            sceneTheme: .forestClearing,
            timeOfDay: .noon,
            weather: .clear
        )
        var shots: [Shot] = []
        for end in ends {
            for arrow in 0..<arrows {
                shots.append(Shot(
                    endIndex: end, arrowIndex: arrow,
                    station: station,
                    chosenPinYards: 20,
                    aimOffset: AimOffset(xMeters: 0, yMeters: 0),
                    hitPoint: HitPoint(xMeters: 0, yMeters: 0),
                    score: shots.isEmpty ? (firstScore ?? score) : score,
                    holdSeconds: 1.5
                ))
            }
        }
        return Array(shots.dropLast(dropLast))
    }
}
#endif
