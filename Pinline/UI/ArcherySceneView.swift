import SwiftUI
import SceneKit
import OSLog
import simd
import PinlineCore

/// Wraps the SceneKit ArcheryScene as a SwiftUI view and observes the engine
/// directly so every @Published change (drawProgress, sway, aim, stage) propagates
/// into updateUIView and the SceneKit-side per-frame state stays in sync.
struct ArcherySceneView: UIViewRepresentable {

    @ObservedObject var engine: ShotEngine
    let fireTrigger: Bool
    let shot: Shot?
    let resetNonce: Int          // bump to ask the scene to reload the next arrow
    let shooterBowColorHex: String   // hex colour of the currently shooting player's bow
    /// Raw value of the active shooter's `FletchingColor`. Pushed
    /// into SCN via `scene.setFletchingColor` on every resetNonce
    /// bump so the cock vane on both the nocked + flying arrows
    /// reflects the current shooter's pick.
    let shooterFletchingColorRaw: String
    /// Called at the IMPACT moment (not at follow-cam completion) when
    /// the shot is cinematic (score >= 8). Lets the caller play the
    /// thwack/miss SFX the instant the arrow lands — when the camera
    /// is close-up — instead of after the follow-cam tail.
    let onImpactSFX: ((Int) -> Void)?
    let onArrowLanded: () -> Void

