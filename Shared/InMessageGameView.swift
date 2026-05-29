import SwiftUI
import PinlineCore

/// Self-contained 2D archery view for taking exactly ONE arrow from
/// inside the iMessage extension. Same PinlineCore physics, sway, wind,
/// and scoring as the main app — just rendered with SwiftUI shapes
/// instead of SceneKit so it fits comfortably in the extension's
/// ~120 MB expanded memory budget.
///
/// Lifecycle:
///   1. Caller provides the incoming `Match` + the `LocalSlot` (which
///      slot is the device-holder taking this turn).
///   2. User taps and holds to draw. Drag adjusts aim. Release fires.
///   3. Physics + sway compute the hit point + score.
///   4. After ~1.6 s of arrow-flight + score reveal, we record the shot
///      into the match and call `onTurnComplete(updatedMatch)`.
///
/// The view never decides what to do AFTER the turn — that's the caller's
/// job (the MessagesViewController inserts the bubble + collapses the
/// presentation style).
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

    // The current shooting station for this turn, derived from the
    // match's MatchEngine seed. Same DeterministicRange both clients
    // would see, so the wind + distance is shared.
    @State private var station: ShotStation?

    // Bow draw state — tracked locally, never published outside.
    @State private var drawProgress: Double = 0
    @State private var aimX: Double = 0  // metres on target plane
    @State private var aimY: Double = 0
    @State private var sway = SwayCalculator()
    @State private var sightOffset: SIMD2<Double> = .zero
    @State private var holdSeconds: Double = 0
    @State private var lastTick: Date?
    @State private var fullDrawReachedAt: Date?

    // Result flow.
    @State private var phase: Phase = .ready
    @State private var hit: HitPoint?
    @State private var finalScore: Int = 0
    @State private var arrowAnimationProgress: Double = 0

    // Display-link tick that drives draw + sway. Built on app-side
    // CADisplayLink in the main app; in the extension we use a Timer
    // for simplicity since the math is light.
    @State private var tickTimer: Timer?

    private enum Phase: Equatable {
        case ready              // waiting for the player to start drawing
        case drawing            // touch-and-hold in progress
        case loosing            // arrow in flight + result reveal
        case complete           // shot recorded; calling onTurnComplete soon
    }

    var body: some View {
        GeometryReader { geo in
            let lane = computeLane(in: geo.size)

            ZStack {
                // Sky → ground gradient backdrop. Tinted to whatever
                // time-of-day the station resolved to.
                backgroundLayer
                    .ignoresSafeArea()

                // The target (Olympic 10-ring boss OR animal silhouette)
                // sits "down range" — smaller at greater distance.
                TargetView(
                    kind: station?.target ?? .olympic,
                    size: lane.targetSize,
                    hit: phase == .loosing || phase == .complete ? hit : nil,
                    score: finalScore
                )
                .position(x: lane.targetCenter.x, y: lane.targetCenter.y)

                // Arrow in flight (only during loosing phase).
                if phase == .loosing, let hit = hit {
                    arrowFlight(in: geo.size, hitPoint: hit, lane: lane)
                }

                // Compound sight overlay — peep ring + horizontal pins.
                // Wanders with sway. Hidden once we've released.
                if phase == .drawing || phase == .ready {
                    SightOverlay(
                        drawProgress: drawProgress,
                        aimOffset: CGSize(
                            width: aimX / (station?.distanceMeters ?? 30) * 380,
                            height: -aimY / (station?.distanceMeters ?? 30) * 380
                        ),
                        sway: CGSize(
                            width: sightOffset.x / max(1, station?.distanceMeters ?? 30) * 380,
                            height: -sightOffset.y / max(1, station?.distanceMeters ?? 30) * 380
                        )
                    )
                    .position(x: geo.size.width / 2, y: lane.targetCenter.y)
                    .allowsHitTesting(false)
                }

                // Score popup on completion.
                if phase == .complete || phase == .loosing {
                    Text(scoreLabel)
                        .font(.system(size: 96, weight: .black, design: .rounded))
                        .foregroundStyle(scoreColor)
                        .shadow(color: scoreColor.opacity(0.6), radius: 14)
                        .opacity(arrowAnimationProgress > 0.85 ? 1 : 0)
                        .animation(.easeOut(duration: 0.2), value: arrowAnimationProgress > 0.85)
                        .allowsHitTesting(false)
                }

                // HUD (top + bottom chips), always visible.
                hudOverlay(geo: geo, lane: lane)

                // Touch-capture layer for tap-and-hold. Lives behind the
                // HUD chips so the close button stays tappable.
                touchLayer(in: geo.size)
            }
            .onAppear { onAppear() }
            .onDisappear { tickTimer?.invalidate(); tickTimer = nil }
        }
    }

    // MARK: - Lifecycle / setup

    private func onAppear() {
        // Resolve the station for THIS turn from the match's deterministic
        // range. Both clients call the same MatchEngine.currentStation
        // and get the same wind + distance + target.
        station = MatchEngine.currentStation(for: match)
        sway.reset()
        sightOffset = sway.currentOffset
        startTickTimer()
    }

    private func startTickTimer() {
        tickTimer?.invalidate()
        // 30 Hz is plenty for sway + draw progression. We're not driving
        // any 3D animation.
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { _ in
            tick()
        }
    }

    private func tick() {
        let now = Date()
        guard let last = lastTick else {
            lastTick = now
            return
        }
        let dt = now.timeIntervalSince(last)
        lastTick = now

        switch phase {
        case .drawing:
            // Draw progress ramps to 1 over ~0.8 s.
            let prior = drawProgress
            drawProgress = min(1, drawProgress + dt / 0.8)
            if prior < 1 && drawProgress >= 1 {
                fullDrawReachedAt = now
            }
            // Sway only ticks once we're at full draw — same as the main
            // app's ShotEngine logic.
            if drawProgress >= 1, let fdStart = fullDrawReachedAt {
                holdSeconds = now.timeIntervalSince(fdStart)
                sightOffset = sway.step(dt: dt, holdSeconds: holdSeconds)
                // Auto-release on overdraw (compound bow analogue).
                if holdSeconds >= 7.0 {
                    fireShot(reason: .overdraw)
                }
            }
        case .loosing:
            // Animate arrow flight progress 0 → 1 over 1.4 s.
            arrowAnimationProgress = min(1, arrowAnimationProgress + dt / 1.4)
            if arrowAnimationProgress >= 1 {
                advanceToComplete()
            }
        case .ready, .complete:
            break
        }
    }

    // MARK: - Touch handling

    private func touchLayer(in size: CGSize) -> some View {
        let gesture = DragGesture(minimumDistance: 0)
            .onChanged { value in
                if phase == .ready {
                    phase = .drawing
                    lastTick = Date()
                    fullDrawReachedAt = nil
                }
                guard phase == .drawing else { return }
                // Convert finger drag into target-plane metres (linear,
                // not angle-correct — close enough for the 2D view).
                let dist = station?.distanceMeters ?? 30
                let dx = value.translation.width / size.width * dist * 0.5
                let dy = -value.translation.height / size.height * dist * 0.5
                aimX = Double(dx)
                aimY = Double(dy)
            }
            .onEnded { _ in
                if phase == .drawing {
                    fireShot(reason: .release)
                }
            }
        return Color.clear
            .contentShape(Rectangle())
            .gesture(gesture)
    }

    private enum FireReason { case release, overdraw }

    private func fireShot(reason: FireReason) {
        guard let station = station else { return }
        let aim = AimOffset(
            xMeters: aimX + sightOffset.x,
            yMeters: aimY + sightOffset.y
        )
        let computed = ArrowPhysics.computeHit(
            aimOffset: aim,
            chosenPinYards: 40,
            targetDistanceMeters: station.distanceMeters,
            wind: station.wind
        )
        let score = Scoring.score(hit: computed, target: station.target)
        hit = computed
        finalScore = score
        phase = .loosing
        arrowAnimationProgress = 0
        _ = reason
    }

    private func advanceToComplete() {
        // Record the shot into the match. The end-of-match flow is the
        // caller's job — we just hand back the updated payload.
        guard let station = station, let hit = hit else { return }
        var advanced = match
        let aim = AimOffset(
            xMeters: aimX + sightOffset.x,
            yMeters: aimY + sightOffset.y
        )
        let shot = Shot(
            endIndex: advanced.endIndex,
            arrowIndex: advanced.arrowIndex,
            station: station,
            chosenPinYards: 40,
            aimOffset: aim,
            hitPoint: hit,
            score: finalScore,
            holdSeconds: holdSeconds
        )
        advanced = MatchEngine.recordShot(shot, in: advanced)
        phase = .complete
        tickTimer?.invalidate()
        tickTimer = nil
        // Give the score popup a beat to read before we hand off.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            onTurnComplete(advanced)
        }
    }

    // MARK: - HUD

    private func hudOverlay(geo: GeometryProxy, lane: LaneLayout) -> some View {
        VStack {
            // Top: dismiss + arrow count.
            HStack(spacing: 10) {
                Button(action: onAbort) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .heavy))
                        .frame(width: 30, height: 30)
                        .background(Color.black.opacity(0.5))
                        .clipShape(Circle())
                        .foregroundStyle(.white)
                }
                Spacer()
                Text("END \(match.endIndex + 1)/\(match.format.endsCount) · ARROW \(match.arrowIndex + 1)/\(match.format.arrowsPerEnd)")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.5))
                    .clipShape(Capsule())
                Spacer()
                Color.clear.frame(width: 30, height: 30)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            Spacer()

            // Bottom: distance + wind chips.
            HStack(alignment: .bottom) {
                infoChip(
                    icon: "scope",
                    title: station.map { "\(Int($0.distanceMeters.rounded())) m" } ?? "—",
                    subtitle: station?.target.displayName ?? ""
                )
                Spacer()
                infoChip(
                    icon: station.flatMap { $0.wind.lateralComponent >= 0 ? "arrow.right" : "arrow.left" } ?? "wind",
                    title: station.map { String(format: "%.1f m/s", abs($0.wind.lateralComponent)) } ?? "—",
                    subtitle: phaseLabel
                )
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
    }

    private func infoChip(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(red: 0.78, green: 0.95, blue: 0.20))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var phaseLabel: String {
        switch phase {
        case .ready:    return "TAP & HOLD"
        case .drawing:  return drawProgress < 1 ? "DRAWING" : "FULL DRAW"
        case .loosing:  return "ARROW AWAY"
        case .complete: return "SCORED"
        }
    }

    // MARK: - Visual layers

    private var backgroundLayer: some View {
        LinearGradient(
            colors: [
                Color(red: 0.07, green: 0.12, blue: 0.26),
                Color(red: 0.16, green: 0.23, blue: 0.45),
                Color(red: 0.78, green: 0.42, blue: 0.30)
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

    private struct LaneLayout {
        let targetSize: CGFloat
        let targetCenter: CGPoint
        let shooterPoint: CGPoint
    }

    private func computeLane(in size: CGSize) -> LaneLayout {
        let dist = station?.distanceMeters ?? 30
        // Target shrinks linearly with distance for visual depth.
        let baseTargetSize = min(size.width, size.height) * 0.34
        let scaledSize = baseTargetSize * (20 / max(20, dist))
        let center = CGPoint(x: size.width / 2, y: size.height * 0.36)
        let shooter = CGPoint(x: size.width / 2, y: size.height * 0.92)
        return LaneLayout(
            targetSize: scaledSize,
            targetCenter: center,
            shooterPoint: shooter
        )
    }

    /// Animate the arrow flying from the shooter point to the resolved
    /// hit point on the target plane.
    private func arrowFlight(in size: CGSize, hitPoint: HitPoint, lane: LaneLayout) -> some View {
        let dist = max(1, station?.distanceMeters ?? 30)
        // Convert metres-on-target → screen pts using the target sprite's
        // half-width as the scale anchor.
        let halfWidth = lane.targetSize / 2
        let metresPerPt = (station?.target == .olympic ? 0.61 : 0.5) / Double(halfWidth)
        let dx = CGFloat(hitPoint.xMeters / metresPerPt)
        let dy = CGFloat(-hitPoint.yMeters / metresPerPt)
        let target = CGPoint(x: lane.targetCenter.x + dx, y: lane.targetCenter.y + dy)

        // Quadratic arc from shooter point to target — peak at midpoint
        // shifted up by ~10% of vertical span.
        let t = arrowAnimationProgress
        let midX = (lane.shooterPoint.x + target.x) / 2
        let midY = min(lane.shooterPoint.y, target.y) - CGFloat(size.height * 0.10)
        let x = (1 - t) * (1 - t) * lane.shooterPoint.x
              + 2 * (1 - t) * t * midX
              + t * t * target.x
        let y = (1 - t) * (1 - t) * lane.shooterPoint.y
              + 2 * (1 - t) * t * midY
              + t * t * target.y
        _ = dist
        return Capsule()
            .fill(Color.white.opacity(0.92))
            .frame(width: 6, height: 30)
            .rotationEffect(.radians(arrowAngle(at: t, shooter: lane.shooterPoint, mid: CGPoint(x: midX, y: midY), target: target)))
            .position(x: x, y: y)
            .opacity(t < 0.95 ? 1 : 0)
    }

    private func arrowAngle(at t: Double, shooter: CGPoint, mid: CGPoint, target: CGPoint) -> Double {
        // Tangent of the bezier — straightforward derivative.
        let dx = 2 * (1 - t) * (mid.x - shooter.x) + 2 * t * (target.x - mid.x)
        let dy = 2 * (1 - t) * (mid.y - shooter.y) + 2 * t * (target.y - mid.y)
        return Double(atan2(dy, dx)) + .pi / 2
    }

    // MARK: - Score label / colour

    private var scoreLabel: String {
        switch finalScore {
        case 0:  return "MISS"
        case 11: return "X"
        default: return "\(finalScore)"
        }
    }

    private var scoreColor: Color {
        switch finalScore {
        case 11, 10: return .yellow
        case 9, 8:   return .red
        case 7, 6:   return .blue
        case 0:      return .gray
        default:     return .white
        }
    }
}

// MARK: - Target sprite

private struct TargetView: View {
    let kind: TargetKind
    let size: CGFloat
    let hit: HitPoint?
    let score: Int

    var body: some View {
        ZStack {
            switch kind {
            case .olympic:
                olympicBoss
            default:
                animalSilhouette
            }
            if let hit = hit {
                hitMarker(for: hit)
            }
        }
        .frame(width: size, height: size)
    }

    private var olympicBoss: some View {
        ZStack {
            ringSet
        }
    }

    private var ringSet: some View {
        // 10 concentric rings: yellow center (10/X), red (8/9), blue (6/7),
        // black (4/5), white (2/3). Outermost = score 1.
        ZStack {
            ring(color: Color(white: 1.0), scale: 1.00)
            ring(color: Color(white: 1.0), scale: 0.92)
            ring(color: Color(red: 0.12, green: 0.13, blue: 0.18), scale: 0.74)
            ring(color: Color(red: 0.12, green: 0.13, blue: 0.18), scale: 0.62)
            ring(color: Color(red: 0.32, green: 0.55, blue: 0.95), scale: 0.50)
            ring(color: Color(red: 0.32, green: 0.55, blue: 0.95), scale: 0.40)
            ring(color: Color(red: 0.95, green: 0.30, blue: 0.20), scale: 0.32)
            ring(color: Color(red: 0.95, green: 0.30, blue: 0.20), scale: 0.24)
            ring(color: Color(red: 1.00, green: 0.92, blue: 0.25), scale: 0.18)
            ring(color: Color(red: 1.00, green: 0.92, blue: 0.25), scale: 0.10)
        }
    }

    private func ring(color: Color, scale: CGFloat) -> some View {
        Circle()
            .fill(color)
            .frame(width: size * scale, height: size * scale)
            .overlay(Circle().stroke(Color.black.opacity(0.25), lineWidth: 1))
    }

    private var animalSilhouette: some View {
        ZStack {
            // Body
            Capsule()
                .fill(Color(red: 0.42, green: 0.28, blue: 0.18))
                .frame(width: size * 0.85, height: size * 0.52)
                .offset(y: size * 0.05)
            // Head
            Circle()
                .fill(Color(red: 0.42, green: 0.28, blue: 0.18))
                .frame(width: size * 0.32, height: size * 0.32)
                .offset(x: size * 0.36, y: -size * 0.18)
            // Painted kill zone (heart ring on near side)
            Circle()
                .stroke(Color(red: 1.00, green: 0.92, blue: 0.25), lineWidth: 3)
                .frame(width: size * 0.20, height: size * 0.20)
                .offset(x: -size * 0.10, y: size * 0.04)
            Circle()
                .fill(Color(red: 1.00, green: 0.30, blue: 0.20))
                .frame(width: size * 0.10, height: size * 0.10)
                .offset(x: -size * 0.10, y: size * 0.04)
        }
    }

    /// Show where the arrow lodged on the target — a small marker so the
    /// player gets visual confirmation of where they actually scored.
    private func hitMarker(for hit: HitPoint) -> some View {
        // Convert metres → fractional offset of the target sprite. The
        // visible target spans 1.22 m for Olympic, ~1 m for animals.
        let span: Double = kind == .olympic ? 1.22 : 1.0
        let half = size / 2
        let dx = CGFloat(hit.xMeters / span * 2) * half
        let dy = CGFloat(-hit.yMeters / span * 2) * half
        return Circle()
            .fill(Color.white)
            .frame(width: 12, height: 12)
            .overlay(Circle().stroke(Color.black, lineWidth: 2))
            .offset(x: dx, y: dy)
    }
}

// MARK: - Sight overlay (peep + pins)

private struct SightOverlay: View {
    let drawProgress: Double
    let aimOffset: CGSize
    let sway: CGSize

    var body: some View {
        let peepDiameter: CGFloat = 200 * drawProgress
        ZStack {
            Circle()
                .stroke(Color(red: 0.78, green: 0.95, blue: 0.20), lineWidth: 4)
                .frame(width: peepDiameter, height: peepDiameter)
                .shadow(color: Color(red: 0.78, green: 0.95, blue: 0.20).opacity(0.55), radius: 12)
            // Five pins — vertically stacked dots inside the peep.
            ForEach(0..<5) { i in
                Circle()
                    .fill(pinColor(for: i))
                    .frame(width: 6, height: 6)
                    .offset(y: CGFloat(i - 2) * 14)
            }
            // Centre dot — the actual aim point. Moves with aim + sway.
            Circle()
                .fill(Color.white)
                .frame(width: 4, height: 4)
        }
        .offset(x: aimOffset.width + sway.width, y: aimOffset.height + sway.height)
        .opacity(drawProgress)
    }

    private func pinColor(for index: Int) -> Color {
        switch index {
        case 0: return Color(red: 0.35, green: 1.00, blue: 0.35)
        case 1: return Color(red: 1.00, green: 0.92, blue: 0.25)
        case 2: return Color(red: 1.00, green: 0.55, blue: 0.10)
        case 3: return Color(red: 1.00, green: 0.30, blue: 0.20)
        default: return Color(red: 0.30, green: 0.55, blue: 1.00)
        }
    }
}
