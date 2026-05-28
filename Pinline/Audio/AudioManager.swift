import Foundation
@preconcurrency import AVFoundation
import Combine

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
    private var sfxPlayers: [AVAudioPlayerNode] = []
    private var sfxFormat: AVAudioFormat?
    private var nextSFXIndex = 0
    private static let sfxPoolSize = 4

    @Published var musicEnabled: Bool = true {
        didSet {
            if musicEnabled { startAmbient() } else { musicPlayer?.stop() }
        }
    }
    @Published var sfxEnabled: Bool = true

    init() {
        self.mainMixer = engine.mainMixerNode
        configureSession()
        buildSFXPool()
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
        let format = engine.outputNode.outputFormat(forBus: 0)
        sfxFormat = format
        for _ in 0..<Self.sfxPoolSize {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: mainMixer, format: format)
            sfxPlayers.append(p)
        }
    }

    func startAmbient() {
        guard musicEnabled else { return }
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        if musicPlayer == nil {
            musicPlayer = ProceduralMusicPlayer(engine: engine, mixer: mainMixer)
        }
        musicPlayer?.start()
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
    }

    // MARK: - SFX

    func playRelease() {
        guard sfxEnabled else { return }
        playOneShot(generator: SFXGenerator.bowstringRelease(sampleRate: engineSampleRate))
    }

    func playImpact(score: Int) {
        guard sfxEnabled else { return }
        // Higher score → cleaner mid-thud. Misses are a bouncy wood-knock.
        let buf = score == 0
            ? SFXGenerator.miss(sampleRate: engineSampleRate)
            : SFXGenerator.thwack(intensity: Double(score) / 11.0, sampleRate: engineSampleRate)
        playOneShot(generator: buf)
    }

    // MARK: - Helpers

    private var engineSampleRate: Double {
        engine.outputNode.outputFormat(forBus: 0).sampleRate
    }

    /// Pick the next player node in the pool (round-robin), stop it if it
    /// was still playing the last buffer, and schedule the new one. No graph
    /// mutations.
    private func playOneShot(generator: AVAudioPCMBuffer) {
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        guard !sfxPlayers.isEmpty else { return }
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
