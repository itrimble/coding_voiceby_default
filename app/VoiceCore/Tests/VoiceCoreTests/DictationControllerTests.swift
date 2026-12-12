import Testing
import Foundation
@testable import VoiceCore

@Suite("Dictation controller")
struct DictationControllerTests {
    struct Rig {
        let recorder: FakeRecorder
        let engine: FakeEngine
        let output: FakeOutput
        let clock: TestClock
        let controller: DictationController
        let states: LockedBox<[DictationState]>
    }

    func rig(activation: Activation = .holdOrToggle, tailMs: Int = 150, cleaner: TextCleaner = TextCleaner(),
             samples: [Float]? = nil, history: HistoryStore? = nil) -> Rig {
        let recorder = FakeRecorder(samples: samples ?? speechClip())
        let engine = FakeEngine(), output = FakeOutput(), clock = TestClock()
        let states = LockedBox<[DictationState]>([])
        let deps = DictationController.Dependencies(
            recorder: recorder, engine: engine, output: output, history: history,
            now: { clock.now() }, sleep: { clock.recordSleep($0) },
            onState: { s in states.set(states.get() + [s]) })
        let cfg = DictationController.Config(activation: activation, holdThresholdMs: 300, tailMs: tailMs,
                                             cleaner: cleaner, modelID: "fake")
        return Rig(recorder: recorder, engine: engine, output: output, clock: clock,
                   controller: DictationController(config: cfg, dependencies: deps), states: states)
    }

