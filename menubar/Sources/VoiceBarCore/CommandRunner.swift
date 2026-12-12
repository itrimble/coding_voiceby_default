import Foundation

public struct CommandResult: Equatable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool

    public init(status: Int32, stdout: String = "", stderr: String = "", timedOut: Bool = false) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }

    public var succeeded: Bool { status == 0 && !timedOut }

    /// The best one-line explanation of a failure.
    public var errorText: String {
        if timedOut { return "timed out" }
        let text = stderr.isEmpty ? stdout : stderr
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Everything that starts a process goes through this, so tests can fake it.
public protocol CommandRunner {
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult
}

private final class Collector {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func append(out data: Data) { lock.lock(); out.append(data); lock.unlock() }
    func append(err data: Data) { lock.lock(); err.append(data); lock.unlock() }
    func text() -> (String, String) {
        lock.lock(); defer { lock.unlock() }
        return (String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }
}

public final class ProcessRunner: CommandRunner {
    public init() {}

    public func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        // Read as it arrives: `ps` output is bigger than a pipe buffer, so waiting first would deadlock.
        let collector = Collector()
        let outEOF = DispatchSemaphore(value: 0)
        let errEOF = DispatchSemaphore(value: 0)
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; outEOF.signal() } else { collector.append(out: data) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; errEOF.signal() } else { collector.append(err: data) }
        }

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            return CommandResult(status: 127, stderr: "could not start \(executable): \(error.localizedDescription)")
        }

        var timedOut = false
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            _ = exited.wait(timeout: .now() + 2)
        }
        // A detached child can keep the pipe open after we are done; do not wait on it for long.
        _ = outEOF.wait(timeout: .now() + 1)
        _ = errEOF.wait(timeout: .now() + 0.2)
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        let (out, err) = collector.text()
        let status: Int32 = process.isRunning ? -1 : process.terminationStatus
        return CommandResult(status: status, stdout: out, stderr: err, timedOut: timedOut)
    }
}
