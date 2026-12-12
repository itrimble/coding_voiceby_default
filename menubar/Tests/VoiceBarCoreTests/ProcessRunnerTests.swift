import XCTest
@testable import VoiceBarCore

/// These start real (harmless) processes.
final class ProcessRunnerTests: XCTestCase {
    private let runner = ProcessRunner()

    func testCapturesOutputAndStatus() {
        let ok = runner.run("/bin/echo", ["hi"], timeout: 5)
        XCTAssertEqual(ok, CommandResult(status: 0, stdout: "hi\n"))
        XCTAssertEqual(runner.run("/usr/bin/false", [], timeout: 5).status, 1)
    }

    func testCapturesStderrSeparately() {
        let result = runner.run("/bin/sh", ["-c", "echo out; echo err 1>&2; exit 3"], timeout: 5)
        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.stdout, "out\n")
        XCTAssertEqual(result.errorText, "err")
        XCTAssertFalse(result.succeeded)
    }

    func testLargeOutputDoesNotDeadlock() {
        let result = runner.run("/usr/bin/seq", ["1", "300000"], timeout: 10)  // about 2 MB, far over a pipe buffer
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.stdout.split(separator: "\n").count, 300000)
    }

    func testTimeoutKillsTheProcessAndSaysSo() {
        let started = Date()
        let result = runner.run("/bin/sleep", ["30"], timeout: 0.3)
        XCTAssertTrue(result.timedOut)
        XCTAssertFalse(result.succeeded)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testMissingProgramIsAFailureNotACrash() {
        let result = runner.run("/nonexistent/program", [], timeout: 5)
        XCTAssertEqual(result.status, 127)
        XCTAssertTrue(result.stderr.contains("could not start"))
    }

    func testADetachedChildHoldingThePipeDoesNotHangUs() {
        // `voice again` starts a speaker that may outlive it. We must return with what the command printed.
        let started = Date()
        let result = runner.run("/bin/sh", ["-c", "sleep 4 & echo hi"], timeout: 5)
        XCTAssertEqual(result.stdout, "hi\n")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }
}
