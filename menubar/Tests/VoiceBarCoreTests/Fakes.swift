import Foundation
@testable import VoiceBarCore

final class FakeRunner: CommandRunner {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
    }

    private(set) var calls: [Call] = []
    var handler: (String, [String]) -> CommandResult

    init(_ handler: @escaping (String, [String]) -> CommandResult = { _, _ in CommandResult(status: 0) }) {
        self.handler = handler
    }

    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult {
        calls.append(Call(executable: executable, arguments: arguments))
        return handler(executable, arguments)
    }

    /// Calls that are not the `ps` polling, in order.
    var actions: [Call] { calls.filter { $0.executable != "/bin/ps" } }
}

/// A pretend Mac with a pretend Handy on it. Nothing here touches a real process.
final class HandyWorld {
    let binary = "/Applications/Handy.app/Contents/MacOS/handy"
    var mains: [Int32]
    var workers: [Int32]
    var sigtermWorks = true
    var orphanWorkerSurvivesMain = false
    var kickstartFailuresRemaining = 0
    private(set) var runner: FakeRunner!

    init(mains: [Int32] = [], workers: [Int32] = []) {
        self.mains = mains
        self.workers = workers
        // Strong on purpose: one-line tests like HandyWorld().control() drop the world while the runner lives on.
        runner = FakeRunner { [self] exe, args in self.handle(exe, args) }
    }

    func control(plistExists: Bool = true, pauses: PauseLog = PauseLog()) -> HandyControl {
        HandyControl(settings: HandySettings(binary: binary, label: "local.ian.handy", plist: "/tmp/local.ian.handy.plist", uid: 501),
                     runner: runner, pause: pauses.record, fileExists: { _ in plistExists })
    }

    private func handle(_ exe: String, _ args: [String]) -> CommandResult {
        switch exe {
        case "/bin/ps":
            var lines = ["    1 /sbin/launchd",
                         "  501 \(binary)-helper --type=gpu",          // a lookalike: not Handy
                         "  777 /usr/bin/vim \(binary)"]                // mentions the path, but is not Handy
            lines += mains.map { "  \($0) \(binary) --start-hidden" }
            lines += workers.map { "  \($0) \(binary) --transcribe-worker" }
            return CommandResult(status: 0, stdout: lines.joined(separator: "\n") + "\n")
        case "/bin/kill":
            guard sigtermWorks else { return CommandResult(status: 0) }
            let pids = args.dropFirst().compactMap { Int32($0) }
            let mainDied = mains.contains(where: pids.contains)
            mains.removeAll(where: pids.contains)
            workers.removeAll(where: pids.contains)
            if mainDied && !orphanWorkerSurvivesMain { workers.removeAll() }
            return CommandResult(status: 0)
        case "/bin/launchctl":
            if args.first == "kickstart" {
                if kickstartFailuresRemaining > 0 {
                    kickstartFailuresRemaining -= 1
                    return CommandResult(status: 113, stderr: "Could not find service")
                }
                mains = [4242]
            }
            return CommandResult(status: 0)
        default:
            return CommandResult(status: 0)  // Handy's own --cancel
        }
    }
}

final class PauseLog {
    private(set) var total = 0.0
    func record(_ seconds: TimeInterval) { total += seconds }
}
