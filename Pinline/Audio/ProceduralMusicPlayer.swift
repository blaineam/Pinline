import AVFoundation
import Foundation

/// Slow ambient pad + irregular plucked notes from a pentatonic scale.
/// Generates a long buffer each loop so we never hit a click-on-restart artifact.
final class ProceduralMusicPlayer {

    private let player = AVAudioPlayerNode()
    private let mixer: AVAudioMixerNode
    private let engine: AVAudioEngine
    private var started = false
    /// Format the player was CONNECTED with at init. Buffers must be
    /// synthesised at this exact format — the engine's live `outputFormat`
    /// can drift after audio-route changes (headphones, AirPlay, simulator)
    /// while the connection format stays fixed until the graph is rebuilt.
    private let connectionFormat: AVAudioFormat

    /// nil when the output node reports no usable format (no output
    /// hardware right now) — connecting with it would abort the app. See
    /// `AVAudioFormat.isUsableForConnection`.
    init?(engine: AVAudioEngine, mixer: AVAudioMixerNode) {
        let format = engine.outputNode.outputFormat(forBus: 0)
        guard format.isUsableForConnection else { return nil }
        self.engine = engine
        self.mixer = mixer
        self.connectionFormat = format
        engine.attach(player)
        engine.connect(player, to: mixer, format: format)
        player.volume = 0.18
    }

    func start() {
        guard !started else { return }
        started = true
        // Schedule the first buffer BEFORE play(). An earlier shape (play()
        // first, schedule async) raised an NSException from
        // AVAudioPlayerNodeImpl::StartImpl when the user tapped Rematch / Main
        // menu in ResultsView after the audio session had been quietly
        // suspended between matches — engine.isRunning still reported true but
        // the underlying audio unit wasn't playable, and play() on an empty
        // node tipped it into a hard exception. Queueing a buffer first puts
        // the node in a known-playable state before play() fires.
        scheduleNextLoop(playOnSchedule: true)
    }

    func stop() {
        started = false
        player.stop()
    }

    private func scheduleNextLoop(playOnSchedule: Bool = false) {
        // Always synth at the CONNECTION format — never re-read the engine's
        // live output format here. See `connectionFormat`.
        let format = connectionFormat
        // Synthesise on a background queue (.utility — low priority, doesn't
        // compete with audio thread). When done, hop back to main and schedule.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let buffer = Self.generateLoop(format: format, durationSeconds: 24)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.started else { return }
                // Belt-and-braces: skip this loop if the buffer's format
                // somehow doesn't match the player's connection format.
                guard buffer.format.sampleRate == format.sampleRate,
                      buffer.format.channelCount == format.channelCount else {
                    return
                }
                self.player.scheduleBuffer(buffer, at: nil, options: []) { [weak self] in
                    DispatchQueue.main.async {
                        guard let self, self.started else { return }
                        self.scheduleNextLoop()
                    }
                }
                // Only call play() after a buffer has been queued — and only
                // when the engine is genuinely running. Both guards together
                // prevent the StartImpl NSException.
                if playOnSchedule, self.engine.isRunning, !self.player.isPlaying {
                    self.player.play()
                }
            }
        }
    }

    private static func generateLoop(format: AVAudioFormat, durationSeconds: Double) -> AVAudioPCMBuffer {
        let sampleRate = format.sampleRate
        let frameCount = AVAudioFrameCount(sampleRate * durationSeconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount

        // E minor pentatonic (Hz): E3 G3 A3 B3 D4 E4 G4
        let scale: [Double] = [164.81, 196.00, 220.00, 246.94, 293.66, 329.63, 392.00]

        // Pre-randomise note times.
        var notes: [(start: Double, freq: Double, dur: Double)] = []
        var t: Double = 0
        var rng = SystemRandomNumberGenerator()
        while t < durationSeconds {
            let freq = scale.randomElement(using: &rng) ?? 220
            let dur = Double.random(in: 1.4...3.2, using: &rng)
            notes.append((start: t, freq: freq, dur: dur))
            t += Double.random(in: 0.9...2.2, using: &rng)
        }

        guard let channels = buffer.floatChannelData else { return buffer }
        for i in 0..<Int(frameCount) {
            let time = Double(i) / sampleRate
            var sample: Double = 0

            // Slow pad: two detuned saw-like sines on the tonic + fifth.
            let padFreq1 = 82.41 // E2
            let padFreq2 = 123.47 // B2
            let lfo = 0.5 + 0.5 * sin(2 * .pi * 0.07 * time)
            sample += sin(2 * .pi * padFreq1 * time) * 0.06 * lfo
            sample += sin(2 * .pi * padFreq2 * time) * 0.05 * (1 - lfo)
            sample += sin(2 * .pi * padFreq1 * 2 * time) * 0.02

            // Plucked notes.
            for note in notes {
                let nt = time - note.start
                if nt < 0 || nt > note.dur { continue }
                let envelope = exp(-nt * 1.4) * (1 - exp(-nt * 60))
                sample += sin(2 * .pi * note.freq * nt) * envelope * 0.20
                sample += sin(2 * .pi * note.freq * 2 * nt) * envelope * 0.06
            }
            // Smooth fade in/out across the loop boundary to avoid clicks.
            let edgeFade = min(1, time / 1.5) * min(1, (durationSeconds - time) / 1.5)
            sample *= edgeFade

            let s = Float(max(-1, min(1, sample)))
            channels[0][i] = s
            channels[1][i] = s
        }
        return buffer
    }
}
