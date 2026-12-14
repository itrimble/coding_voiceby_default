import AppKit
import Foundation
import Testing
import VoiceCore

@Suite("Listening sounds")
struct ListeningSoundsTests {
    private func clip(_ name: String) throws -> [Float] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/VoiceBy/Resources/Sounds/Listening\(name).aiff")
        _ = try #require(NSSound(contentsOf: url, byReference: false))
        let samples = try AudioFileLoader.load16kMono(url)
        let peak = try #require(samples.map { abs($0) }.max())
        #expect((0.08...0.24).contains(peak))
        return samples
    }

    @Test func openingChimeAloneDoesNotPassTheSpeechGate() throws {
        let samples = try clip("Start")
        #expect(samples.count <= 1_280)  // 80 ms at 16 kHz
        let gate = SilenceTrimmer()
        let silence = [Float](repeating: 0, count: 8_000)
        // Exercise every possible alignment with the 20 ms voice detection frames.
        for offset in 0..<320 {
            let recording = Array(silence.dropLast(offset)) + samples + silence
            #expect(!gate.analyse(recording).hasSpeech)
        }
    }

    @Test func twoShortChimesMoveInOppositeDirections() throws {
        let start = try clip("Start")
        let end = try clip("End")
        #expect(end.count < 2_400)  // 150 ms
        func crossings(_ samples: [Float], from milliseconds: Int) -> Int {
            let section = samples.dropFirst(milliseconds * 16).prefix(20 * 16)
            return zip(section, section.dropFirst()).filter { $0.0 <= 0 && $0.1 > 0 }.count
        }
        #expect(crossings(start, from: 5) < crossings(start, from: 46))
        #expect(crossings(end, from: 5) > crossings(end, from: 68))
    }
}
