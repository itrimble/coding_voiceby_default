import XCTest
@testable import VoiceBarCore

final class VoiceCLITests: XCTestCase {
    private let sample = #"{"muted":true,"muted_by":"flag","config_muted":false,"voice":"bf_emma","speed":1.2,"volume":0.5,"lang_code":"b","label":"project","speak_headless":true,"config_path":"/h/config.toml"}"#

    private func cli(_ runner: FakeRunner) -> VoiceCLI { VoiceCLI(binary: "/h/bin/voice", runner: runner) }

    func testStateDecodesWhatThePythonSideSays() throws {
        let runner = FakeRunner { _, _ in CommandResult(status: 0, stdout: self.sample + "\n") }
        let state = try cli(runner).state()
        XCTAssertEqual(state, VoiceState(muted: true, mutedBy: "flag", configMuted: false, voice: "bf_emma", speed: 1.2,
                                         volume: 0.5, langCode: "b", label: "project", speakHeadless: true,
                                         configPath: "/h/config.toml"))
        XCTAssertEqual(runner.calls, [.init(executable: "/h/bin/voice", arguments: ["state"])])
    }

    func testStateFromAnOlderVoiceCommandHasNoConfigMutedField() throws {
        let old = sample.replacingOccurrences(of: #""config_muted":false,"#, with: "")
        let state = try cli(FakeRunner { _, _ in CommandResult(status: 0, stdout: old) }).state()
        XCTAssertNil(state.configMuted)
    }

    func testStateFailureCarriesTheCommandsOwnMessage() {
        let runner = FakeRunner { _, _ in CommandResult(status: 2, stderr: "usage: voice ...\n") }
        XCTAssertThrowsError(try cli(runner).state()) { XCTAssertEqual($0 as? VoiceCLIError, .failed("usage: voice ...")) }
    }

    func testStateWithGarbageIsReportedNotCrashed() {
        let runner = FakeRunner { _, _ in CommandResult(status: 0, stdout: "voice: spoken plain-English summaries") }
        XCTAssertThrowsError(try cli(runner).state()) {
            guard case .unreadable? = $0 as? VoiceCLIError else { return XCTFail("\($0)") }
        }
    }

    func testMuteAndUnmuteCallTheExistingCommands() {
        let runner = FakeRunner()
        cli(runner).setMuted(true)
        cli(runner).setMuted(false)
        XCTAssertEqual(runner.calls.map { $0.arguments }, [["off"], ["on"]])
    }

    func testUnmutingAlsoClearsAConfigMuteWhenAsked() {
        let runner = FakeRunner()
        cli(runner).setMuted(false, clearConfig: true)
        XCTAssertEqual(runner.calls.map { $0.arguments }, [["on"], ["set", "muted", "false"]])
    }

    func testFailedUnmuteDoesNotGoOnToEditTheConfig() {
        let runner = FakeRunner { _, _ in CommandResult(status: 1) }
        cli(runner).setMuted(false, clearConfig: true)
        XCTAssertEqual(runner.calls.count, 1)
    }

    func testSetAgainStopAndTryUseTheRightSubcommands() {
        let runner = FakeRunner()
        let voice = cli(runner)
        voice.set("speed", "1.10")
        voice.repeatLast()
        voice.stopSpeaking()
        voice.tryVoice("bf_emma")
        XCTAssertEqual(runner.calls.map { $0.arguments }, [["set", "speed", "1.10"], ["again"], ["stop"], ["try", "bf_emma"]])
    }

    func testVoicesParsesTheJsonList() throws {
        let runner = FakeRunner { _, _ in CommandResult(status: 0, stdout: #"{"voices":["af_heart","bf_emma"],"current":"af_heart"}"#) }
        XCTAssertEqual(try cli(runner).voices(), ["af_heart", "bf_emma"])
        XCTAssertEqual(runner.calls.first?.arguments, ["voices", "--json"])
    }

    func testVoicesFailsCleanlyWhenTheServerIsDown() {
        let runner = FakeRunner { _, _ in CommandResult(status: 1, stderr: "Could not reach the voice server") }
        XCTAssertThrowsError(try cli(runner).voices())
    }

    func testPathsHonourVoiceStackHome() {
        XCTAssertEqual(VoiceStackPaths.current(environment: ["VOICE_STACK_HOME": "/tmp/vs"]).voiceBinary, "/tmp/vs/bin/voice")
        XCTAssertEqual(VoiceStackPaths.current(environment: ["VOICE_STACK_HOME": "/tmp/vs"]).muteFlag, "/tmp/vs/muted")
        XCTAssertTrue(VoiceStackPaths.current(environment: [:]).home.hasSuffix("/.voice-stack"))
    }
}
