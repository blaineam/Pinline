import SwiftUI
import SceneKit
import simd
import PinlineCore

struct GameView: View {

    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var audio: AudioManager
    @EnvironmentObject private var haptics: HapticsManager

    let initialMatch: Match
    @State private var match: Match
    @State private var shotEngine: ShotEngine?
    @State private var displayLink: DisplayLinkBridge?
    @State private var sightZoomed = false
    @State private var arrowFlying = false
    @State private var lastShot: Shot?
    @State private var showEndSummary = false
    @State private var resetNonce = 0
    @State private var scorePopup: ScorePopup?
    @State private var slowMo = false
    @State private var hapticStageMarker: DrawStage = .idle
    @State private var showTutorial = false
    /// Non-nil while the user is on the "Pass to <next shooter>" screen in a
    /// local match. Blocks setupNextShot until they tap Ready.
    @State private var awaitingHandoffTo: PlayerSlot?

    /// True while the local player has just completed their turn in an
    /// iMessage-originated match and we're showing the "Send your turn
    /// back via Messages" CTA. Cleared when the user navigates away.
    @State private var pendingIMessageReturn: Bool = false

    /// Opponent's most-recent arrow at the CURRENT station, queued for
    /// cinematic replay before the local player gets to draw. Cleared
    /// by `ArcherySceneView.onReplayDone`.
    @State private var replayShot: Shot?
    /// Set of Shot ids the local player has already watched as
    /// opponent replays — prevents re-playing the same replay if
    /// SwiftUI re-mounts the view (e.g. after a Settings sheet
    /// dismissal).
    @State private var replayedShotIDs: Set<UUID> = []

    init(initialMatch: Match) {
        self.initialMatch = initialMatch
        _match = State(initialValue: initialMatch)
    }

