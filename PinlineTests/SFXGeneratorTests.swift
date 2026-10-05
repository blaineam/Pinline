import XCTest
import AVFoundation
@testable import Pinline

/// The app ships no audio assets — every SFX buffer is synthesised. A NaN,
/// an empty buffer, or clipping would play as silence or a pop.
final class SFXGeneratorTests: XCTestCase {

    private func check(_ buffer: AVAudioPCMBuffer, seconds: Double, sampleRate: Double,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(buffer.format.channelCount, 2, file: file, line: line)
        XCTAssertEqual(buffer.format.sampleRate, sampleRate, file: file, line: line)
        XCTAssertEqual(Int(buffer.frameLength), Int(sampleRate * seconds), file: file, line: line)
        guard let ch = buffer.floatChannelData else { return XCTFail("no float data", file: file, line: line) }
        var peak: Float = 0
        for i in 0..<Int(buffer.frameLength) {
            let l = ch[0][i], r = ch[1][i]
            XCTAssertTrue(l.isFinite, "sample \(i) not finite", file: file, line: line)
            if !l.isFinite { return }
            XCTAssertEqual(l, r, file: file, line: line)
            peak = max(peak, abs(l))
        }
        XCTAssertGreaterThan(peak, 0.05, "buffer is effectively silent", file: file, line: line)
        XCTAssertLessThanOrEqual(peak, 1.0, "buffer clips", file: file, line: line)
        // Decays: the tail is much quieter than the attack.
        let n = Int(buffer.frameLength)
        let tail = (n - n / 10..<n).map { abs(ch[0][$0]) }.max() ?? 0
        XCTAssertLessThan(tail, peak * 0.5, "sound should decay", file: file, line: line)
    }

    func testAllBuffersAreAudibleFiniteAndDecay() {
        for sr in [44_100.0, 48_000.0] {
            check(SFXGenerator.bowstringRelease(sampleRate: sr), seconds: 0.35, sampleRate: sr)
            check(SFXGenerator.thwack(intensity: 0, sampleRate: sr), seconds: 0.5, sampleRate: sr)
            check(SFXGenerator.thwack(intensity: 1, sampleRate: sr), seconds: 0.5, sampleRate: sr)
            check(SFXGenerator.thwack(intensity: 7, sampleRate: sr), seconds: 0.5, sampleRate: sr)
            check(SFXGenerator.miss(sampleRate: sr), seconds: 0.6, sampleRate: sr)
        }
    }
}