    @Test func holdRecordsWhileDownAndPastesOnRelease() async {
        let r = rig()
        await r.controller.handle(.pressed)
        #expect(await r.controller.currentState() == .recording(latched: false))
        r.clock.advance(ms: 1_200)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted == ["hello there"])
        #expect(await r.controller.currentState() == .idle)
        #expect(await r.recorder.stopped == 1)
    }

    @Test func aQuickTapLatchesRecordingOn() async {
        let r = rig()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 120)
        await r.controller.handle(.released)
        #expect(await r.controller.currentState() == .recording(latched: true))
        #expect(await r.output.inserted.isEmpty)

        r.clock.advance(ms: 3_000)
        await r.controller.handle(.pressed)   // second tap stops it
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted == ["hello there"])
    }

    @Test func holdOnlyModeNeverLatches() async {
        let r = rig(activation: .hold)
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 100)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.recorder.stopped == 1)   // even a short tap stops; the clip is then too short to use
    }

    @Test func toggleModeStartsLatchedAndIgnoresRelease() async {
        let r = rig(activation: .toggle)
        await r.controller.handle(.pressed)
        #expect(await r.controller.currentState() == .recording(latched: true))
        r.clock.advance(ms: 2_000)
        await r.controller.handle(.released)
        #expect(await r.controller.currentState() == .recording(latched: true))
        await r.controller.handle(.pressed)
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted == ["hello there"])
    }

    @Test func cancelDiscardsTheAudioAndPastesNothing() async {
        let r = rig()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.cancel)
        await r.controller.waitUntilIdle()
        #expect(await r.controller.currentState() == .idle)
        #expect(await r.recorder.cancelled == 1)
        #expect(await r.output.inserted.isEmpty)
        #expect(await r.engine.calls.isEmpty)
    }

    @Test func cancelWhileTranscribingDropsTheResult() async {
        let r = rig()
        await r.engine.holdTranscription()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        while await r.engine.calls.isEmpty { await Task.yield() }   // engine is now busy
        await r.controller.handle(.cancel)
        await r.engine.releaseTranscription()
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted.isEmpty)
        #expect(await r.controller.currentState() == .idle)
    }

    @Test func aShortcutChordCancelsAnEarlyPress() async {
        let r = rig()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 80)                 // Right Option, then E, a few ms apart
        await r.controller.handle(.interrupted)
        #expect(await r.controller.currentState() == .idle)
        #expect(await r.recorder.cancelled == 1)
    }

    @Test func aLateKeyDuringALongHoldDoesNotCancel() async {
        let r = rig()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 2_000)
        await r.controller.handle(.interrupted)
        #expect(await r.controller.currentState() == .recording(latched: false))
    }

    @Test func silenceProducesNoTextAndNoEngineCall() async {
        let r = rig(samples: SilenceTrimmerTests.hush(seconds: 2))
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 2_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted.isEmpty)
        #expect(await r.engine.calls.isEmpty)
        #expect(await r.controller.currentState() == .idle)
    }

    @Test func anAccidentalTapIsDroppedBeforeTheEngine() async {
        let r = rig(activation: .hold, samples: SilenceTrimmerTests.tone(seconds: 0.1))
        await r.controller.handle(.pressed)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.engine.calls.isEmpty)
    }

    @Test func theEngineOnlySeesTrimmedAudio() async {
        let r = rig()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 2_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        let seen = await r.engine.calls
        #expect(seen.count == 1)
        #expect(seen[0] < speechClip().count)   // the dead air either side was cut
    }

    @Test func fillersAreCleanedBeforePasting() async {
        let r = rig(cleaner: TextCleaner(dictionary: ["swift ui": "SwiftUI"], appendTrailingSpace: true))
        await r.engine.setReply("Um, open swift ui")
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted == ["Open SwiftUI "])
    }

    @Test func aReplyThatCleansToNothingPastesNothing() async {
        let r = rig()
        await r.engine.setReply("um")
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted.isEmpty)
    }

    @Test func theTailIsRecordedBeforeStopping() async {
        let r = rig(tailMs: 250)
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(r.clock.sleeps == [250])
    }

    @Test func engineErrorShowsAsFailedAndPastesNothing() async {
        let r = rig()
        await r.engine.failWith(EngineError.failed("boom"))
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.controller.currentState() == .failed("Transcription failed: boom."))
        #expect(await r.output.inserted.isEmpty)
    }

    @Test func afterAFailureTheNextPressStartsFresh() async {
        let r = rig()
        await r.engine.failWith(EngineError.failed("boom"))
        await r.controller.handle(.pressed); r.clock.advance(ms: 1_000); await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        await r.engine.failWith(nil)
        await r.controller.handle(.pressed)
        #expect(await r.controller.currentState() == .recording(latched: false))
    }

    @Test func microphoneFailureIsReported() async {
        struct NoMic: Error, LocalizedError { var errorDescription: String? { "no microphone" } }
        let r = rig()
        await r.recorder.failStart(with: NoMic())
        await r.controller.handle(.pressed)
        #expect(await r.controller.currentState() == .failed("no microphone"))
    }

    @Test func pressesWhileTranscribingAreIgnored() async {
        let r = rig()
        await r.engine.holdTranscription()
        await r.controller.handle(.pressed); r.clock.advance(ms: 1_000); await r.controller.handle(.released)
        while await r.engine.calls.isEmpty { await Task.yield() }
        await r.controller.handle(.pressed)
        #expect(await r.controller.currentState() == .transcribing)
        #expect(await r.recorder.started == 1)
        await r.engine.releaseTranscription()
        await r.controller.waitUntilIdle()
    }

    @Test func releasingWhileTheMicIsStillOpeningStillStops() async {
        // AirPods take a moment to switch to headset mode. A release in that gap must not be lost.
        let r = rig(activation: .hold)
        await r.recorder.holdStart()
        let press = Task { await r.controller.handle(.pressed) }
        while await r.recorder.started == 0 { await Task.yield() }
        #expect(await r.controller.currentState() == .starting)
        r.clock.advance(ms: 900)
        await r.controller.handle(.released)         // arrives while start() is still pending
        await r.recorder.releaseStart()
        await press.value
        await r.controller.waitUntilIdle()
        #expect(await r.recorder.stopped == 1)
        #expect(await r.output.inserted == ["hello there"])
    }

    @Test func cancelWhileTheMicIsOpeningClosesItAgain() async {
        let r = rig()
        await r.recorder.holdStart()
        let press = Task { await r.controller.handle(.pressed) }
        while await r.recorder.started == 0 { await Task.yield() }
        await r.controller.handle(.cancel)
        await r.recorder.releaseStart()
        await press.value
        #expect(await r.controller.currentState() == .idle)
        #expect(await r.recorder.cancelled >= 1)
        #expect(await r.output.inserted.isEmpty)
    }

    @Test func historyRecordsTextModelAndLatency() async {
        let url = tempDir().appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let history = HistoryStore(url: url, limit: 10)
        let r = rig(history: history)
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        let item = await history.last()
        #expect(item?.text == "hello there")
        #expect(item?.modelID == "fake")
        #expect((item?.audioSeconds ?? 0) > 1.5)
    }

    @Test func stateChangesAreReportedInOrder() async {
        let r = rig()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(r.states.get() == [.starting, .recording(latched: false), .transcribing, .idle])
    }
}
