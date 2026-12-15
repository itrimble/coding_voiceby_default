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
        let cues: LockedBox<[ListeningCue]>
        let outcomes: LockedBox<[DictationOutcome]>
    }

    func rig(activation: Activation = .holdOrToggle, tailMs: Int = 150, cleaner: TextCleaner = TextCleaner(),
             samples: [Float]? = nil, history: HistoryStore? = nil,
             transcriptionTimeout: Double = 120, delay: (@Sendable () async -> Void)? = nil) -> Rig {
        let recorder = FakeRecorder(samples: samples ?? speechClip())
        let engine = FakeEngine(), output = FakeOutput(), clock = TestClock()
        let states = LockedBox<[DictationState]>([])
        let cues = LockedBox<[ListeningCue]>([])
        let outcomes = LockedBox<[DictationOutcome]>([])
        let deps = DictationController.Dependencies(
            recorder: recorder, engine: engine, output: output, history: history,
            now: { clock.now() }, sleep: { clock.recordSleep($0); await delay?() },
            onListeningCue: { cue in cues.set(cues.get() + [cue]) },
            onOutcome: { value in outcomes.set(outcomes.get() + [value]) },
            onState: { s in states.set(states.get() + [s]) })
        var cfg = DictationController.Config(activation: activation, holdThresholdMs: 300, tailMs: tailMs,
                                             cleaner: cleaner, modelID: "fake")
        cfg.transcriptionTimeoutSeconds = transcriptionTimeout
        return Rig(recorder: recorder, engine: engine, output: output, clock: clock,
                   controller: DictationController(config: cfg, dependencies: deps), states: states, cues: cues, outcomes: outcomes)
    }

    @Test func aStuckTranscriptionTimesOutAndTheNextPressCanStart() async {
        let r = rig(transcriptionTimeout: 0.2)
        await r.engine.holdTranscription()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_200)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.controller.currentState() == .failed(DictationError.transcriptionTimedOut.localizedDescription))
        #expect(await r.output.inserted.isEmpty)
        await r.engine.releaseTranscription()

        await r.controller.handle(.pressed)
        #expect(await r.controller.currentState() == .recording(latched: false))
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

    @Test func closeCuePrecedesTheTranscriptAndNeverRepeatsOnPaste() async {
        let r = rig()
        await r.engine.holdTranscription()
        await r.controller.handle(.pressed)
        #expect(r.cues.get() == [.start])
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        while await r.engine.calls.isEmpty { await Task.yield() }
        #expect(await r.recorder.stopped == 1)
        #expect(r.cues.get() == [.start, .end])
        #expect(await r.output.inserted.isEmpty)
        await r.engine.releaseTranscription()
        await r.controller.waitUntilIdle()
        #expect(r.cues.get() == [.start, .end])
    }

    @Test func aQuickTapLatchesRecordingOn() async {
        let r = rig()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 120)
        await r.controller.handle(.released)
        #expect(await r.controller.currentState() == .recording(latched: true))
        #expect(await r.output.inserted.isEmpty)

        #expect(r.cues.get() == [.start])
        r.clock.advance(ms: 3_000)
        await r.controller.handle(.pressed)   // second tap stops it
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted == ["hello there"])
        #expect(r.cues.get() == [.start, .end])
    }

    @Test func holdOnlyModeNeverLatches() async {
        let r = rig(activation: .hold)
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 100)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.recorder.stopped == 1)   // even a short tap stops; the clip is then too short to use
        #expect(r.cues.get() == [.start, .end])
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
        #expect(r.cues.get() == [.start, .end])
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
        #expect(r.cues.get() == [.start, .end])
    }

    @Test func losingTheListenerClosesTheMicAndAllowsTheNextHold() async {
        let r = rig()
        await r.controller.handle(.pressed)
        await r.controller.listenerDisconnected()
        #expect(await r.controller.currentState() == .idle)
        #expect(await r.recorder.cancelled == 1)
        #expect(await r.output.inserted.isEmpty)
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted == ["hello there"])
    }

    @Test func losingTheListenerAfterReleaseKeepsTheTranscript() async {
        let r = rig()
        await r.engine.holdTranscription()
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        while await r.engine.calls.isEmpty { await Task.yield() }
        await r.controller.listenerDisconnected()
        await r.engine.releaseTranscription()
        await r.controller.waitUntilIdle()
        #expect(await r.output.inserted == ["hello there"])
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
        #expect(r.cues.get() == [.start, .end])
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

    @Test func escapeDuringTheTailEndsOnceAndCannotStopTheNextHold() async {
        let pause = LockedBox<CheckedContinuation<Void, Never>?>(nil)
        let r = rig(delay: { await withCheckedContinuation { pause.set($0) } })
        await r.controller.handle(.pressed)
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.released)
        while pause.get() == nil { await Task.yield() }
        #expect(r.cues.get() == [.start])
        #expect(await r.recorder.stopped == 0)
        await r.controller.handle(.cancel)
        #expect(r.cues.get() == [.start, .end])
        #expect(await r.recorder.cancelled == 1)
        await r.controller.handle(.pressed)
        pause.get()?.resume()
        await r.controller.waitUntilIdle()
        #expect(await r.recorder.stopped == 0)
        #expect(r.cues.get() == [.start, .end, .start])
        await r.controller.handle(.cancel)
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
        #expect(r.cues.get() == [.start, .end])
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
        #expect(r.cues.get().isEmpty)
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

    @Test func bufferedTapKeepsListeningUntilTheNextPress() async {
        let r = rig()
        let down = Duration.seconds(10)
        await r.controller.handle(.pressed, at: down)
        // The app's serial stream may deliver key-up well after its Quartz timestamp.
        r.clock.advance(ms: 1_186)
        await r.controller.handle(.released, at: down + .milliseconds(90))
        #expect(await r.controller.currentState() == .recording(latched: true))
        #expect(await r.recorder.stopped == 0)
        #expect(r.cues.get() == [.start])
        await r.controller.handle(.pressed, at: down + .seconds(3))
        await r.controller.handle(.released, at: down + .milliseconds(3_070))
        await r.controller.waitUntilIdle()
        #expect(await r.controller.currentState() == .idle)
        #expect(await r.recorder.started == 1)
        #expect(await r.recorder.stopped == 1)
        #expect(r.cues.get() == [.start, .end])
        #expect(await r.output.inserted == ["hello there"])
    }

    @Test func physicalDurationDecidesTheBoundaryEvenWhenEventsArriveTogether() async {
        let down = Duration.nanoseconds(19_456_789_123_456)
        for nanos in [299_999_999, 300_000_000, 300_000_001, 1_440_000_000] {
            let r = rig()
            await r.controller.handle(.pressed, at: down)
            await r.controller.handle(.released, at: down + .nanoseconds(nanos))
            await r.controller.waitUntilIdle()
            if nanos < 300_000_000 {
                #expect(await r.controller.currentState() == .recording(latched: true))
                await r.controller.handle(.cancel)
            } else {
                #expect(await r.controller.currentState() == .idle)
                #expect(await r.recorder.stopped == 1)
            }
        }
    }

    @Test func bufferedShortcutUsesOriginalKeyTime() async {
        let r = rig()
        await r.controller.handle(.pressed, at: .seconds(12))
        r.clock.advance(ms: 1_000)
        await r.controller.handle(.interrupted, at: .milliseconds(12_070))
        await r.controller.handle(.released, at: .milliseconds(12_110))
        #expect(await r.controller.currentState() == .idle)
        #expect(await r.recorder.cancelled == 1)
        #expect(await r.output.inserted.isEmpty)
        #expect(r.cues.get() == [.start, .end])
    }

    @Test func lateShortcutAndExplicitActivationAreUnaffected() async {
        let r = rig()
        await r.controller.handle(.pressed, at: .seconds(2))
        await r.controller.handle(.interrupted, at: .milliseconds(2_400))
        #expect(await r.controller.currentState() == .recording(latched: false))
        await r.controller.handle(.cancel)

        let held = rig(activation: .hold)
        await held.controller.handle(.pressed, at: .seconds(2))
        await held.controller.handle(.released, at: .milliseconds(2_050))
        await held.controller.waitUntilIdle()
        #expect(await held.recorder.stopped == 1)

        let toggled = rig(activation: .toggle)
        await toggled.controller.handle(.pressed, at: .seconds(2))
        await toggled.controller.handle(.released, at: .seconds(5))
        #expect(await toggled.controller.currentState() == .recording(latched: true))
        await toggled.controller.handle(.cancel)
    }

    @Test func quickTapWhileTheMicOpensStaysLatched() async {
        let r = rig()
        await r.recorder.holdStart()
        let press = Task { await r.controller.handle(.pressed) }
        while await r.recorder.started == 0 { await Task.yield() }
        r.clock.advance(ms: 90)
        await r.controller.handle(.released)
        r.clock.advance(ms: 550)
        await r.recorder.releaseStart()
        await press.value
        await r.controller.waitUntilIdle()
        #expect(await r.controller.currentState() == .recording(latched: true))
        #expect(await r.recorder.stopped == 0)
        #expect(r.cues.get() == [.start])
        await r.controller.handle(.cancel)
    }

    @Test func releasingWhileTheMicIsStillOpeningStillStops() async {
        // AirPods take a moment to switch to headset mode. A release in that gap must not be lost.
        let r = rig(activation: .hold)
        await r.recorder.holdStart()
        let press = Task { await r.controller.handle(.pressed) }
        while await r.recorder.started == 0 { await Task.yield() }
        #expect(await r.controller.currentState() == .starting)
        #expect(r.cues.get().isEmpty)
        r.clock.advance(ms: 900)
        await r.controller.handle(.released)         // arrives while start() is still pending
        await r.recorder.releaseStart()
        await press.value
        await r.controller.waitUntilIdle()
        #expect(await r.recorder.stopped == 1)
        #expect(await r.output.inserted == ["hello there"])
        #expect(r.cues.get() == [.start, .end])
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
        #expect(r.cues.get().isEmpty)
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
