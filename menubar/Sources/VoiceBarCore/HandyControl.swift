import Foundation

public struct HandySettings: Equatable {
    public var binary: String
    public var label: String
    public var plist: String
    public var uid: UInt32

    public init(binary: String = "/Applications/Handy.app/Contents/MacOS/handy",
                label: String = "local.ian.handy",
                plist: String? = nil,
                uid: UInt32 = getuid()) {
        self.binary = binary
        self.label = label
        self.plist = plist ?? NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist"
        self.uid = uid
    }

    /// Reads VOICEBAR_HANDY_BIN and VOICEBAR_HANDY_LABEL so tests can point at a stand-in process.
    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> HandySettings {
        var settings = HandySettings(label: environment["VOICEBAR_HANDY_LABEL"].flatMap { $0.isEmpty ? nil : $0 }
                                        ?? "local.ian.handy")
        if let binary = environment["VOICEBAR_HANDY_BIN"], !binary.isEmpty { settings.binary = binary }
        return settings
    }

    var domainTarget: String { "gui/\(uid)/\(label)" }
}

public struct HandyProcesses: Equatable {
    public var mains: [Int32] = []
    public var workers: [Int32] = []
    public var any: Bool { !mains.isEmpty || !workers.isEmpty }
    public init(mains: [Int32] = [], workers: [Int32] = []) { self.mains = mains; self.workers = workers }
}

public enum DictationResult: Equatable {
    case done
    case alreadyInState
    case failed(String)
}

/// Pauses and resumes dictation by stopping and starting Handy, the app that owns the dictation key.
///
/// Handy has no off switch of its own. It is not stopped with AppleScript (a re-signed app would ask for
/// Automation permission again) but with SIGTERM, and it is only ever started through its LaunchAgent,
/// because that route sets the HF_HOME that keeps the speech model on the internal SSD.
public final class HandyControl {
    private let settings: HandySettings
    private let runner: CommandRunner
    private let pause: (TimeInterval) -> Void
    private let fileExists: (String) -> Bool

    public init(settings: HandySettings, runner: CommandRunner,
                pause: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
                fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.settings = settings
        self.runner = runner
        self.pause = pause
        self.fileExists = fileExists
    }

    /// Splits `ps -axo pid=,command=` output into Handy's main process and its transcribe workers.
    /// Matching is by the exact executable path, so a Finder launch counts the same as a LaunchAgent one.
    public static func parse(psOutput: String, binary: String) -> HandyProcesses {
        var found = HandyProcesses()
        for line in psOutput.split(separator: "\n") {
            let trimmed = line.drop(while: { $0 == " " })
            guard let space = trimmed.firstIndex(of: " "), let pid = Int32(trimmed[..<space]) else { continue }
            let command = String(trimmed[trimmed.index(after: space)...].drop(while: { $0 == " " }))
            guard command == binary || command.hasPrefix(binary + " ") else { continue }
            if command.contains("--transcribe-worker") { found.workers.append(pid) } else { found.mains.append(pid) }
        }
        return found
    }

    public func processes() -> HandyProcesses {
        let result = runner.run("/bin/ps", ["-axww", "-o", "pid=,command="], timeout: 5)
        guard result.succeeded else { return HandyProcesses() }
        return HandyControl.parse(psOutput: result.stdout, binary: settings.binary)
    }

    public func isRunning() -> Bool { !processes().mains.isEmpty }

    /// Stop dictation. Never escalates to SIGKILL: if Handy will not quit, say so.
    public func stop() -> DictationResult {
        let before = processes()
        guard before.any else { return .alreadyInState }

        if !before.mains.isEmpty {
            // Mute-while-recording is on: end a recording in progress first, so output is not left muted.
            _ = runner.run(settings.binary, ["--cancel"], timeout: 3)
            pause(0.3)
            signal(before.mains)
            _ = waitUntil(seconds: 6) { self.processes().mains.isEmpty }
        }
        // The transcribe worker is a separate process; make sure no orphan keeps the model in memory.
        let orphans = processes().workers
        if !orphans.isEmpty {
            signal(orphans)
            _ = waitUntil(seconds: 3) { self.processes().workers.isEmpty }
        }
        let after = processes()
        if after.any {
            let pids = (after.mains + after.workers).map(String.init).joined(separator: ", ")
            return .failed("Handy is still running (process \(pids)). Quit it from its own menu.")
        }
        return .done
    }

    /// Start dictation again, through the LaunchAgent.
    public func start() -> DictationResult {
        if isRunning() { return .alreadyInState }
        var result = runner.run("/bin/launchctl", ["kickstart", settings.domainTarget], timeout: 8)
        if !result.succeeded {
            guard fileExists(settings.plist) else {
                return .failed("Handy's LaunchAgent \(settings.label) is not installed. Run scripts/install.sh.")
            }
            _ = runner.run("/bin/launchctl", ["bootstrap", "gui/\(settings.uid)", settings.plist], timeout: 8)
            result = runner.run("/bin/launchctl", ["kickstart", settings.domainTarget], timeout: 8)
            if !result.succeeded { return .failed("Could not start Handy: \(result.errorText)") }
        }
        return waitUntil(seconds: 8) { self.isRunning() } ? .done : .failed("Handy did not start.")
    }

    private func signal(_ pids: [Int32]) {
        _ = runner.run("/bin/kill", ["-TERM"] + pids.map(String.init), timeout: 3)
    }

    private func waitUntil(seconds: Double, _ condition: () -> Bool) -> Bool {
        var waited = 0.0
        while true {
            if condition() { return true }
            if waited >= seconds { return false }
            pause(0.25)
            waited += 0.25
        }
    }
}
