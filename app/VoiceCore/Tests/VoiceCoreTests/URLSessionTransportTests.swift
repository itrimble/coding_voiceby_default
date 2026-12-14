import Foundation
import Testing
@testable import VoiceCore

/// Serves canned responses through a real URLSession, so the transport's own code (status
/// handling, moving the finished download, progress) is exercised without touching the network.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, [String: String], Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler, let url = request.url else { return }
        let (status, headers, body) = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Two chunks, so progress has something to report.
        let half = body.count / 2
        client?.urlProtocol(self, didLoad: body.prefix(half))
        client?.urlProtocol(self, didLoad: body.suffix(from: body.startIndex + half))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock(); private var items: [Int64] = []
    func add(_ v: Int64) { lock.withLock { items.append(v) } }
    func values() -> [Int64] { lock.withLock { items } }
}

@Suite("URLSessionTransport", .serialized)
struct URLSessionTransportTests {
    func transport() -> URLSessionTransport {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSessionTransport(configuration: config)
    }

    @Test func fetchReturnsBodyAndStatus() async throws {
        StubProtocol.handler = { _ in (200, ["X-Test": "yes"], Data("hello".utf8)) }
        let (data, response) = try await transport().fetch(URLRequest(url: URL(string: "https://example.test/a")!))
        #expect(String(decoding: data, as: UTF8.self) == "hello")
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "X-Test") == "yes")
    }

    @Test func fetchReportsAnErrorStatusInsteadOfThrowing() async throws {
        // The store decides what a 404 or 401 means; the transport just passes it up.
        StubProtocol.handler = { _ in (404, [:], Data()) }
        let (_, response) = try await transport().fetch(URLRequest(url: URL(string: "https://example.test/missing")!))
        #expect(response.statusCode == 404)
    }

    @Test func downloadHandsOverAFileTheCallerOwns() async throws {
        let body = Data((0..<4096).map { UInt8($0 % 251) })
        StubProtocol.handler = { _ in (200, [:], body) }
        let seen = ProgressLog()
        let (file, response) = try await transport().download(URLRequest(url: URL(string: "https://example.test/f.bin")!), limit: 1 << 30) { total in
            seen.add(total)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(response.statusCode == 200)
        #expect(try Data(contentsOf: file) == body)
        // Progress is cumulative and never goes backwards.
        let counts = seen.values()
        #expect(counts == counts.sorted())
    }

    @Test func downloadFilesAreMovedOutOfTheSystemTempBeforeReturn() async throws {
        StubProtocol.handler = { _ in (200, [:], Data("x".utf8)) }
        let (file, _) = try await transport().download(URLRequest(url: URL(string: "https://example.test/g")!), limit: 1 << 30) { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(file.lastPathComponent.hasPrefix("voiceby-dl-"))
    }

    @Test func downloadStopsWhenTheServerSendsMoreThanDeclared() async throws {
        StubProtocol.handler = { _ in (200, [:], Data(repeating: 7, count: 4096)) }
        await #expect(throws: HFError.tooLarge(1_000)) {
            _ = try await transport().download(URLRequest(url: URL(string: "https://example.test/too-big")!),
                                              limit: 1_000) { _ in }
        }
    }
}
