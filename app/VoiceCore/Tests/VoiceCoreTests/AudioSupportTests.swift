import Testing
import Foundation
import AVFoundation
@testable import VoiceCore

@Suite("Audio support")
struct AudioSupportTests {
    /// Write a stereo 44.1 kHz sine file, the kind of thing a screen recording or voice memo produces.
    func writeTestFile(seconds: Double, hz: Double = 440) throws -> URL {
        let url = tempDir().appendingPathComponent("tone.wav")
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for ch in 0..<2 {
            let p = buffer.floatChannelData![ch]
            for i in 0..<Int(frames) { p[i] = Float(sin(2 * .pi * hz * Double(i) / 44_100)) * 0.5 }
        }
        try file.write(from: buffer)
        return url
    }

    @Test func convertsToSixteenKilohertzMono() throws {
        let url = try writeTestFile(seconds: 2)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let samples = try AudioFileLoader.load16kMono(url)
        #expect(abs(AudioFileLoader.duration(of: samples) - 2.0) < 0.05)
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.3 && peak < 0.7)   // level survives resampling
    }

    @Test func missingFileThrows() {
        #expect(throws: (any Error).self) { try AudioFileLoader.load16kMono(URL(fileURLWithPath: "/no/such/file.wav")) }
    }

    @Test func footprintIsPlausible() {
        let mb = Double(MemoryFootprint.currentBytes()) / 1_048_576
        #expect(mb > 5 && mb < 8_000)
    }
}