    var body: some View {
        ZStack {
            // Loading splash — rendered IMMEDIATELY on mount so the rematch /
            // online-match tap gets visible confirmation before the heavy
            // SceneKit scene init runs. The engine is created on the next
            // runloop tick via setupNextShot()'s onAppear, so SwiftUI gets at
            // least one frame to paint this splash before the main thread
            // is taxed by ArcheryScene/SCNView allocation.
            if shotEngine == nil {
                LoadingSplash()
            }

            if let engine = shotEngine {
                ArcherySceneView(
                    engine: engine,
                    fireTrigger: arrowFlying,
                    shot: lastShot,
                    resetNonce: resetNonce,
                    shooterBowColorHex: match.player(at: match.currentShooter).bowColorHex,
                    shooterFletchingColorRaw: match.player(at: match.currentShooter).fletchingColorRaw,
                    onImpactSFX: { [weak audio = audio] score in
                        audio?.playImpact(score: score)
                    },
                    onArrowLanded: handleArrowLanded,
                    replayShot: replayShot,
                    opponentBowColorHex: match.player(at: match.currentShooter.opponent).bowColorHex,
                    opponentFletchingColorRaw: match.player(at: match.currentShooter.opponent).fletchingColorRaw,
                    onReplayReleaseSFX: { [weak audio = audio] in audio?.playRelease() },
                    onReplayDone: {
                        if let r = replayShot { replayedShotIDs.insert(r.id) }
                        replayShot = nil
                    }
                )
                .ignoresSafeArea()
                .scaleEffect(slowMo ? 1.05 : 1.0)
                .animation(.easeOut(duration: 0.5), value: slowMo)

                HUDView(
                    match: match,
                    engine: engine,
                    sightZoomed: $sightZoomed
                )
                .opacity(showTutorial ? 0.35 : 1.0)

                // Sight overlay — peep aperture and pins driven by engine.stage
                // internally. Hit-testing is managed per-element inside SightView so
                // the pin picker buttons receive taps while the rest passes through.
                SightView(engine: engine)

                BowControlOverlay(
                    engine: engine,
                    sightZoomed: $sightZoomed,
                    onRelease: handleRelease
                )
                // Disable taps ONLY for online / iMessage matches when
                // it's the opponent's turn. Pass-and-play always keeps
                // the controls live — both players share the device, so
                // whichever slot is the active shooter, the touches
                // belong to whoever's holding the phone.
                .allowsHitTesting(!shouldLockControls)
                .opacity(shouldLockControls ? 0.0 : 1.0)
                .onChange(of: engine.stage) { _, newStage in
                    handleStageChange(newStage)
                }

                if let popup = scorePopup {
                    ScorePopupView(popup: popup)
                        .allowsHitTesting(false)
                        // No transition — same iOS 26 SwiftUI lag pattern
                        // that caused the 500ms main menu hold. Identity
                        // transition = instant appear/disappear.
                        .transition(.identity)
                }

                if let replay = replayShot {
                    let opp = match.player(at: match.currentShooter.opponent)
                    OpponentReplayBanner(
                        opponentName: opp.localizedDisplayName,
                        score: replay.score,
                        // **Banner border tint comes from the
                        // FletchingColor (the user's actual pick),
                        // not the slot-default bowColorHex.** Earlier
                        // this used bowColorHex which always reads
                        // as red for slot 1 and blue for slot 2
                        // regardless of either player's preference,
                        // so the border read as "wrong colour" the
                        // moment a player customised their
                        // fletching.
                        opponentTint: (FletchingColor(rawValue: opp.fletchingColorRaw) ?? .white).swiftUIColor
                    )
                    .allowsHitTesting(false)
                    .transition(.identity)
                }
            }

            if showEndSummary {
                EndSummaryOverlay(match: match) {
                    showEndSummary = false
                    // End summary already serves as a natural handoff — in a
                    // local match, follow it with the per-arrow pass screen
                    // unless the match just ended.
                    if isLocalMatch && !match.isComplete {
                        awaitingHandoffTo = match.currentShooter
                    } else {
                        setupNextShot()
                    }
                }
            }

            // Pass-and-play handoff — local matches only. Blocks setupNextShot
            // until the device-holder confirms.
            if let slot = awaitingHandoffTo {
                HandoffOverlay(player: match.player(at: slot)) {
                    haptics.uiSelect()
                    awaitingHandoffTo = nil
                    setupNextShot()
                }
                .transition(.opacity)
            }

            // Online (Game Center) waiting-for-opponent overlay. Shows
            // when the local player has submitted their turn and we're
            // waiting on the opponent. The opponent's turn will arrive
            // via GKLocalPlayerListener → handleGameCenterTurnEvent and
            // bump the route's match value, which clears this state.
            if isOnlineMatch && !isLocalTurn && !match.isComplete && shotEngine != nil {
                WaitingForOpponentOverlay(opponentName: opponentName) {
                    // "Back to menu" — user can leave the waiting screen
                    // without losing the match; it stays alive in Game
                    // Center and they'll be notified when their opponent
                    // plays.
                    haptics.uiSelect()
                    DispatchQueue.main.async {
                        session.returnToMenu()
                    }
                }
                .transition(.opacity)
            }

            // Cross-play status: whose turn it is, plus a blocking card when the
            // connection or the opponent drops (the app itself stays usable).
            if let cp = crossPlay, shotEngine != nil, !match.isComplete {
                CrossPlayStatusOverlay(
                    cp: cp,
                    opponentName: opponentName,
                    myTurn: isLocalTurn,
                    onLeave: {
                        haptics.uiSelect()
                        DispatchQueue.main.async { session.returnToMenu() }
                    }
                )
            }

            // iMessage post-turn handoff — local player completed their
            // arrow, now they need to send the bubble back. The CTA opens
            // Messages so they can pick the conversation; the extension
            // reads the pending payload from App Group storage.
            if isIMessageMatch && pendingIMessageReturn {
                IMessageReturnOverlay {
                    // Open Messages app — the extension will activate and
                    // show the "Send your turn" CTA based on the App
                    // Group payload we just wrote.
                    if UITestMode.opensExternalURLs, let url = URL(string: "messages://") {
                        UIApplication.shared.open(url)
                    }
                    DispatchQueue.main.async {
                        session.returnToMenu()
                    }
                }
                .transition(.opacity)
            }

            if showTutorial, let engine = shotEngine {
                TutorialOverlay(stage: engine.stage, onDismiss: {
                    session.completeTutorial()
                    showTutorial = false
                })
            }

            // Back button - small corner exit
            GeometryReader { geo in
            VStack {
                HStack {
                    Button {
                        haptics.uiSelect()
                        // Defer the route change so the button's tap-state
                        // can render before SwiftUI starts the menu compose.
                        DispatchQueue.main.async {
                            session.returnToMenu()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.bold())
                            .frame(width: 32, height: 32)
                            // Opaque tinted fill — was .ultraThinMaterial.
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                            .foregroundStyle(.white)
                    }
                    .accessibilityIdentifier("game.close")
                    .padding(.leading, PlayLayout.closeLeading(geo.size))
                    .padding(.top, PlayLayout.closeTop(geo.size))
                    Spacer()
                }
                Spacer()
            }
            }
        }
        .onAppear {
            showTutorial = !session.tutorialSeen
            DispatchQueue.main.async {
                setupNextShot()
            }
        }
        .onChange(of: session.route) { _, newRoute in
            // When the GK turn listener fires for an opponent's move,
            // GameSession sets `route = .game(updatedMatch)` for the SAME
            // match.id. SwiftUI keeps THIS GameView alive (because the
            // `.id(match.id)` modifier sees the same id), so our
            // @State match doesn't auto-update — sync it here, then
            // re-seed the ShotEngine if it's now the local player's turn.
            guard case .game(let routed) = newRoute, routed.id == match.id else { return }
            // Only act on a genuine update (different state, e.g. opponent
            // recorded a shot or end advanced).
            guard routed.endIndex != match.endIndex
                    || routed.arrowIndex != match.arrowIndex
                    || routed.shotsByPlayer != match.shotsByPlayer
                    || routed.currentShooter != match.currentShooter else { return }
            match = routed
            // If it's now the local player's turn, build a fresh engine
            // for the new station so they can draw immediately.
            if isLocalTurn && !routed.isComplete {
                setupNextShot()
            }
        }
        .onDisappear {
            displayLink?.invalidate()
            displayLink = nil
            shotEngine = nil
            lastShot = nil
            scorePopup = nil
        }
    }