    /// **Opponent's previous arrow at this station, queued as a
    /// cinematic replay.** When non-nil, the scene plays the
    /// opponent's trajectory before the local player gets to draw. The
    /// caller's responsibility is to set this back to nil after a
    /// replay completes — Coordinator tracks the last-played shot id
    /// internally so the same Shot doesn't replay twice.
    let replayShot: Shot?
    /// Opponent's bow colour hex — used to retint the bow rig for the
    /// duration of the replay so the user can read "this is them, not
    /// me" visually.
    let opponentBowColorHex: String?
    /// Opponent's fletching raw value — repaints the cock vane for
    /// the replay so the opponent's colour preference shows on the
    /// in-flight arrow.
    let opponentFletchingColorRaw: String?
    /// Called when the replay's arrow leaves the riser so the host
    /// can play the bowstring/release SFX. Mirrors the live-shot
    /// `startBulletFlight` path.
    let onReplayReleaseSFX: (() -> Void)?
    let onReplayDone: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(station: engine.station,
                    onImpactSFX: onImpactSFX,
                    onArrowLanded: onArrowLanded)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.allowsCameraControl = false
        view.backgroundColor = .black
        view.rendersContinuously = true
        // **No more 60 fps cap.** ProMotion devices (iPhone 13 Pro+,
        // iPad Pro 2017+) render at 120 Hz when preferredFramesPerSecond
        // is left at the system default. The earlier 60-cap was set
        // when the scene was heavier; with the current low-poly load
        // (lightweight grass field, 84 trees, low-poly mountains) the
        // GPU has comfortable headroom for 120 Hz frames. User
        // feedback was that the cinematic follow-cam felt choppy at 60
        // — a 60 Hz frame on a 120 Hz screen judders every other
        // refresh, which is exactly that. Setting the value to 0 tells
        // SceneKit "no explicit preference" so it aligns with the
        // screen's native refresh rate.
        view.preferredFramesPerSecond = 0
        // MSAA 4X was the dominant GPU cost on a fragment-heavy scene
        // (mountain rings + tree canopies fill most of the screen). The
        // low-poly art doesn't have hard silhouette aliasing problems that
        // 4X buys you over 2X. Drop to 2X = ~half the MSAA resolve cost.
        view.antialiasingMode = .multisampling2X
        #if DEBUG
        // Functional UI tests (`-UITestMode`): render at 30 fps without
        // MSAA so the simulator's main thread stays responsive to XCTest's
        // accessibility snapshots. (Checked inline — this file is also
        // compiled into the iMessage extension, which has no UITestMode.)
        if ProcessInfo.processInfo.arguments.contains("-UITestMode") {
            view.preferredFramesPerSecond = 30
            view.antialiasingMode = .none
            // SceneKit publishes every named node as an XCTest automation
            // element (~26k for the range) — each snapshot then takes
            // seconds. The suite only queries the SwiftUI HUD.
            view.automationElements = []
        }
        #endif
        // Background GPU guard: pause the render loop + scene the moment
        // the app backgrounds and resume on foreground. iOS terminates
        // apps that touch the GPU while backgrounded — combined with the
        // session-level turn-event queue this makes a mid-replay
        // background safe.
        context.coordinator.attachBackgroundPauseObservers(to: view)
        return view
    }

    /// SwiftUI calls this when our UIViewRepresentable is removed from the
    /// view hierarchy. Explicitly nil the SCN scene + stop continuous
    /// rendering so the Metal resources release IMMEDIATELY instead of
    /// piggybacking on a later runloop tick (which was suspected of
    /// causing the watchdog SIGKILL on Results→Menu).
    static func dismantleUIView(_ uiView: SCNView, coordinator: Coordinator) {
        // Stop the render loop first so nothing else fires on this view.
        uiView.rendersContinuously = false
        uiView.delegate = nil

        // The SCNScene we built holds 400+ nodes (trees, grass, mountains,
        // animal composite, bow rig, fog, lights). Releasing all that
        // synchronously on the main thread was a major cause of the
        // "10-second freeze" between Results→Menu / Results→Rematch
        // button taps: SwiftUI calls dismantleUIView on the main thread,
        // and the dropped reference triggers the entire node tree's
        // teardown right then.
        //
        // Hand the scene reference off to a background queue so the
        // deep release happens off-main. The Coordinator also drops its
        // ref via dispatch (in `releaseSceneOffMain`).
        coordinator.releaseSceneOffMain(uiView: uiView)
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        // CHEAP in-place reposition of just the things that change per station
        // (target, camera, wind flag, range markers, fog). Rebuilding the whole
        // ArcheryScene was freezing the device because of trees/grass/mountain
        // allocation cost. Theme/timeOfDay/weather are locked at build time —
        // DeterministicRange picks one per match so the data matches.
        //
        // Skipped while a replay is in flight — the replay path
        // temporarily swaps the scene to the opponent's prior station
        // and this tick would otherwise snap the scene back mid-
        // cinematic.
        if !context.coordinator.isReplaying,
           context.coordinator.needsStationUpdate(for: engine.station) {
            context.coordinator.applyStationUpdate(for: engine.station)
        }

        // Pull live state from the engine — @ObservedObject guarantees this view
        // re-renders on every @Published change.
        context.coordinator.update(
            stage: engine.stage,
            sightOffset: engine.sightOffset,
            aimAdjust: engine.aimAdjust,
            resetNonce: resetNonce,
            bowColorHex: shooterBowColorHex,
            fletchingColorRaw: shooterFletchingColorRaw
        )
        if fireTrigger, let shot = shot, !context.coordinator.didFire {
            context.coordinator.didFire = true
            context.coordinator.fire(shot: shot, onLanded: onArrowLanded)
        }
        if !fireTrigger {
            context.coordinator.didFire = false
        }

        // Opponent shot replay — kicks off when GameView assigns a
        // `replayShot` whose id Coordinator hasn't played before. We
        // also gate on `!didFire` so the replay can't preempt the
        // local player's in-flight shot animation.
        if let replay = replayShot,
           let oppBow = opponentBowColorHex,
           context.coordinator.replayedShotId != replay.id,
           !context.coordinator.didFire,
           !context.coordinator.inFollowCam {
            context.coordinator.replayedShotId = replay.id
            context.coordinator.replayOpponentShot(
                replay,
                opponentBowColorHex: oppBow,
                opponentFletchingColorRaw: opponentFletchingColorRaw ?? "white",
                currentStation: engine.station,
                onReleaseSFX: onReplayReleaseSFX,
                onImpactSFX: onImpactSFX,
                onDone: onReplayDone
            )
        }
    }

    final class Coordinator {
        /// Optional so we can hand the scene off to a bg queue on teardown
        /// without paying for a synchronous replacement scene init on the
        /// main thread (which was the original "10-second freeze" cost —
        /// the SCN scene's recursive node/geometry/material deinit was
        /// blocking SwiftUI's view-swap commit).
        var scene: ArcheryScene!
        var didFire = false
        var inFollowCam = false
        private var station: ShotStation
        private let onArrowLanded: () -> Void
        let onImpactSFX: ((Int) -> Void)?
        private var lastStage: DrawStage = .idle
        private var lastResetNonce: Int = 0
        // Cache the last-applied SCN values so update() can early-out when
        // SwiftUI fires updateUIView for an unrelated @Published change.
        // Without this, every sightOffset tick (60Hz from DisplayLink) was
        // calling setCameraFOV + setDrawProgress + an SCNTransaction even
        // when FOV/draw were constant (e.g. while at full draw, both are
        // pinned at their max values but we were still committing
        // transactions every frame).
        private var lastAppliedFOV: CGFloat = -1
        private var lastAppliedDrawProgress: CGFloat = -1
        private var lastAppliedBowColorHex: String = ""
        private var lastAppliedFletchingColorRaw: String = ""
        /// ID of the most-recently played opponent replay. Compared
        /// against `ArcherySceneView.replayShot.id` in updateUIView to
        /// avoid re-triggering the same replay on every SwiftUI update
        /// tick while the host's state still references it.
        var replayedShotId: UUID?
        /// True while the Coordinator is mid-replay (including any
        /// temporary station swap). The updateUIView gate checks this
        /// so SwiftUI ticks don't tear the swap out before the
        /// cinematic finishes.
        var isReplaying: Bool = false

        init(station: ShotStation, onImpactSFX: ((Int) -> Void)?, onArrowLanded: @escaping () -> Void) {
            self.onImpactSFX = onImpactSFX
            self.station = station
            self.scene = ArcheryScene(station: station)
            self.onArrowLanded = onArrowLanded
            // Capture the non-optional scene reference now (self.scene is
            // typed `ArcheryScene!` so we have to forcibly unwrap for the
            // bg closure capture — it can't be nil at this point because
            // we just assigned it the line above).
            let scene: ArcheryScene = self.scene
            #if DEBUG
            // Functional UI tests (`-UITestMode`): decorate synchronously so
            // "HUD on screen" means "range fully built". Deferred, the
            // decoration pass blocks the main thread right AFTER the HUD
            // appears and swallows the test's first tap/press.
            if ProcessInfo.processInfo.arguments.contains("-UITestMode") {
                scene.decorate()
                return
            }
            #endif
            DispatchQueue.main.async {
                scene.decorate()
            }
        }

        /// Hand the SCN view + scene to `SceneGraveyard`, which dismantles the
        /// node tree in small per-frame slices instead of one long main-thread
        /// stall. Called from dismantleUIView.
        ///
        /// SwiftUI drops the Coordinator strongly right after dismantleUIView,
        /// which used to trigger the SCNScene's recursive deinit cascade
        /// (400+ nodes, hundreds of geometries/materials) synchronously on
        /// the main thread — the dominant cost in the Results→Menu /
        /// Results→Rematch button-tap freeze.
        ///
        /// The Coordinator's own `scene` property is niled so its deinit on
        /// main has nothing left to release.
        func releaseSceneOffMain(uiView: SCNView) {
            detachBackgroundPauseObservers()
            var scenes: [SCNScene] = []
            if let s = uiView.scene { scenes.append(s) }
            if let s = self.scene { scenes.append(s) }
            self.scene = nil
            SceneGraveyard.bury(view: uiView, scenes: scenes)
        }

        // MARK: - Background render pause

        /// SCNView whose render loop we pause on didEnterBackground and
        /// resume on willEnterForeground. Weak: the view outlives us only
        /// via SwiftUI's ownership; we must never extend it.
        private weak var pausedViewTarget: SCNView?
        private var backgroundObserver: NSObjectProtocol?
        private var foregroundObserver: NSObjectProtocol?

        /// Register for background/foreground transitions and gate the
        /// SCNView's continuous rendering + scene actions accordingly.
        /// iOS kills background GPU access, so the render loop and any
        /// in-flight SCNActions (live shot or opponent replay) must be
        /// frozen for the duration of a background stay.
        func attachBackgroundPauseObservers(to view: SCNView) {
            pausedViewTarget = view
            let center = NotificationCenter.default
            backgroundObserver = center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                self?.setRenderingPaused(true)
            }
            foregroundObserver = center.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                self?.setRenderingPaused(false)
            }
        }

        func detachBackgroundPauseObservers() {
            let center = NotificationCenter.default
            if let backgroundObserver { center.removeObserver(backgroundObserver) }
            if let foregroundObserver { center.removeObserver(foregroundObserver) }
            backgroundObserver = nil
            foregroundObserver = nil
            pausedViewTarget = nil
        }

        private func setRenderingPaused(_ paused: Bool) {
            guard let view = pausedViewTarget else { return }
            view.rendersContinuously = !paused
            view.scene?.isPaused = paused
        }

        deinit {
            // Belt-and-braces: dismantleUIView normally detaches, but if
            // SwiftUI drops the Coordinator without it (shouldn't
            // happen), don't leak observers.
            if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
            if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
        }

        /// True if the per-shot mutable fields (distance, target kind, wind)
        /// changed. Theme/timeOfDay/weather are locked per-match and don't
        /// trigger updates here — DeterministicRange already produces a stable
        /// theme/time/weather across all stations in a match.
        func needsStationUpdate(for newStation: ShotStation) -> Bool {
            station.distanceMeters != newStation.distanceMeters
                || station.target != newStation.target
                || station.wind.headingRadians != newStation.wind.headingRadians
                || station.wind.speedMetersPerSecond != newStation.wind.speedMetersPerSecond
        }

        /// Cheap in-place update: move the target node, re-aim the camera,
        /// rebuild the few range markers, re-orient the wind flag. No tree
        /// or grass reallocation. Replaces the old "rebuild whole scene per
        /// shot" path that was freezing devices.
        func applyStationUpdate(for newStation: ShotStation) {
            station = newStation
            scene.updateForStation(newStation)
            inFollowCam = false
        }

        func update(stage: DrawStage, sightOffset: SIMD2<Double>, aimAdjust: SIMD2<Double>, resetNonce: Int, bowColorHex: String, fletchingColorRaw: String) {
            handleStageTransition(from: lastStage, to: stage)
            lastStage = stage

            if resetNonce != lastResetNonce {
                lastResetNonce = resetNonce
                scene.reloadNextArrow()
                // Player switched — recolour the bow ONLY when the hex
                // actually changed. setBowColor walks the rig and recreates
                // materials, so we don't want to do that every reset if it's
                // the same player picking up another arrow.
                if bowColorHex != lastAppliedBowColorHex {
                    scene.setBowColor(UIColor(hex: bowColorHex))
                    lastAppliedBowColorHex = bowColorHex
                }
                // Same idempotence for the cock-vane (fletching)
                // colour — only push into SCN when the active
                // shooter's preferred colour actually changed.
                if fletchingColorRaw != lastAppliedFletchingColorRaw {
                    let color = FletchingColor(rawValue: fletchingColorRaw) ?? .white
                    scene.setFletchingColor(color.uiColor)
                    lastAppliedFletchingColorRaw = fletchingColorRaw
                }
            }

            // Camera/rig updates are skipped during the follow-cam cinematic — the
            // SCNAction drives the camera itself and we'd otherwise fight it every frame.
            if inFollowCam { return }

            // Camera does NOT tilt with sway. The bullseye stays glued to
            // wherever the look(at:) call in ArcheryScene's buildCamera /
            // updateForStation put it (screen centre, by design). DO NOT
            // overwrite eulerAngles here — that would clobber the look(at:)
            // rotation and the camera would point dead horizontal, rendering
            // the bullseye well below screen centre while the pin overlay
            // stays at centre. That was the visible "pin floats above the
            // bullseye" bug. Sway still affects the captured shot, but
            // doesn't move the camera.
            _ = sightOffset
            _ = aimAdjust
            let dist = max(1.0, station.distanceMeters); _ = dist

            // Zoom: FOV crunches from 60° down to 10° at full draw (6× magnification).
            // Matches AimCalibration.fullDrawFOVDegrees so the pin overlay and
            // arrow-landing pixel line up. Tighter zoom is needed at 290 fps
            // because the angular drop between pins is genuinely small (~0.33°
            // per 10yd), so the only way to keep pins visually distinguishable
            // on a phone is to magnify the whole sight picture.
            let drawProgress: CGFloat
            let targetFOV: CGFloat
            switch stage {
            case .idle, .released:
                drawProgress = 0; targetFOV = 60
            case .drawing(let p):
                drawProgress = CGFloat(p); targetFOV = 60 - CGFloat(p) * 50
            case .fullDraw, .overdraw:
                drawProgress = 1; targetFOV = 10
            }
            // Only push into SCN when the value actually moved. The drawing
            // case still updates every tick (progress is continuously
            // changing), but .fullDraw / .overdraw / .idle now early-out
            // entirely — saving an SCNTransaction commit per frame in the
            // dominant gameplay state (holding at full draw waiting to
            // release).
            if drawProgress != lastAppliedDrawProgress {
                scene.setDrawProgress(drawProgress)
                lastAppliedDrawProgress = drawProgress
            }
            if targetFOV != lastAppliedFOV {
                scene.setCameraFOV(targetFOV)
                lastAppliedFOV = targetFOV
            }
        }

        private func handleStageTransition(from old: DrawStage, to new: DrawStage) {
            // If a new shot starts, clear any leaked follow-cam state.
            if case .drawing = new {
                inFollowCam = false
            }
            _ = old
        }

        func fire(shot: Shot, onLanded: @escaping () -> Void) {
            // Trajectory sample count cut 96 → 48. The trajectory feeds an
            // SCNAction.customAction that interpolates between samples
            // anyway, so finer sampling only mattered when the parabola
            // was steep. At 88 m/s launch speed and 18-50m distances the
            // arc is shallow enough that 48 samples is visually identical
            // to 96. Halving it cuts the per-shot allocation in half.
            let traj = ArrowPhysics.trajectory(
                aimOffset: shot.aimOffset,
                chosenPinYards: shot.chosenPinYards,
                targetDistanceMeters: shot.station.distanceMeters,
                wind: shot.station.wind,
                samples: 48
            )
            let physicalFlight = shot.station.distanceMeters / ArrowPhysics.launchSpeed
            let flightDuration = physicalFlight * 1.8
            let followCam = shot.score >= 8
            if followCam { inFollowCam = true }
            // Cinematic shots get an onImpact callback that fires the
            // impact SFX (thwack / miss) at the exact moment the arrow
            // lands — not 1.5 s later after the follow-cam HOLD +
            // RETURN. Non-cinematic shots pass nil so the caller plays
            // SFX at score-popup time.
            let impactSFX = self.onImpactSFX
            let impactCallback: (() -> Void)? = followCam ? {
                impactSFX?(shot.score)
            } : nil
            scene.loose(trajectory: traj, duration: flightDuration, followCam: followCam, onImpact: impactCallback) { [weak self] in
                self?.inFollowCam = false
                onLanded()
            }
        }

        /// Cinematic playback of the opponent's previous arrow at this
        /// station. Used at the start of the local player's turn so
        /// they can see how their challenger played the same target —
        /// trajectory, hit point, follow-cam — before they take their
        /// own shot.
        ///
        /// The replay borrows `scene.loose` with three differences:
        ///   1. bow colour swaps to the opponent's hex for the duration
        ///      of the replay so the user can read it as "their shot";
        ///   2. always followCam so the user gets the full close-up
        ///      cinematic regardless of the replayed score;
        ///   3. `onImpact` is nil — replay impact sounds would conflict
        ///      with the upcoming live shot's audio and read as
        ///      confusing.
        ///
        /// After the replay finishes we call `reloadNextArrow()` to
        /// reset the bow rig back to ready, restore the active
        /// shooter's bow colour, and the next live shot proceeds
        /// normally.
        func replayOpponentShot(_ shot: Shot,
                                opponentBowColorHex: String,
                                opponentFletchingColorRaw: String = "white",
                                currentStation: ShotStation,
                                onReleaseSFX: (() -> Void)?,
                                onImpactSFX: ((Int) -> Void)?,
                                onDone: @escaping () -> Void) {
            let traj = ArrowPhysics.trajectory(
                aimOffset: shot.aimOffset,
                chosenPinYards: shot.chosenPinYards,
                targetDistanceMeters: shot.station.distanceMeters,
                wind: shot.station.wind,
                samples: 48
            )
            let physicalFlight = shot.station.distanceMeters / ArrowPhysics.launchSpeed
            let flightDuration = physicalFlight * 1.8

            // Mark replay state BEFORE swapping stations so the
            // SwiftUI updateUIView gate skips the station-snap-back.
            isReplaying = true
            inFollowCam = true

            // **Temporary station swap.** The opponent's shot may
            // have been at a different distance/target/wind — we push
            // the scene there so the cinematic plays at the right
            // ballistics, then restore the current station before
            // the live shot.
            let stationChanged = (shot.station != currentStation)
            if stationChanged {
                scene.updateForStation(shot.station)
                station = shot.station
            }

            // Capture the active shooter's colours so we can restore
            // them after the replay. We DON'T invalidate the
            // `lastApplied*` caches — that would cause the SwiftUI-
            // driven update() to keep pushing the active colours
            // mid-replay and clobber the opponent tint.
            let activeBowHex = lastAppliedBowColorHex
            let activeFletchingRaw = lastAppliedFletchingColorRaw
            scene.setBowColor(UIColor(hex: opponentBowColorHex))
            let oppFletching = FletchingColor(rawValue: opponentFletchingColorRaw) ?? .white
            scene.setFletchingColor(oppFletching.uiColor)

            // Replay SFX — bowstring release on launch, impact at
            // landing. Mirrors the live-shot audio flow so the
            // cinematic actually sounds like a shot.
            onReleaseSFX?()
            let impactSFX = onImpactSFX
            let shotScore = shot.score
            let impactCallback: (() -> Void)? = {
                impactSFX?(shotScore)
            }

            scene.loose(trajectory: traj,
                        duration: flightDuration,
                        followCam: true,
                        onImpact: impactCallback) { [weak self] in
                guard let self = self else { onDone(); return }
                self.inFollowCam = false
                // Restore the active shooter's colours before the
                // live shot follows.
                if !activeBowHex.isEmpty {
                    self.scene.setBowColor(UIColor(hex: activeBowHex))
                }
                if !activeFletchingRaw.isEmpty,
                   let restore = FletchingColor(rawValue: activeFletchingRaw) {
                    self.scene.setFletchingColor(restore.uiColor)
                }
                // Restore the live-turn station BEFORE clearing
                // `isReplaying` so the SwiftUI updateUIView's
                // station-swap gate sees the current station back in
                // place and skips the second redundant call.
                if stationChanged {
                    self.scene.updateForStation(currentStation)
                    self.station = currentStation
                }
                // Reset the bow rig so the next arrow is ready.
                self.scene.reloadNextArrow()
                self.isReplaying = false
                onDone()
            }
        }
    }
}

