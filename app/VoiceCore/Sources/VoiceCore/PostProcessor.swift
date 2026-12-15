import Darwin
import Foundation

/// Collects stdout from the readability handler, which runs on another queue.
private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var ended = false
    private var overflowed = false
    private let limit: Int64

    init(limit: Int64) { self.limit = limit }

    func append(_ chunk: Data) {
        lock.withLock {
            if Int64(data.count) + Int64(chunk.count) > limit {
                overflowed = true
            } else {
                data.append(chunk)
            }
        }
    }
    func finish() { lock.withLock { ended = true } }
    var value: Data { lock.withLock { data } }
    var isEnded: Bool { lock.withLock { ended } }
    var hasOverflowed: Bool { lock.withLock { overflowed } }
}

/// `Pipe` is not Sendable, but the write end is only touched by one detached task at a time.
private final class PipeBox: @unchecked Sendable {
    let pipe: Pipe
    init(_ pipe: Pipe) { self.pipe = pipe }
}

/// The optional last step: hand the cleaned transcript to a shell command and use what it prints.
///
/// This is deliberately a command, not a provider: it works with any local tool (`ollama run …`,
/// a Python script, `tr`), keeps the API keys and the model choice outside this app, and does
/// nothing at all when the command is empty. A failure, a non-zero exit or a timeout returns the
/// unpolished text, because losing a dictation to a broken hook is worse than a rough sentence.
public struct PostProcessor: Equatable, Sendable {
    /// No polish step should print megabytes; a runaway command must not grow this app without bound.
    private static let maxOutputBytes: Int64 = 1_000_000

    public var command: String
    public var timeout: Double

    public init(command: String, timeout: Double = 8) {
        self.command = command
        self.timeout = timeout
    }

    /// The text to insert. `text` when there is no command, the command fails, or it runs too long.
    public func process(_ text: String) async -> String {
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !text.isEmpty else { return text }
        // App Sandbox forbids spawning /bin/sh; the settings UI says so, and this keeps a stale
        // command from being attempted after a build switches to the sandboxed variant.
        guard !Sandbox.isActive else { return text }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let box = OutputBox(limit: Self.maxOutputBytes)
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                box.finish()
            } else {
                box.append(chunk)
            }
        }
        defer { output.fileHandleForReading.readabilityHandler = nil }

        // A command that exits without reading stdin would otherwise kill the whole app with
        // SIGPIPE on the write below. That is a dictation lost, not a bad polish step.
        signal(SIGPIPE, SIG_IGN)
        do { try process.run() } catch { return text }
        // The parent must not hold the child's stdout open, or EOF never arrives.
        try? output.fileHandleForWriting.close()

        // Write stdin off the caller's cooperative thread: a command that never reads it would
        // otherwise block the pipeline until the timeout, and this task must stay cancellable.
        let inputBox = PipeBox(input)
        let payload = Data(text.utf8)
        let writer = Task.detached {
            do { try inputBox.pipe.fileHandleForWriting.write(contentsOf: payload) } catch { }
            try? inputBox.pipe.fileHandleForWriting.close()
        }

        let deadline = Date().addingTimeInterval(max(0.2, min(timeout, 120)))
        while process.isRunning && !box.hasOverflowed && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(40))
        }
        if process.isRunning {
            Self.killTree(process.processIdentifier)
            process.terminate()
            try? input.fileHandleForWriting.close()
            try? await Task.sleep(for: .milliseconds(120))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            writer.cancel()
            return text
        }
        if box.hasOverflowed { return text }
        _ = await writer.value
        // The handler is asynchronous. Give it a moment to see EOF rather than reading the pipe
        // synchronously: a background grandchild can inherit stdout and never close it, which
        // would block a `readDataToEndOfFile` forever.
        for _ in 0..<20 where !box.isEnded {
            try? await Task.sleep(for: .milliseconds(10))
        }
        output.fileHandleForReading.readabilityHandler = nil
        guard process.terminationStatus == 0 else { return text }
        let polished = String(decoding: box.value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return polished.isEmpty ? text : polished
    }

    /// `terminate()` reaches the shell but not the children it started. Ask `pgrep` for the tree
    /// and kill it deepest-first, so a hung command cannot leave a `sleep` or a model call behind.
    private static func killTree(_ pid: pid_t) {
        let finder = Process()
        finder.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        finder.arguments = ["-P", String(pid)]
        let pipe = Pipe()
        finder.standardOutput = pipe
        finder.standardError = FileHandle.nullDevice
        guard (try? finder.run()) != nil else { return }
        finder.waitUntilExit()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        for line in String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline) {
            if let child = pid_t(line), child > 1 {
                killTree(child)
                kill(child, SIGKILL)
            }
        }
    }
}