    /// drawProgress 0…1 derived from the engine's stage — drives the SightView's
    /// aperture and pin scale.
    private func drawProgressValue(for stage: DrawStage) -> Double {
        switch stage {
        case .idle, .released: return 0
        case .drawing(let p): return Double(p)
        case .fullDraw, .overdraw: return 1
        }
    }

    /// True when this match was created via "Pass-and-play" (the second
    /// player slot is the local-challenger sentinel). Online matches have a
    /// real Game Center player ID for player 2.
    private var isLocalMatch: Bool {
        match.player2.id == Player.localChallenger.id
    }

    /// True when this match's origin is `.gameCenter` — drives the
    /// post-arrow flow (call `endTurn` instead of `setupNextShot`) and
    /// the "Waiting for opponent" overlay.
    private var isOnlineMatch: Bool {
        session.matchOrigin == .gameCenter
    }

    /// True when this match was opened from an iMessage bubble. After an
    /// arrow lands we stash the updated payload and surface a "Send turn
    /// back" CTA instead of advancing locally.
    private var isIMessageMatch: Bool {
        session.matchOrigin == .iMessage
    }

    /// True for an invite-by-link match over a Tether relay lobby. Both peers
    /// shoot with the deterministic `ShotSim` (recorded as an input script) so
    /// the opponent can re-simulate and verify every shot.
    private var crossPlay: CrossPlaySession? {
        session.matchOrigin == .crossPlay ? session.crossPlay : nil
    }

    /// The local player's Game Center / iMessage id (whichever's
    /// authenticated). Used to compute whose turn it is in the match.
    /// Falls back to `session.localPlayer.id` if Game Center isn't
    /// authenticated — keeps pass-and-play matches working.
    private var localPlayerId: String {
        session.gameCenter.localPlayer?.id ?? session.localPlayer.id
    }

    /// True iff it's the local player's turn to shoot. Always true for
    /// pass-and-play (Match.isLocalTurn returns true when neither slot's
    /// id matches the local player — the device is the shared "shooter").
    private var isLocalTurn: Bool {
        if let cp = crossPlay { return cp.isMyTurn(in: match) }
        return match.isLocalTurn(localPlayerId: localPlayerId)
    }

    /// Should the bow controls be locked because it's the opponent's turn?
    ///
    /// ONLY applies to online / iMessage matches — in pass-and-play, BOTH
    /// players shoot from the same device, so the bow is always available
    /// regardless of which slot is the current shooter. Without this gate,
    /// player 2 in a pass-and-play match would have their controls hidden
    /// because `Match.localPlayerSlot(matching:)` resolves to `.one` (the
    /// local user built player1) and `isLocalTurn` reads as false the
    /// moment the match advances `currentShooter` to `.two`. That was the
    /// "player 2 can never take their first turn" lockup.
    private var shouldLockControls: Bool {
        if replayShot != nil { return true }
        if let cp = crossPlay { return !cp.isMyTurn(in: match) || !cp.isOnline || !cp.opponentPresent }
        guard isOnlineMatch || isIMessageMatch else { return false }
        return !isLocalTurn
    }

