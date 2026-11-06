import Foundation
@preconcurrency import AVFoundation
import Combine
import UIKit

/// Owns the AVAudioEngine, drives procedural music + SFX. SwiftUI keeps a
/// single instance in the environment so any view can call `play*` cheaply.
///
/// Audio-glitch story:
///   The earlier implementation mutated the engine graph on EVERY SFX call
///   (`attach`/`connect` a fresh `AVAudioPlayerNode` per shot, then `detach`
///   on completion). On iOS 26 those hot graph edits show up as audible
///   static / crackle in the procedural music for ~1 second, especially
///   right after any main-thread spike (e.g. a route change). Fix:
///     1) Pre-allocate a small POOL of player nodes at init, attached and
///        connected exactly once. Each SFX picks an idle node, schedules
///        its buffer, plays. No graph edits at SFX time.
///     2) Bump the IO buffer duration so the audio thread has more
///        headroom against main-thread stalls (route transitions, scene
///        init, SwiftUI body reevaluations).
///     3) Configure the AVAudioSession with `.longFormAudio` mode on top
///        of `.ambient` + `.mixWithOthers` — gives iOS a hint to keep our
///        audio buffers stable across UI transitions.
@MainActor
final class AudioManager: ObservableObject {

    private let engine = AVAudioEngine()
    private let mainMixer: AVAudioMixerNode
    private var musicPlayer: ProceduralMusicPlayer?
    /// Pool of pre-attached SFX player nodes. SFX picks an idle one and
    /// schedules its buffer — no per-shot graph mutation.
    private(set) var sfxPlayers: [AVAudioPlayerNode] = []
    private(set) var sfxFormat: AVAudioFormat?
    private var nextSFXIndex = 0
    private static let sfxPoolSize = 4

    @Published var musicEnabled: Bool = true {
        didSet {
            if musicEnabled { startAmbient() } else { musicPlayer?.stop() }
        }
    }
    @Published var sfxEnabled: Bool = true

    /// False from didEnterBackground until didBecomeActive. While false,
    /// NO audio may start: SFX are suppressed and `startAmbient` defers.
    /// A game sound audibly playing from the background (the opponent-
    /// turn replay arriving via a Game Center push) was part of the
    /// background-crash report — audio must follow the same scene-phase
    /// gate as the SceneKit replay.
    private var isAppActive = true
    /// Whether ambient music was playing when the app backgrounded, so
    /// the next foreground can resume it (and ONLY it — if the music was
    /// intentionally stopped, e.g. at the results screen, it stays off).
    private var resumeAmbientOnActivate = false
    /// Whether the procedural ambient loop is currently running.
    private var ambientActive = false

