import Foundation
import CryptoKit
@testable import VoiceCore

/// A tiny stand-in for huggingface.co: it serves the info, tree and file URLs the client uses,
/// from memory, and counts what was fetched.
final class FakeHub: HTTPTransport, @unchecked Sendable {
    struct Repo {
        var sha: String
        var gated = false
        var files: [String: Data]
        var corrupt: Set<String> = []   // serve different bytes than the tree promised
    }

    private let lock = NSLock()
    private var repos: [String: Repo] = [:]
    private(set) var downloads: [String] = []
    private(set) var treeCalls = 0

    func set(_ id: String, _ repo: Repo) { lock.lock(); repos[id] = repo; lock.unlock() }
    func repo(_ id: String) -> Repo? { lock.lock(); defer { lock.unlock() }; return repos[id] }

    static func lfsOID(_ d: Data) -> String { SHA256.hash(data: d).hex }
    static func blobOID(_ d: Data) -> String {
        var h = Insecure.SHA1(); h.update(data: Data("blob \(d.count)\0".utf8)); h.update(data: d); return h.finalize().hex
    }

    private func response(_ url: URL, _ code: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
    }

    /// Synchronous so the lock is never held across a suspension point.
    private func serve(_ url: URL) throws -> (Data, Int) {
        try lock.withLock {
            let parts = url.path.split(separator: "/").map(String.init)  // ["api","models",org,name,("tree",rev)]
            guard parts.count >= 4, parts[0] == "api", parts[1] == "models" else { return (Data(), 404) }
            let id = "\(parts[2])/\(parts[3])"
            guard let repo = repos[id] else { return (Data(), 404) }
            if parts.count == 4 {
                let obj: [String: Any] = ["sha": repo.sha, "gated": repo.gated, "cardData": ["license": "cc-by-4.0"]]
                return (try JSONSerialization.data(withJSONObject: obj), 200)
            }
            treeCalls += 1
            let rows: [[String: Any]] = repo.files.sorted { $0.key < $1.key }.map { path, data in
                var row: [String: Any] = ["type": "file", "path": path, "size": data.count, "oid": Self.blobOID(data)]
                if data.count > 100 { row["lfs"] = ["oid": Self.lfsOID(data)] }   // big files are LFS, small ones are not
                return row
            }
            return (try JSONSerialization.data(withJSONObject: rows), 200)
        }
    }

    private func lookup(_ url: URL) -> Data? {
        lock.withLock {
            let parts = url.path.split(separator: "/").map(String.init)  // [org,name,"resolve",rev,path...]
            let id = "\(parts[0])/\(parts[1])"
            let path = parts.dropFirst(4).joined(separator: "/")
            downloads.append(path)
            guard let repo = repos[id], var data = repo.files[path] else { return nil }
            if repo.corrupt.contains(path) { data = Data(repeating: 0x41, count: data.count) }
            return data
        }
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let (data, code) = try serve(url)
        return (data, response(url, code))
    }

    func download(_ request: URLRequest, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> (URL, HTTPURLResponse) {
        let url = request.url!
        guard let data = lookup(url) else { return (URL(fileURLWithPath: "/dev/null"), response(url, 404)) }
        guard Int64(data.count) <= limit else { throw HFError.tooLarge(limit) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fakehub-\(UUID().uuidString)")
        try data.write(to: tmp)
        progress(Int64(data.count))
        return (tmp, response(url))
    }
}

func bytes(_ n: Int, seed: UInt8 = 1) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &+ Int(seed)) }) }

func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("vc-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

// MARK: - Dictation fakes

actor FakeRecorder: AudioRecording {
    var samples: [Float]
    var startError: Error?
    var startDelay = false
    private(set) var started = 0, stopped = 0, cancelled = 0
    private var startContinuation: CheckedContinuation<Void, Never>?

    init(samples: [Float]) { self.samples = samples }
    func setSamples(_ s: [Float]) { samples = s }
    func failStart(with e: Error?) { startError = e }
    func holdStart() { startDelay = true }
    func releaseStart() { startDelay = false; startContinuation?.resume(); startContinuation = nil }

    func start() async throws {
        started += 1
        if let startError { throw startError }
        if startDelay { await withCheckedContinuation { startContinuation = $0 } }
    }
    func stop() async -> [Float] { stopped += 1; return samples }
    func cancel() async { cancelled += 1 }
}

actor FakeEngine: SpeechEngine {
    nonisolated let engineID = "fake"
    var reply = "hello there"
    var error: Error?
    var gate = false
    private(set) var calls: [Int] = []
    private var waiter: CheckedContinuation<Void, Never>?

    func setReply(_ r: String) { reply = r }
    func failWith(_ e: Error?) { error = e }
    func holdTranscription() { gate = true }
    func releaseTranscription() { gate = false; waiter?.resume(); waiter = nil }

    func load(_ entry: ModelEntry, installed: InstalledModel?, language: String?) async throws {}
    func unload() async {}
    func transcribe(_ samples: [Float]) async throws -> Transcript {
        calls.append(samples.count)
        if gate { await withCheckedContinuation { waiter = $0 } }
        if let error { throw error }
        return Transcript(text: reply)
    }
}

actor FakeOutput: TextOutput {
    private(set) var inserted: [String] = []
    var error: Error?
    func failWith(_ e: Error?) { error = e }
    func insert(_ text: String) async throws {
        if let error { throw error }
        inserted.append(text)
    }
}

/// A clock the test moves by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date(timeIntervalSince1970: 1_000_000)
    private(set) var sleeps: [Int] = []
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return t }
    func advance(ms: Int) { lock.lock(); t = t.addingTimeInterval(Double(ms) / 1000); lock.unlock() }
    func recordSleep(_ ms: Int) { lock.lock(); sleeps.append(ms); lock.unlock() }
}

/// One second of "speech" with quiet room noise either side, long enough to pass every gate.
func speechClip() -> [Float] {
    SilenceTrimmerTests.hush(seconds: 0.4) + SilenceTrimmerTests.tone(seconds: 1.2) + SilenceTrimmerTests.hush(seconds: 0.4)
}