    /// Display name of the opponent — the player whose slot is NOT the
    /// local player's. Used in the "Waiting for opponent" overlay.
    private var opponentName: String {
        if let cp = crossPlay { return match.player(at: cp.mySlot.opponent).localizedDisplayName }
        guard let slot = match.localPlayerSlot(matching: localPlayerId) else {
            return match.player2.localizedDisplayName
        }
        return match.player(at: slot.opponent).localizedDisplayName
    }

    private func setupNextShot() {
        if match.isComplete {
            session.finishMatch(match)
            return
        }
        guard let station = MatchEngine.currentStation(for: match) else {
            session.finishMatch(match)
            return
        }
        let engine = ShotEngine(
            station: station,
            endIndex: match.endIndex,
            arrowIndex: match.arrowIndex,
            config: session.screenshotShowsRig
                ? DrawConfig(drawDuration: 8, holdToOverdraw: 600, baseSwayRadiusMeters: 0, swayGrowthPerSecond: 0)
                : .default,
            // Cross-play: fixed-step pure sim, seeded identically on both peers.
            deterministicSeed: crossPlay == nil ? nil : ShotNet.shotSeed(for: match)
        )
        shotEngine = engine
        if session.screenshotShowsRig {
            // Pack-sheet artwork: a slow draw so the bow is in view, unzoomed.
            // Then freeze the engine ~2.5 s in (draw ≈ 30%), so a slow capture can't
            // run the draw on to full draw and the scope view.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { engine.beginDraw() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { displayLink?.invalidate() }
        }
        lastShot = nil
        arrowFlying = false
        sightZoomed = false
        scorePopup = nil
        hapticStageMarker = .idle
        // Reset the landing-guard for the next shot, otherwise the next handleArrowLanded
        // would bail out as a duplicate.
        processedLandingForShot = nil

        displayLink?.invalidate()
        displayLink = DisplayLinkBridge { engine.tick() }
        resetNonce += 1

        // Queue the opponent's most-recent arrow for cinematic
        // replay before the local player draws. The replay used to
        // gate on station match — only the second shooter per arrow
        // index saw a replay — but the user wanted BOTH players to
        // see their opponent's previous turn. The coordinator
        // handles temporarily swapping the scene to the replayed
        // shot's station before playing the cinematic, then restores
        // the current station before the live shot.
        let oppSlot = match.currentShooter.opponent
        if let candidate = match.shotsByPlayer[oppSlot]?.last,
           !replayedShotIDs.contains(candidate.id),
           !(crossPlay != nil && !isLocalTurn),   // never replay my own arrow while the friend shoots
           !session.isScreenshotMode {
            replayShot = candidate
        } else {
            replayShot = nil
        }
    }

    private func handleStageChange(_ stage: DrawStage) {
        // Granular haptic cues + auto sight zoom on full draw.
        switch (hapticStageMarker, stage) {
        case (.idle, .drawing):
            haptics.drawStarted()
        case (.drawing, .fullDraw):
            haptics.fullDrawReached()
            withAnimation(.easeInOut(duration: 0.25)) { sightZoomed = true }
        case (.fullDraw, .overdraw):
            haptics.overdrawWarning()
        default:
            break
        }
        switch stage {
        case .idle, .released, .drawing:
            if sightZoomed { withAnimation(.easeInOut(duration: 0.18)) { sightZoomed = false } }
        case .fullDraw, .overdraw:
            if !sightZoomed { withAnimation(.easeInOut(duration: 0.25)) { sightZoomed = true } }
        }
        // Overdraw auto-release safety: if the engine fired the shot on its own
        // (player held past holdToOverdraw + 1s without lifting), the touch-up
        // handler may never run. Detect the .released stage here and trigger the
        // arrow-flight flow exactly once.
        if case .released = stage,
           !arrowFlying,
           let engine = shotEngine,
           let auto = engine.completedShot,
           lastShot?.id != auto.id {
            startArrowFlight(for: auto)
        }
        hapticStageMarker = stage
    }

    private func handleRelease() {
        guard let engine = shotEngine else { return }
        // If the engine has already auto-fired (overdraw), use its stored shot;
        // otherwise pull a new one via release().
        let shot: Shot
        if let already = engine.completedShot, lastShot?.id != already.id, !arrowFlying {
            shot = already
        } else if let manual = engine.release() {
            shot = manual
        } else {
            return
        }
        // Per-shot diagnostic logging stripped for the perf pass. It was
        // useful while diagnosing the pin/arrow alignment bug but now
        // every release fired 10+ print()s plus 9 String(format:) calls
        // on the main thread — contributing to the "tap feels frozen"
        // perception on iPhone 17 Pro Max. If we need this again, gate
        // it behind a #if DEBUG flag or a runtime toggle.
        startArrowFlight(for: shot)
    }

