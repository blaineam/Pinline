import SwiftUI
import SceneKit
import PinlineCore

/// Self-contained 3D archery view for taking exactly ONE arrow from
/// inside the iMessage extension. Uses the actual `ArcheryScene` +
/// `ArcherySceneView` + `SightView` + `BowControlOverlay` from the main
/// app (cross-compiled into PinlineMessages via project.yml `sources:`
/// directives), so what the recipient plays inside the bubble is the
/// real game — not a 2D approximation.
///
/// Differences from the main `GameView`:
///   * No `GameSession` / `AudioManager` / `HapticsManager` /
///     `UnitsPreference` dependencies. SFX + music are skipped (audio
///     in an iMessage extension is sketchy anyway). Haptics use a
///     direct `UIImpactFeedbackGenerator`.
///   * Records ONE arrow and hands the updated Match back via
///     `onTurnComplete`. The full match-flow / handoff / Game Center
///     wiring belongs to the host app.
///   * Mini HUD chips replace the full `HUDView` (which depends on
///     UnitsPreference).
///
/// Memory: ArcheryScene runs ~50-80 MB in steady-state. iMessage
/// expanded mode budget is ~120 MB, so we're within the envelope.
public struct InMessageGameView: View {

    public let match: Match
    public let localSlot: PlayerSlot
    public let onTurnComplete: (Match) -> Void
    public let onAbort: () -> Void

    public init(
        match: Match,
        localSlot: PlayerSlot,
        onTurnComplete: @escaping (Match) -> Void,
        onAbort: @escaping () -> Void
    ) {
        self.match = match
        self.localSlot = localSlot
        self.onTurnComplete = onTurnComplete
        self.onAbort = onAbort
    }

    public var body: some View {
        Content(
            match: match,
            localSlot: localSlot,
            onTurnComplete: onTurnComplete,
            onAbort: onAbort
        )
    }
}

// MARK: - Internal state-bearing view

private struct Content: View {
    let match: Match
    let localSlot: PlayerSlot
    let onTurnComplete: (Match) -> Void
    let onAbort: () -> Void

    @State private var shotEngine: ShotEngine?
    @State private var displayLink: InMessageDisplayLink?
    @State private var sightZoomed: Bool = false
    @State private var arrowFlying: Bool = false
    @State private var lastShot: Shot?
    @State private var resetNonce: Int = 0
    @State private var scorePopup: IMScorePopup?
    @State private var processedLandingForShot: UUID?

    private let shooterBowColorHex: String

    init(
        match: Match,
        localSlot: PlayerSlot,
        onTurnComplete: @escaping (Match) -> Void,
        onAbort: @escaping () -> Void
    ) {
        self.match = match
        self.localSlot = localSlot
        self.onTurnComplete = onTurnComplete
        self.onAbort = onAbort
        self.shooterBowColorHex = match.player(at: match.currentShooter).bowColorHex
    }

    var body: some View {
        ZStack {
            // Loading splash until the engine is set up. Same pattern
            // GameView uses so the user sees SOMETHING the moment they
            // tap "Take my turn".
            if shotEngine == nil {
                IMLoadingSplash()
            }

            if let engine = shotEngine {
                ArcherySceneView(
                    engine: engine,
                    fireTrigger: arrowFlying,
                    shot: lastShot,
                    resetNonce: resetNonce,
                    shooterBowColorHex: shooterBowColorHex,
                    onArrowLanded: handleArrowLanded
                )
                .ignoresSafeArea()

                miniHUD(engine: engine)

                SightView(engine: engine)

                BowControlOverlay(
                    engine: engine,
                    sightZoomed: $sightZoomed,
                    onRelease: handleRelease
                )
                .onChange(of: engine.stage) { _, newStage in
                    handleStageChange(newStage)
                }

                if let popup = scorePopup {
                    IMScorePopupView(popup: popup)
                        .allowsHitTesting(false)
                        .transition(.identity)
                }
            }

            // Top-right dismiss button — lets the user back out of a
            // turn without recording it.
            VStack {
                HStack {
                    Spacer()
                    Button(action: onAbort) {
                        Image(systemName: "xmark")
                            .font(.body.bold())
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                            .foregroundStyle(.white)
                    }
                    .padding(.trailing, 12)
                    .padding(.top, 6)
                }
                Spacer()
            }
        }
        .onAppear { setupShot() }
        .onDisappear { teardown() }
    }

    // MARK: - Setup / teardown

    private func setupShot() {
        guard let station = MatchEngine.currentStation(for: match) else {
            // Nothing to shoot — match is exhausted. Just bail.
            onAbort()
            return
        }
        let engine = ShotEngine(
            station: station,
            endIndex: match.endIndex,
            arrowIndex: match.arrowIndex
        )
        shotEngine = engine
        lastShot = nil
        arrowFlying = false
        sightZoomed = false
        scorePopup = nil
        processedLandingForShot = nil

        displayLink?.invalidate()
        displayLink = InMessageDisplayLink { engine.tick() }
        resetNonce += 1
    }

    private func teardown() {
        displayLink?.invalidate()
        displayLink = nil
        shotEngine = nil
        lastShot = nil
        scorePopup = nil
    }

    // MARK: - Touch / engine transitions

    private func handleStageChange(_ stage: DrawStage) {
        switch stage {
        case .idle, .released, .drawing:
            if sightZoomed { withAnimation(.easeInOut(duration: 0.18)) { sightZoomed = false } }
        case .fullDraw, .overdraw:
            if !sightZoomed { withAnimation(.easeInOut(duration: 0.25)) { sightZoomed = true } }
        }
        // Overdraw auto-release safety: if the engine fired on its own,
        // pick up the shot here. Same pattern as GameView.handleStageChange.
        if case .released = stage,
           !arrowFlying,
           let engine = shotEngine,
           let auto = engine.completedShot,
           lastShot?.id != auto.id {
            startArrowFlight(for: auto)
        }
    }

