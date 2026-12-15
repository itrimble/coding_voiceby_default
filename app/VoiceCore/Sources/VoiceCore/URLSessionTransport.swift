import Foundation

/// The real network. Verified against huggingface.co by hand (the unit tests use `FakeHub`
/// so they never depend on the network); see the README's verification section.
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .default) {
        let c = configuration
        c.waitsForConnectivity = true
        c.timeoutIntervalForRequest = 60          // per stalled read, not per file
        c.timeoutIntervalForResource = 6 * 3600   // a 4 GB model on a slow line still finishes
        session = URLSession(configuration: c)
    }

    /// A crash between the download and its move leaves `voiceby-dl-*` files in the temp folder.
    /// Remove only old ones, so a download in progress in another launch is never touched.
    public static func cleanStaleDownloads(olderThan: TimeInterval = 6 * 3600) {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        for file in files where file.lastPathComponent.hasPrefix("voiceby-dl-") {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  Date().timeIntervalSince(modified) > olderThan else { continue }
            try? fm.removeItem(at: file)
        }
    }

    public func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HFError.badResponse("not an HTTP response") }
        return (data, http)
    }

    public func download(_ request: URLRequest, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> (URL, HTTPURLResponse) {
        let delegate = ProgressDelegate(limit: limit, progress)
        let location: URL, response: URLResponse
        do {
            (location, response) = try await session.download(for: request, delegate: delegate)
        } catch let error as URLError where error.code == .cancelled && delegate.stoppedForSize {
            throw HFError.tooLarge(limit)
        }
        guard let http = response as? HTTPURLResponse else { throw HFError.badResponse("not an HTTP response") }
        if http.expectedContentLength > limit {
            try? FileManager.default.removeItem(at: location)
            throw HFError.tooLarge(limit)
        }
        // The system may remove `location` when we return; take ownership right away.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("voiceby-dl-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: location, to: kept)
        // The progress delegate cancels late on some transports; never hand back an oversized file.
        let size = (try? kept.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if Int64(size) > limit {
            try? FileManager.default.removeItem(at: kept)
            throw HFError.tooLarge(limit)
        }
        return (kept, http)
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let limit: Int64
        let report: @Sendable (Int64) -> Void
        private let lock = NSLock()
        private var stopped = false
        init(limit: Int64, _ report: @escaping @Sendable (Int64) -> Void) {
            self.limit = limit; self.report = report
        }
        var stoppedForSize: Bool { lock.withLock { stopped } }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesWritten > limit {
                lock.withLock { stopped = true }
                downloadTask.cancel()
                return
            }
            report(totalBytesWritten)
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}