    private func startArrowFlight(for shot: Shot) {
        haptics.arrowReleased()
        audio.playRelease()
        arrowFlying = true
        lastShot = shot
        if shot.score >= 8 {
            slowMo = true
        }
        // Safety fallback: force-advance if SCNAction completion is somehow missed.
        let snapshotShot = shot
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.5) {
            if self.arrowFlying && self.lastShot?.id == snapshotShot.id {
                pinlog("startArrowFlight 7.5s watchdog FIRED — forcing landed")
                self.handleArrowLanded()
            }
        }
    }

    @State private var processedLandingForShot: UUID?

    private func handleArrowLanded() {
        guard let shot = lastShot else { return }
        // Idempotent: protect against the fallback firing after a real completion.
        guard processedLandingForShot != shot.id else { return }
        processedLandingForShot = shot.id

        // Impact SFX: cinematic shots (score >= 8) had it played at the
        // impact moment via onImpactSFX; non-cinematic shots play here.
        if shot.score < 8 {
            audio.playImpact(score: shot.score)
        }
        haptics.arrowLanded(score: shot.score)

        let endBefore = match.endIndex
        match = MatchEngine.recordShot(shot, in: match)
        let endChanged = match.endIndex > endBefore
        // Cross-play: ship the recorded input script + the resulting shot; the
        // friend's device re-simulates the script and must reproduce this exact shot.
        if let cp = crossPlay, let script = shotEngine?.recordedScript {
            cp.submitLocal(shot: shot, script: script, matchAfter: match)
        }

        // Defer scorePopup assignment to the next runloop tick so SwiftUI
        // can finish processing the match @State change before another
        // @State change starts. (Retained from the freeze-diagnosis pass —
        // splitting the state updates over two runloop ticks empirically
        // resolved the late-shot freeze.)
        let popupScore = shot.score
        DispatchQueue.main.async {
            scorePopup = ScorePopup(score: popupScore, isMax: popupScore >= 10)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if !UITestMode.holdsScorePopup { scorePopup = nil }
            slowMo = false
        }
        #if DEBUG
        if UITestMode.holdsScorePopup {
            DispatchQueue.main.asyncAfter(deadline: .now() + UITestMode.scorePopupHold) {
                scorePopup = nil
            }
        }
        #endif

        let isEndBoundary = endChanged && !match.isComplete
        let nowComplete = match.isComplete

        let landedShotID = shot.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if nowComplete {
                // PRE-CLEAR the heavy GameView state BEFORE the route
                // change so SwiftUI's diff between GameView and ResultsView
                // is cheaper. The ShotEngine + DisplayLink + SCN bindings
                // were keeping GameView "fat" during the route swap, which
                // contributed to the 5-10s Game→Results stall.
                displayLink?.invalidate()
                displayLink = nil
                shotEngine = nil
                lastShot = nil
                scorePopup = nil
                // Pause the procedural ambient music — its 24-second
                // scheduleNextLoop dispatch chain was contending with
                // SwiftUI's compose work for ResultsView (the user
                // observed Results not fully showing up until "the music
                // stopped"). Music resumes automatically on the next
                // returnToMenu().
                audio.stopAmbient()
                // For online matches, submit the final turn to Game Center
                // BEFORE routing to results so the opponent gets the
                // final state via the listener. For iMessage matches,
                // stash the final payload + show the return CTA. Local
                // matches go straight to results.
                if isOnlineMatch {
                    let finalMatch = match
                    Task { @MainActor in
                        await session.submitOnlineTurn(finalMatch)
                        session.finishMatch(finalMatch)
                    }
                } else if isIMessageMatch {
                    // Save final payload + bounce to Messages.
                    IMessageMatchBridge.savePendingTurn(match)
                    pendingIMessageReturn = true
                } else {
                    DispatchQueue.main.async {
                        session.finishMatch(match)
                    }
                }
            } else if isEndBoundary {
                showEndSummary = true
            } else if isOnlineMatch {
                // ONE arrow = ONE online turn. Hand off to opponent.
                // The opponent's response will arrive via the GK turn
                // listener, which decodes the updated match and re-routes
                // back to .game(updatedMatch).
                let landedMatch = match
                Task { @MainActor in
                    await session.submitOnlineTurn(landedMatch)
                    // Drop the in-flight engine. The "Waiting for
                    // opponent" overlay shows because !isLocalTurn.
                    displayLink?.invalidate()
                    displayLink = nil
                    shotEngine = nil
                    lastShot = nil
                    scorePopup = nil
                }
            } else if isIMessageMatch {
                // ONE arrow = ONE iMessage turn. Save the payload and
                // surface the "Send your turn" CTA. The actual bubble
                // send happens in the extension when the user re-opens
                // the conversation.
                IMessageMatchBridge.savePendingTurn(match)
                displayLink?.invalidate()
                displayLink = nil
                shotEngine = nil
                lastShot = nil
                scorePopup = nil
                pendingIMessageReturn = true
            } else if isLocalMatch {
                awaitingHandoffTo = match.currentShooter
            } else {
                setupNextShot()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
            // Recovery: if we're still stuck on this shot's landing (shotEngine still
            // points at the released engine, no new engine created), force-progress.
            let stillStuck: Bool
            if let stage = self.shotEngine?.stage, case .released = stage {
                stillStuck = self.shotEngine?.completedShot?.id == landedShotID
            } else {
                stillStuck = false
            }
            if stillStuck {
                if self.match.isComplete {
                    self.session.finishMatch(self.match)
                } else if !self.showEndSummary {
                    self.setupNextShot()
                }
            }
        }
    }
}

