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

    public func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HFError.badResponse("not an HTTP response") }
        return (data, http)
    }

    public func download(_ request: URLRequest, progress: @escaping @Sendable (Int64) -> Void) async throws -> (URL, HTTPURLResponse) {
        let delegate = ProgressDelegate(progress)
        let (location, response) = try await session.download(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw HFError.badResponse("not an HTTP response") }
        // The system may remove `location` when we return; take ownership right away.
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("voiceby-dl-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: location, to: kept)
        return (kept, http)
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let report: @Sendable (Int64) -> Void
        init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            report(totalBytesWritten)
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}