    private func handleRelease() {
        guard let engine = shotEngine else { return }
        let shot: Shot
        if let already = engine.completedShot, lastShot?.id != already.id, !arrowFlying {
            shot = already
        } else if let manual = engine.release() {
            shot = manual
        } else {
            return
        }
        startArrowFlight(for: shot)
    }

    private func startArrowFlight(for shot: Shot) {
        InMessageHaptics.fire()
        arrowFlying = true
        lastShot = shot
        // Safety fallback in case SCNAction completion never fires.
        let snapshot = shot
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.5) {
            if self.arrowFlying && self.lastShot?.id == snapshot.id {
                self.handleArrowLanded()
            }
        }
    }

    private func handleArrowLanded() {
        guard let shot = lastShot else { return }
        guard processedLandingForShot != shot.id else { return }
        processedLandingForShot = shot.id

        InMessageHaptics.impact(score: shot.score)

        let advanced = MatchEngine.recordShot(shot, in: match)
        let popupScore = shot.score
        DispatchQueue.main.async {
            scorePopup = IMScorePopup(score: popupScore, isMax: popupScore >= 10)
        }
        // Give the popup ~0.9 s to read, then hand the updated match
        // back to the extension shell so it can compose + send the
        // bubble.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            onTurnComplete(advanced)
        }
    }

    // MARK: - Mini HUD (replaces HUDView, which depends on UnitsPreference)

    private func miniHUD(engine: ShotEngine) -> some View {
        let station = engine.station
        return VStack {
            // Top chip — distance + target type
            HStack {
                infoChip(
                    icon: "scope",
                    title: "\(Int(station.distanceMeters.rounded())) m",
                    subtitle: station.target.displayName
                )
                Spacer()
                Text("END \(match.endIndex + 1)/\(match.format.endsCount) · ARROW \(match.arrowIndex + 1)/\(match.format.arrowsPerEnd)")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Capsule())
                Spacer()
                // Spacer for the dismiss button (rendered above)
                Color.clear.frame(width: 32, height: 32)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            Spacer()
            // Bottom chip — wind
            HStack {
                Spacer()
                infoChip(
                    icon: arrowIcon(for: station.wind),
                    title: String(format: "%.1f m/s", abs(station.wind.lateralComponent)),
                    subtitle: windDirectionLabel(for: station.wind)
                )
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .allowsHitTesting(false)
    }

    private func infoChip(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(red: 0.78, green: 0.95, blue: 0.20))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func arrowIcon(for wind: Wind) -> String {
        if abs(wind.lateralComponent) < 0.4 { return "wind" }
        return wind.lateralComponent > 0 ? "arrow.right" : "arrow.left"
    }

    private func windDirectionLabel(for wind: Wind) -> String {
        if abs(wind.lateralComponent) < 0.4 { return "CALM" }
        return wind.lateralComponent > 0 ? "RIGHT" : "LEFT"
    }
}

// MARK: - Score popup

private struct IMScorePopup: Identifiable {
    let id = UUID()
    let score: Int
    let isMax: Bool
    var label: String {
        if score == 0 { return "MISS" }
        if score == 11 { return "X" }
        return "\(score)"
    }
    var color: Color {
        switch score {
        case 11, 10: return .yellow
        case 9, 8:   return .red
        case 7, 6:   return .blue
        case 0:      return .gray
        default:     return .white
        }
    }
}

private struct IMScorePopupView: View {
    let popup: IMScorePopup
    private let lift: CGFloat = 30
    var body: some View {
        VStack {
            Text(popup.label)
                .font(.system(size: popup.isMax ? 110 : 80, weight: .black, design: .rounded))
                .foregroundStyle(popup.color)
                .shadow(color: popup.color.opacity(0.7), radius: popup.isMax ? 30 : 15)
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

private struct IMLoadingSplash: View {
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
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .stroke(peepGreen, lineWidth: 4)
                        .frame(width: 70, height: 70)
                        .shadow(color: peepGreen.opacity(0.6), radius: 14)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 28, weight: .heavy))
                        .foregroundStyle(.white)
                        .rotationEffect(.degrees(spin ? 360 : 0))
                }
                Text("LOADING RANGE")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(4)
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

// MARK: - DisplayLink bridge (extension-local copy)

/// Renamed copy of GameView's DisplayLinkBridge so the extension
/// doesn't collide with the host app's symbol. Drives ShotEngine.tick()
/// at the display's refresh rate.
private final class InMessageDisplayLink {
    private var link: CADisplayLink?
    private let target: BridgeTarget
    init(tick: @escaping () -> Void) {
        let t = BridgeTarget(block: tick)
        self.target = t
        let l = CADisplayLink(target: t, selector: #selector(BridgeTarget.fire))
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

// MARK: - Lightweight haptics

/// Extension-local haptic feedback. Doesn't need the @MainActor
/// HapticsManager since UIImpactFeedbackGenerator is cheap to create
/// on demand and the call sites are sparse.
private enum InMessageHaptics {
    static func fire() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.prepare()
        gen.impactOccurred()
    }
    static func impact(score: Int) {
        let style: UIImpactFeedbackGenerator.FeedbackStyle = score >= 10 ? .heavy
                                                           : score >= 6  ? .medium
                                                           :               .light
        let gen = UIImpactFeedbackGenerator(style: style)
        gen.prepare()
        gen.impactOccurred()
    }
}