    init() {
        self.mainMixer = engine.mainMixerNode
        configureSession()
        buildSFXPool()
        // On Mac Catalyst (and occasionally iOS) the engine's output
        // format can change mid-flight — external display attach,
        // AirPlay route change, audio device switch. When that happens
        // the SFX pool's connection format becomes stale and the next
        // `scheduleBuffer` would throw. Rebuild on the change notification.
        // The handler hops to the main actor, so rebuilds never interleave
        // with each other or with SFX playback; and if the change arrives
        // while no output hardware is available (backgrounded, mid route
        // change) the pool stays empty until the next SFX or foreground —
        // see `AVAudioFormat.isUsableForConnection`.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleEngineConfigChange),
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )
        // Background gating — see `isAppActive`.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc nonisolated private func handleDidEnterBackground(_ note: Notification) {
        Task { @MainActor in self.suspendForBackground() }
    }

    @objc nonisolated private func handleDidBecomeActive(_ note: Notification) {
        Task { @MainActor in self.resumeForForeground() }
    }

    /// Stop all audio for the background stay: remember whether ambient
    /// was playing, stop it, and pause the engine so nothing renders
    /// audio while the app isn't active.
    private func suspendForBackground() {
        isAppActive = false
        resumeAmbientOnActivate = ambientActive
        stopAmbient()
        if engine.isRunning { engine.pause() }
    }

    /// Re-open the audio gate; resume ambient only if it was playing
    /// when the app left the foreground (or a backgrounded
    /// `startAmbient` deferred to now).
    private func resumeForForeground() {
        isAppActive = true
        // A config change that fired in the background may have found no
        // output hardware and left the pool empty; the hardware is back now.
        ensureSFXPool()
        if resumeAmbientOnActivate {
            resumeAmbientOnActivate = false
            startAmbient()
        }
    }

    @objc nonisolated private func handleEngineConfigChange(_ note: Notification) {
        // GameCenterManager-style hop to MainActor for our @MainActor state.
        Task { @MainActor in self.rebuildSFXPoolAfterConfigChange() }
    }

    /// Detach the existing SFX players and rebuild against the engine's
    /// current output format. Idempotent — safe to call multiple times.
    /// If the output node reports no usable format right now, the pool is
    /// left empty and rebuilt lazily (`ensureSFXPool`).
    private func rebuildSFXPoolAfterConfigChange() {
        rebuildSFXPool(connecting: engine.outputNode.outputFormat(forBus: 0))
    }

    /// The config-change rebuild with the hardware format passed in, so a
    /// test can drive it with whatever the output node might report.
    func rebuildSFXPool(connecting format: AVAudioFormat) {
        for player in sfxPlayers {
            if player.isPlaying { player.stop() }
            engine.detach(player)
        }
        sfxPlayers.removeAll()
        sfxFormat = nil
        buildSFXPool(connecting: format)
        // The music player needs its connection format refreshed too,
        // but it stays in sync because its `scheduleBuffer` is called
        // from the same `engine.outputNode.outputFormat(forBus: 0)`
        // we read inside `ProceduralMusicPlayer.scheduleNextLoop`.
    }

    private func configureSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            // Note: previously this set setPreferredIOBufferDuration(0.023)
            // to give the audio thread headroom against main-thread stalls,
            // but on iOS 26 that appears to interact badly with view
            // transitions — audio occasionally stops AND the UI freezes.
            // Letting the system pick the buffer size is safer; the SFX
            // player pool (no per-shot graph mutation) handles the original
            // glitch on its own.
            try session.setActive(true)
        } catch {
            // Non-fatal: the game still plays silently.
        }
    }

    /// Pre-attach + connect a small pool of SFX player nodes ONCE. SFX
    /// playback then just picks an idle node and schedules a buffer — no
    /// graph mutation during a live session, which is what caused the
    /// crackle in the music.
    private func buildSFXPool() {
        buildSFXPool(connecting: engine.outputNode.outputFormat(forBus: 0))
    }

    /// Connects the pool with `format`. With a format the engine would
    /// reject (0 Hz / 0 channels: no output hardware at the moment) the
    /// pool is left empty rather than aborting the process — the crash
    /// this guards against is described on `isUsableForConnection`.
    func buildSFXPool(connecting format: AVAudioFormat) {
        guard format.isUsableForConnection else {
            sfxFormat = nil
            return
        }
        sfxFormat = format
        for _ in 0..<Self.sfxPoolSize {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: mainMixer, format: format)
            sfxPlayers.append(p)
        }
    }

    /// Build the pool if an earlier attempt found no usable output format.
    /// Cheap no-op while the pool exists.
    func ensureSFXPool() {
        guard sfxPlayers.isEmpty else { return }
        buildSFXPool()
    }

    func startAmbient() {
        guard musicEnabled else { return }
        // Never start the audio unit from the background — defer to the
        // next didBecomeActive (scene-phase audio gate).
        guard isAppActive else {
            resumeAmbientOnActivate = true
            return
        }
        // Re-activate the AVAudioSession. `.ambient` sessions can be
        // deactivated by the system while the app is foregrounded — most
        // reliably between matches, when `stopAmbient()` ran at finishMatch
        // and nothing else was driving the audio unit. After that, the
        // engine still reports `isRunning == true` but the underlying
        // RemoteIO unit is suspended; calling `player.play()` raises an
        // NSException out of AVAudioPlayerNodeImpl::StartImpl. Bouncing the
        // session active here brings the unit back before we ask the
        // player to start.
        try? AVAudioSession.sharedInstance().setActive(true)
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        if musicPlayer == nil {
            // nil while the output node has no usable format (see
            // `isUsableForConnection`); the next startAmbient retries.
            guard let player = ProceduralMusicPlayer(engine: engine, mixer: mainMixer) else { return }
            musicPlayer = player
        }
        musicPlayer?.start()
        ambientActive = true
    }

    /// Pause the procedural ambient music. Called at match end so the
    /// music's 24-second loop-boundary scheduling doesn't compete with
    /// SwiftUI's ResultsView compose work on the main thread (the user
    /// observed the results screen rendering only after the music briefly
    /// stopped — turned out to be the music's `scheduleNextLoop` main-
    /// queue hop colliding with the route-swap compose).
    ///
    /// Idempotent. Music will resume on next `startAmbient()` (e.g. on
    /// return to menu via `session.returnToMenu()` → user navigates back
    /// to game).
    func stopAmbient() {
        musicPlayer?.stop()
        ambientActive = false
    }

    // MARK: - SFX

    func playRelease() {
        guard sfxEnabled else { return }
        playOneShot(generator: SFXGenerator.bowstringRelease(sampleRate: sfxSampleRate))
    }

    func playImpact(score: Int) {
        guard sfxEnabled else { return }
        // Higher score → cleaner mid-thud. Misses are a bouncy wood-knock.
        let buf = score == 0
            ? SFXGenerator.miss(sampleRate: sfxSampleRate)
            : SFXGenerator.thwack(intensity: Double(score) / 11.0, sampleRate: sfxSampleRate)
        playOneShot(generator: buf)
    }

    // MARK: - Helpers

    /// Sample rate the SFX pool was CONNECTED with — buffers MUST be
    /// generated at this rate so `scheduleBuffer` doesn't reject them
    /// with an NSException ("required condition is false: format must
    /// match output format"). On Mac Catalyst the engine's output
    /// format sample rate can drift after init (external display
    /// attach, audio device switch) but the player's connection format
    /// is fixed until the engine config changes — using the cached
    /// `sfxFormat` keeps the buffer and the connection in agreement.
    ///
    /// Used to crash on Mac with an AVAudioPlayerNode exception inside
    /// `scheduleBuffer` because `engineSampleRate` read the live
    /// 48 kHz output rate while the player was still connected at
    /// 44.1 kHz from init. Now we read the cached rate.
    var sfxSampleRate: Double {
        if let rate = sfxFormat?.sampleRate, rate > 0 { return rate }
        let live = engine.outputNode.outputFormat(forBus: 0).sampleRate
        return live > 0 ? live : 44_100
    }

    /// Pick the next player node in the pool (round-robin), stop it if it
    /// was still playing the last buffer, and schedule the new one. No graph
    /// mutations.
    private func playOneShot(generator: AVAudioPCMBuffer) {
        // Scene-phase audio gate: no SFX may start while backgrounded
        // (replay sounds audibly leaking from the background preceded
        // the reported crash).
        guard isAppActive else { return }
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        ensureSFXPool()
        guard !sfxPlayers.isEmpty else { return }

        // Belt-and-braces format check. If the buffer's format somehow
        // diverges from what the player is connected with (e.g. an
        // AVAudioEngineConfigurationChange we haven't yet handled)
        // skip scheduling — better silent than a hard NSException crash
        // on Mac Catalyst.
        if let want = sfxFormat,
           generator.format.sampleRate != want.sampleRate
            || generator.format.channelCount != want.channelCount {
            return
        }

        let player = sfxPlayers[nextSFXIndex]
        nextSFXIndex = (nextSFXIndex + 1) % sfxPlayers.count

        // If this slot is mid-playback (rapid-fire SFX), stop it first so
        // the new buffer queues cleanly. stop() also flushes scheduled
        // buffers — that's fine, the old SFX is done with as far as the
        // player's concerned.
        if player.isPlaying { player.stop() }
        player.scheduleBuffer(generator, at: nil, options: [], completionHandler: nil)
        player.play()
    }
}
