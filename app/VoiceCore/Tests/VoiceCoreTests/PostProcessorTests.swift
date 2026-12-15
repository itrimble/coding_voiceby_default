import Foundation
import Testing
@testable import VoiceCore

@Suite("Post-processing")
struct PostProcessorTests {
    @Test func emptyCommandPassesTextThrough() async {
        let result = await PostProcessor(command: "  ").process("keep me")
        #expect(result == "keep me")
    }

    @Test func commandSeesStdinAndPrintsReplacement() async {
        let result = await PostProcessor(command: "tr '[:lower:]' '[:upper:]'", timeout: 5).process("hello there")
        #expect(result == "HELLO THERE")
    }

    @Test func failingCommandKeepsOriginal() async {
        let result = await PostProcessor(command: "exit 3", timeout: 5).process("keep me")
        #expect(result == "keep me")
    }

    @Test func emptyOutputKeepsOriginal() async {
        let result = await PostProcessor(command: "cat >/dev/null", timeout: 5).process("keep me")
        #expect(result == "keep me")
    }

    /// Regression: writing stdin to a command that has already exited raised SIGPIPE and killed
    /// the whole app, taking the dictation with it.
    @Test func commandThatIgnoresStdinDoesNotKillTheApp() async {
        let text = String(repeating: "keep me ", count: 20_000)
        let result = await PostProcessor(command: "true", timeout: 5).process(text)
        #expect(result == text)
    }

    @Test func largeOutputArrivesWhole() async {
        let text = String(repeating: "x", count: 200_000)
        let result = await PostProcessor(command: "cat", timeout: 10).process(text)
        #expect(result.utf8.count == text.utf8.count)
    }

    @Test func backgroundChildHoldingStdoutDoesNotHangThePipeline() async {
        let started = Date()
        let result = await PostProcessor(command: "sleep 5 & exit 0", timeout: 10).process("keep me")
        #expect(result == "keep me")
        #expect(Date().timeIntervalSince(started) < 2)
    }

    @Test func runawayOutputKeepsTheOriginalAndStopsTheCommand() async {
        let text = "keep me"
        let result = await PostProcessor(command: "yes x | head -c 2000000", timeout: 10).process(text)
        #expect(result == text)
    }

    @Test func timeoutKeepsOriginalAndReturnsQuickly() async {
        let started = Date()
        let result = await PostProcessor(command: "exec sleep 20", timeout: 0.4).process("keep me")
        let elapsed = Date().timeIntervalSince(started)
        #expect(result == "keep me")
        #expect(elapsed < 5)
    }
}