// MARK: - Score popup model + view

struct ScorePopup: Identifiable {
    let id = UUID()
    let score: Int
    let isMax: Bool

    var label: String {
        if score == 0 { return String(localized: "MISS") }
        if score == 11 { return "X" }
        return "\(score)"
    }
    var color: Color {
        switch score {
        case 11, 10: return .yellow
        case 9, 8: return .red
        case 7, 6: return .blue
        case 0: return .gray
        default: return .white
        }
    }
}

struct ScorePopupView: View {
    let popup: ScorePopup
    // No internal animations — they were suspected to be holding the
    // main thread across many shots and contributing to the late freeze.
    // Popup just appears at its final position.
    private let lift: CGFloat = 40

    var body: some View {
        VStack {
            Text(popup.label)
                .accessibilityIdentifier("game.scorePopup")
                .font(.system(size: popup.isMax ? 140 : 96, weight: .black, design: .rounded))
                .foregroundStyle(popup.color)
                .shadow(color: popup.color.opacity(0.7), radius: popup.isMax ? 36 : 18)
                .offset(y: -lift)
            if popup.isMax {
                Text("BULLSEYE")
                    .font(.title3.bold())
                    .foregroundStyle(.yellow)
                    .padding(.top, -8)
                    .offset(y: -lift)
            }
        }
    }
}

// MARK: - Loading splash

/// Lightweight splash rendered during the moment between GameView mounting
/// and ShotEngine + ArcheryScene becoming ready. Pure SwiftUI — no SceneKit,
/// no heavy work — so it can paint instantly on the same frame as the
/// rematch / start-match button tap. Without this, the user perceives the
/// route change as a 1-2 second freeze while SwiftUI is busy allocating the
/// SCN scene tree before any pixel of the new screen is painted.
struct LoadingSplash: View {
    @State private var spin = false
    private let peepGreen = Color(red: 0.78, green: 0.95, blue: 0.20)

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.10, blue: 0.22),
                    Color(red: 0.15, green: 0.22, blue: 0.42)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                // Peep-ring + spinning arrow tip — references the in-game sight.
                ZStack {
                    Circle()
                        .stroke(peepGreen, lineWidth: 4)
                        .frame(width: 84, height: 84)
                        .shadow(color: peepGreen.opacity(0.6), radius: 18)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 32, weight: .heavy))
                        .foregroundStyle(.white)
                        .rotationEffect(.degrees(spin ? 360 : 0))
                }

                Text("LOADING RANGE")
                    .accessibilityIdentifier("game.loading")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .tracking(5)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                spin = true
            }
        }
    }
}

// MARK: - DisplayLink bridge

