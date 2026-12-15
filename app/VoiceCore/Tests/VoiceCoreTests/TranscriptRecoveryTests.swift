import Foundation
import Testing
@testable import VoiceCore

@Suite("Transcript recovery")
struct TranscriptRecoveryTests {
    struct Denied: LocalizedError {
        var errorDescription: String? { "Could not paste" }
    }

    @Test func aFailedPasteKeepsTheNewTranscriptAheadOfTheOldOne() async throws {
        let directory = tempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("history.json")
        let history = HistoryStore(url: file, limit: 4)
        await history.add(HistoryItem(text: "older", modelID: "fake", audioSeconds: 1, latencySeconds: 1))
        let r = DictationControllerTests().rig(activation: .hold, history: history)
        await r.output.failWith(Denied())
        for text in ["first take", "second take"] {
            await r.engine.setReply(text)
            await r.controller.handle(.pressed)
            await r.controller.handle(.released)
            await r.controller.waitUntilIdle()
            #expect(await r.controller.currentState() == .failed("Could not paste"))
            let latest = try #require(await history.last())
            #expect(latest.text == text)
            #expect(r.outcomes.get().last == .transcript(latest.id))
        }
        let reloaded = HistoryStore(url: file, limit: 4)
        #expect(await reloaded.all().map(\.text) == ["second take", "first take", "older"])
        #expect(await r.output.inserted.isEmpty)
    }

    @Test func pasteFailureRespectsDisabledHistory() async {
        let directory = tempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("history.json")
        let history = HistoryStore(url: file, limit: 0)
        let r = DictationControllerTests().rig(activation: .hold, history: history)
        await r.output.failWith(Denied())
        await r.controller.handle(.pressed)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await history.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func silenceOrEmptyWordsCannotSubstituteAnOlderTake() async throws {
        let directory = tempDir()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("history.json")
        let history = HistoryStore(url: file, limit: 3)
        let r = DictationControllerTests().rig(activation: .hold, history: history)
        func dictate() async {
            await r.controller.handle(.pressed)
            r.clock.advance(ms: 9_000)
            await r.controller.handle(.released)
            await r.controller.waitUntilIdle()
        }
        await dictate()
        let prior = try #require(await history.last())
        await r.recorder.setSamples(Array(repeating: 0, count: 9 * 16_000))
        await dictate()
        await r.recorder.setSamples([])
        await dictate()
        await r.recorder.setSamples(speechClip())
        await r.engine.setReply("um")
        await dictate()
        #expect(r.outcomes.get() == [.transcript(prior.id), .noSpeech, .noSpeech, .noText])
        #expect(await history.all() == [prior])
        #expect(await r.output.inserted == ["hello there"])
        #expect(await r.engine.calls.count == 2)
    }

    @Test func aShortTapOrExplicitCancelDoesNotReportSilence() async {
        let r = DictationControllerTests().rig(activation: .hold, samples: [])
        await r.controller.handle(.pressed)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        await r.controller.handle(.pressed)
        await r.controller.handle(.cancel)
        #expect(r.outcomes.get().isEmpty)
    }
}
