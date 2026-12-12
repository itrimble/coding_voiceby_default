import XCTest
@testable import VoiceBarCore

final class HandyControlTests: XCTestCase {
    private let binary = "/Applications/Handy.app/Contents/MacOS/handy"

    func testParseSeparatesMainFromWorkerAndIgnoresLookalikes() {
        let ps = """
            1 /sbin/launchd
          100 \(binary) --start-hidden
          101 \(binary) --transcribe-worker
          102 \(binary)
          200 \(binary)-helper --type=gpu
          300 /usr/bin/vim \(binary)
        not-a-line
        """
        let found = HandyControl.parse(psOutput: ps, binary: binary)
        XCTAssertEqual(found.mains, [100, 102])  // a Finder launch has no arguments and still counts
        XCTAssertEqual(found.workers, [101])
    }

    func testIsRunningLooksAtTheMainProcessOnly() {
        XCTAssertTrue(HandyWorld(mains: [10]).control().isRunning())
        XCTAssertFalse(HandyWorld(workers: [11]).control().isRunning())
        XCTAssertFalse(HandyWorld().control().isRunning())
    }

    func testStopCancelsARecordingThenSendsSigtermToTheMainProcess() {
        let world = HandyWorld(mains: [10], workers: [11])
        XCTAssertEqual(world.control().stop(), .done)
        XCTAssertEqual(world.runner.actions, [
            .init(executable: binary, arguments: ["--cancel"]),
            .init(executable: "/bin/kill", arguments: ["-TERM", "10"]),
        ])
        XCTAssertTrue(world.mains.isEmpty && world.workers.isEmpty)
    }

    func testStopWhenAlreadyStoppedDoesNothing() {
        let world = HandyWorld()
        XCTAssertEqual(world.control().stop(), .alreadyInState)
        XCTAssertTrue(world.runner.actions.isEmpty)
    }

    func testStopCleansUpAnOrphanedWorker() {
        let world = HandyWorld(mains: [10], workers: [11])
        world.orphanWorkerSurvivesMain = true
        XCTAssertEqual(world.control().stop(), .done)
        XCTAssertEqual(world.runner.actions.last, .init(executable: "/bin/kill", arguments: ["-TERM", "11"]))
        XCTAssertTrue(world.workers.isEmpty)
    }

    func testStopOfAWorkerOnlyHandyStillWorks() {
        let world = HandyWorld(workers: [11])
        XCTAssertEqual(world.control().stop(), .done)
        XCTAssertFalse(world.runner.actions.contains { $0.executable == binary }, "no recording to cancel")
    }

    func testStopNeverEscalatesToSigkillAndSaysWhatIsLeft() {
        let world = HandyWorld(mains: [10])
        world.sigtermWorks = false
        let pauses = PauseLog()
        guard case .failed(let message) = world.control(pauses: pauses).stop() else { return XCTFail("should fail") }
        XCTAssertTrue(message.contains("10"), message)
        let signals = world.runner.actions.filter { $0.executable == "/bin/kill" }.flatMap { $0.arguments }
        XCTAssertFalse(signals.contains("-KILL") || signals.contains("-9"), "must not force-kill Handy")
        XCTAssertGreaterThanOrEqual(pauses.total, 6, "gave Handy time to quit before giving up")
    }

    func testStartUsesTheLaunchAgentAndNeverOpensTheApp() {
        let world = HandyWorld()
        XCTAssertEqual(world.control().start(), .done)
        XCTAssertEqual(world.runner.actions, [.init(executable: "/bin/launchctl", arguments: ["kickstart", "gui/501/local.ian.handy"])])
    }

    func testStartWhenAlreadyRunningTouchesNothing() {
        let world = HandyWorld(mains: [10])
        XCTAssertEqual(world.control().start(), .alreadyInState)
        XCTAssertTrue(world.runner.actions.isEmpty)
    }

    func testStartBootstrapsTheAgentWhenItIsNotLoaded() {
        let world = HandyWorld()
        world.kickstartFailuresRemaining = 1
        XCTAssertEqual(world.control(plistExists: true).start(), .done)
        XCTAssertEqual(world.runner.actions.map { $0.arguments.first }, ["kickstart", "bootstrap", "kickstart"])
        XCTAssertEqual(world.runner.actions[1].arguments, ["bootstrap", "gui/501", "/tmp/local.ian.handy.plist"])
    }

    func testStartSaysSoWhenTheAgentIsNotInstalled() {
        let world = HandyWorld()
        world.kickstartFailuresRemaining = 1
        guard case .failed(let message) = world.control(plistExists: false).start() else { return XCTFail("should fail") }
        XCTAssertTrue(message.contains("LaunchAgent"), message)
    }

    func testEnvironmentCanPointAtAStandInProcess() {
        let settings = HandySettings.current(environment: ["VOICEBAR_HANDY_BIN": "/tmp/fake/handy",
                                                           "VOICEBAR_HANDY_LABEL": "local.test.fake"])
        XCTAssertEqual(settings.binary, "/tmp/fake/handy")
        XCTAssertEqual(settings.label, "local.test.fake")
        XCTAssertTrue(settings.plist.hasSuffix("/Library/LaunchAgents/local.test.fake.plist"))
        XCTAssertEqual(HandySettings.current(environment: [:]).label, "local.ian.handy")
    }
}