final class DisplayLinkBridge {
    private var link: CADisplayLink?
    private let target: BridgeTarget
    init(tick: @escaping () -> Void) {
        let t = BridgeTarget(block: tick)
        self.target = t
        let l = CADisplayLink(target: t, selector: #selector(BridgeTarget.fire))
        // Throttle to 30 fps. ShotEngine.tick publishes 3-4 properties
        // on every fire (sightOffset, aimAdjust, holdSeconds, stage)
        // and every SwiftUI view that observes the engine re-runs its
        // body for each batch. At 60 fps that was many body re-evals
        // per second across four observers on a complex SceneKit-
        // loaded main thread. 30 fps gives sway the same visual
        // cadence (the eye doesn't track sub-30 Hz sway differences)
        // and halves the SwiftUI cost. SceneKit's own render loop
        // still runs at the screen's native refresh rate.
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        l.add(to: .main, forMode: .common)
        self.link = l
    }
    func invalidate() { link?.invalidate(); link = nil }
}

private final class BridgeTarget: NSObject {
    private let block: () -> Void
    init(block: @escaping () -> Void) { self.block = block }
    @objc func fire() { block() }
}

// MARK: - Opponent shot replay banner

/// Loud, full-width ribbon shown while the opponent's previous arrow
/// at this station is being cinematically replayed, plus a pulsing
/// screen border tinted with the opponent's bow colour. Unmistakable
/// "you are watching, not shooting" cue — the user asked for the
/// replay path to be obvious so they don't accidentally try to draw
/// during the playback.
struct OpponentReplayBanner: View {
    let opponentName: String
    let score: Int
    let opponentTint: Color

    @State private var pulse: Bool = false

    private var scoreLabel: String {
        if score == 0 { return String(localized: "MISS") }
        if score == 11 { return "X" }
        return "\(score)"
    }

    var body: some View {
        ZStack {
            // Corner radius matches the device screen so the border
            // hugs the rounded edge instead of having its square
            // corners cropped by the display mask.
            RoundedRectangle(cornerRadius: DeviceScreenCorner.radius,
                             style: .continuous)
                .stroke(opponentTint.opacity(pulse ? 0.85 : 0.45), lineWidth: 6)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true),
                           value: pulse)

            VStack(spacing: 0) {
                // Push past the top-row HUD (PlayerScoreChip + EndPill)
                // so the ribbon sits in a dedicated band.
                Spacer().frame(height: 130)
                // Black or white text picked dynamically so the
                // ribbon stays readable on any opponent tint — white
                // fletching would otherwise produce invisible
                // white-on-white text.
                let ribbonText = opponentTint.bestReadableForeground
                HStack(spacing: 12) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 22, weight: .bold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("REPLAY — \(opponentName.uppercased())'S LAST SHOT")
                            .accessibilityIdentifier("replayBanner.title")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .tracking(2)
                            .foregroundStyle(ribbonText)
                        Text("Score: \(scoreLabel)")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(ribbonText.opacity(0.85))
                    }
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(
                    LinearGradient(
                        colors: [opponentTint.opacity(0.95), opponentTint.opacity(0.7)],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
                .foregroundStyle(ribbonText)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 12)

                Spacer()

                // **"Watching" pill rendered DOWN where the aim
                // bar normally sits.** Earlier it floated at
                // `.bottom, 160` which on iPhone overlapped the
                // StationInfoCard / WindReadout chips (target
                // details + wind speed) — the user explicitly asked
                // to move it out of that band. The BowControlOverlay
                // hides itself during replay so the bottom of the
                // screen is empty and the perfect home for this
                // status pill.
                HStack(spacing: 10) {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text("WATCHING — Controls locked")
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .tracking(1.5)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.7))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(opponentTint.opacity(0.8), lineWidth: 1.5))
                .padding(.bottom, 28)
            }
        }
        .onAppear { pulse = true }
    }
}

// MARK: - Waiting-for-opponent overlay (Game Center turn-based)

/// Shown after the local player submits their arrow over Game Center.
/// Blocks BowControlOverlay until the opponent ends their turn — at
/// which point GKLocalPlayerListener fires and the game advances.
///
/// Provides a "Back to menu" CTA so the user can leave the waiting
/// screen without forfeiting the match; the match stays alive in
/// Game Center and they'll be pulled back via push when it's their
/// turn again.
struct WaitingForOpponentOverlay: View {
    let opponentName: String
    let onBackToMenu: () -> Void

    private let peepGreen = Color(red: 0.78, green: 0.95, blue: 0.20)

    var body: some View {
        ZStack {
            Color.black.opacity(0.82).ignoresSafeArea()

            VStack(spacing: 28) {
                Text("WAITING FOR OPPONENT")
                    .accessibilityIdentifier("waiting.title")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .tracking(5)
                    .foregroundStyle(.white.opacity(0.7))

                Image(systemName: "hourglass")
                    .font(.system(size: 64, weight: .bold))
                    .foregroundStyle(peepGreen)
                    .shadow(color: peepGreen.opacity(0.5), radius: 18)

                VStack(spacing: 6) {
                    Text(opponentName)
                        .accessibilityIdentifier("waiting.opponent")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text("is taking their turn")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                    Text("You'll be notified when it's your shot.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.top, 6)
                }

                Button(action: onBackToMenu) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left")
                        Text("Back to menu")
                    }
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 14)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                }
                .accessibilityIdentifier("waiting.backToMenu")
                .padding(.top, 10)
            }
            .padding(40)
        }
        .transition(.opacity)
    }
}