// MARK: - Time-sliced scene teardown

/// Tears a finished SceneKit scene down a few milliseconds per frame instead
/// of all at once.
///
/// Handing the scene to a background queue (the previous approach) kept the
/// node `deinit`s off main, but `uiView.scene = nil` and the SCNView's own
/// dealloc still freed the renderer's per-node resources (geometry, textures,
/// Metal buffers) synchronously on main — the 5–15 s freeze at round end.
/// Here we park the view and scene, pause rendering, then remove the node
/// tree leaf-first under a small per-frame time budget so the results screen
/// stays responsive, and only drop the (now empty) scene and view at the end.
private enum SceneGraveyard {
    private final class Job {
        let view: SCNView
        let scenes: [SCNScene]
        var stack: [SCNNode]
        let start = CACurrentMediaTime()
        var slices = 0
        var removed = 0
        var maxSliceMs = 0.0

        init(view: SCNView, scenes: [SCNScene]) {
            self.view = view
            self.scenes = scenes
            self.stack = scenes.flatMap { $0.rootNode.childNodes }
        }
    }

    private static var jobs: [Job] = []
    private static var driving = false
    private static let sliceBudget: CFTimeInterval = 0.003
    private static let sliceInterval: TimeInterval = 1.0 / 60.0
    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "app", category: "SceneGraveyard")

    /// Main thread only.
    static func bury(view: SCNView, scenes: [SCNScene]) {
        view.isPlaying = false
        view.rendersContinuously = false
        view.delegate = nil
        view.isHidden = true
        var seen = Set<ObjectIdentifier>()
        let unique = scenes.filter { seen.insert(ObjectIdentifier($0)).inserted }
        for scene in unique { scene.isPaused = true }
        jobs.append(Job(view: view, scenes: unique))
        guard !driving else { return }
        driving = true
        DispatchQueue.main.async { step() }
    }

    private static func step() {
        guard let job = jobs.first else {
            driving = false
            return
        }
        let sliceStart = CACurrentMediaTime()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        while CACurrentMediaTime() - sliceStart < sliceBudget, let node = job.stack.last {
            autoreleasepool {
                if node.childNodes.isEmpty {
                    job.stack.removeLast()
                    node.removeFromParentNode()
                    job.removed += 1
                } else {
                    job.stack.append(contentsOf: node.childNodes)
                }
            }
        }
        SCNTransaction.commit()
        job.slices += 1
        job.maxSliceMs = max(job.maxSliceMs, (CACurrentMediaTime() - sliceStart) * 1000)

        if job.stack.isEmpty {
            job.view.scene = nil
            jobs.removeFirst()
            log.info("scene teardown: \(job.removed) nodes, \(job.slices) slices, worst slice \(job.maxSliceMs, format: .fixed(precision: 1)) ms, total \((CACurrentMediaTime() - job.start) * 1000, format: .fixed(precision: 0)) ms")
            // Release the empty scene and the view on separate ticks so
            // neither dealloc lands inside a slice.
            DispatchQueue.main.asyncAfter(deadline: .now() + sliceInterval) { _ = job.view; _ = job.scenes }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + sliceInterval) { step() }
    }
}