// MARK: - iMessage return overlay

/// Shown after the local player completes their arrow in an iMessage-
/// originated match. Tells them their turn is ready to send and routes
/// back to Messages so the extension can insert the new bubble.
struct IMessageReturnOverlay: View {
    let onSendBack: () -> Void

    private let peepGreen = Color(red: 0.78, green: 0.95, blue: 0.20)

    var body: some View {
        ZStack {
            Color.black.opacity(0.82).ignoresSafeArea()

            VStack(spacing: 26) {
                Text("TURN COMPLETE")
                    .accessibilityIdentifier("imessageReturn.title")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .tracking(5)
                    .foregroundStyle(.white.opacity(0.7))

                Image(systemName: "paperplane.fill")
                    .font(.system(size: 56, weight: .bold))
                    .foregroundStyle(peepGreen)
                    .shadow(color: peepGreen.opacity(0.55), radius: 18)

                VStack(spacing: 6) {
                    Text("Send your turn back")
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Open Messages, return to the conversation, and tap the Pinline app to send your updated turn.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 18)
                }

                Button(action: onSendBack) {
                    HStack(spacing: 10) {
                        Image(systemName: "message.fill")
                        Text("Open Messages")
                    }
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 14)
                    .background(
                        LinearGradient(colors: [peepGreen, peepGreen.opacity(0.75)],
                                       startPoint: .top, endPoint: .bottom)
                    )
                    .clipShape(Capsule())
                    .shadow(color: peepGreen.opacity(0.55), radius: 14)
                }
                .accessibilityIdentifier("imessageReturn.open")
                .padding(.top, 6)
            }
            .padding(40)
        }
        .transition(.opacity)
    }
}

// MARK: - Pass-and-play handoff overlay

/// Shown between arrows in a local match — tells the device-holder to pass to
/// the next shooter, with a bow-colour preview so it's instantly obvious who's
/// up. The "Ready" button advances the game (loads the next ShotEngine).
struct HandoffOverlay: View {
    let player: Player
    let onReady: () -> Void

    @State private var pulse: CGFloat = 1.0

    var body: some View {
        ZStack {
            // Dim the live game so the overlay reads as a "stop here" screen.
            Color.black.opacity(0.82)
                .ignoresSafeArea()

            VStack(spacing: 28) {
                Text("PASS THE DEVICE")
                    .accessibilityIdentifier("handoff.title")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .tracking(6)
                    .foregroundStyle(.white.opacity(0.7))

                // Big avatar circle in the next shooter's bow color so the
                // user sees at a glance whose turn it is. Avatar
                // foreground picks black or white dynamically against
                // the bow colour so light hues don't produce
                // invisible white-on-white avatars.
                let bowColor = Color(uiColor: UIColor(hex: player.bowColorHex))
                ZStack {
                    Circle()
                        .fill(bowColor)
                        .frame(width: 132, height: 132)
                        .shadow(color: bowColor.opacity(0.55), radius: 28)
                    Image(systemName: player.avatarSymbol)
                        .font(.system(size: 70, weight: .black))
                        .foregroundStyle(bowColor.bestReadableForeground)
                }
                .scaleEffect(pulse)
                // Removed .repeatForever pulse animation — SwiftUI's
                // repeatForever animations have been causing main-thread
                // contention / freezes on iOS 26 (same pattern as the
                // MainMenu sun rotation). Avatar is now static. If we want
                // it pulsing back later, drive it with a CADisplayLink or
                // a TimelineView instead.

                VStack(spacing: 6) {
                    Text(player.localizedDisplayName)
                        .accessibilityIdentifier("handoff.player")
                        .font(.system(size: 30, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text("is up next")
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                }

                Button(action: onReady) {
                    HStack(spacing: 10) {
                        Image(systemName: "scope")
                        Text("I'm Ready")
                    }
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 36)
                    .padding(.vertical, 16)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.78, green: 0.95, blue: 0.20),
                                     Color(red: 0.55, green: 0.78, blue: 0.10)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                    .clipShape(Capsule())
                    .shadow(color: Color(red: 0.78, green: 0.95, blue: 0.20).opacity(0.6), radius: 16)
                }
                .accessibilityIdentifier("handoff.ready")
                .padding(.top, 8)
            }
            .padding(40)
        }
        .transition(.opacity)
    }
}
