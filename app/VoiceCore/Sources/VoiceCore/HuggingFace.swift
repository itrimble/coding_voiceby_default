import Foundation

/// One file in a Hugging Face repo, as the tree API reports it.
public struct HFFile: Codable, Equatable, Hashable, Sendable {
    public let path: String
    public let size: Int64
    /// Git blob id (SHA-1). The only checksum small, non-LFS files have.
    public let oid: String
    /// SHA-256 of the content for LFS files (every large model file).
    public let lfsSHA256: String?

    public init(path: String, size: Int64, oid: String, lfsSHA256: String? = nil) {
        self.path = path; self.size = size; self.oid = oid; self.lfsSHA256 = lfsSHA256
    }
}

public struct HFRepoInfo: Equatable, Sendable {
    public let id: String
    /// Commit hash of the default branch right now. Installs pin to this, so a repo that
    /// changes mid-download cannot give us half of one version and half of another.
    public let sha: String
    public let gated: Bool
    public let license: String?
    public let lastModified: String?
    public let downloads: Int?
    public let pipelineTag: String?
}

public enum HFError: Error, Equatable, LocalizedError, Sendable {
    case http(Int, String)
    case badResponse(String)
    case gated(String)
    case tooLarge(Int64)

    public var errorDescription: String? {
        switch self {
        case .http(let code, let what): return "Hugging Face answered \(code) for \(what)."
        case .badResponse(let what): return "Unexpected answer from Hugging Face: \(what)."
        case .gated(let repo): return "\(repo) needs a Hugging Face login and licence acceptance; not supported yet."
        case .tooLarge(let limit): return "A download was larger than the expected \(limit) bytes, so it was stopped."
        }
    }
}

/// The two network operations the app needs, behind a protocol so tests never touch the network.
public protocol HTTPTransport: Sendable {
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Download to a temporary file and return it; the caller must move it. `progress` gets
    /// the cumulative byte count. The transfer is cancelled once it passes `limit`, which comes
    /// from the Hub tree: a server that understates a file's size cannot fill the disk.
    func download(_ request: URLRequest, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> (URL, HTTPURLResponse)
}

public struct HFClient: Sendable {
    public let transport: HTTPTransport
    public let host: URL

    public init(transport: HTTPTransport, host: URL = URL(string: "https://huggingface.co")!) {
        self.transport = transport; self.host = host
    }

    private func request(_ path: String, query: [URLQueryItem] = []) -> URLRequest {
        var comps = URLComponents(url: host, resolvingAgainstBaseURL: false)!
        comps.percentEncodedPath = path
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.setValue("VoiceByDefault/0.1", forHTTPHeaderField: "User-Agent")
        return req
    }

    private static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    public func info(repo: String) async throws -> HFRepoInfo {
        let (data, resp) = try await transport.fetch(request("/api/models/\(repo)"))
        guard resp.statusCode == 200 else { throw HFError.http(resp.statusCode, repo) }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sha = obj["sha"] as? String else { throw HFError.badResponse("no commit hash for \(repo)") }
        let gatedValue = obj["gated"]
        let gated = (gatedValue as? Bool) == true || (gatedValue as? String).map { $0 != "false" } == true
        let card = obj["cardData"] as? [String: Any]
        return HFRepoInfo(id: repo, sha: sha, gated: gated,
                          license: card?["license"] as? String,
                          lastModified: obj["lastModified"] as? String,
                          downloads: obj["downloads"] as? Int,
                          pipelineTag: obj["pipeline_tag"] as? String)
    }

    /// Every file under `repo` at `revision`, folders flattened away.
    public func files(repo: String, revision: String) async throws -> [HFFile] {
        var req = request("/api/models/\(repo)/tree/\(Self.escape(revision))", query: [URLQueryItem(name: "recursive", value: "true")])
        var all: [HFFile] = []
        for _ in 0..<50 {  // pagination guard; the biggest repos here are far below one page
            let (data, resp) = try await transport.fetch(req)
            guard resp.statusCode == 200 else { throw HFError.http(resp.statusCode, "\(repo)@\(revision)") }
            guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw HFError.badResponse("tree of \(repo)")
            }
            for row in rows where (row["type"] as? String) == "file" {
                guard let path = row["path"] as? String, let oid = row["oid"] as? String else { continue }
                let size = (row["size"] as? NSNumber)?.int64Value ?? 0
                let lfs = (row["lfs"] as? [String: Any])?["oid"] as? String
                all.append(HFFile(path: path, size: size, oid: oid, lfsSHA256: lfs))
            }
            guard let url = Self.nextURL(resp, host: host) else { break }
            req = URLRequest(url: url)
            req.setValue("VoiceByDefault/0.1", forHTTPHeaderField: "User-Agent")
        }
        return all
    }

    public func resolveURL(repo: String, revision: String, path: String) -> URL {
        var comps = URLComponents(url: host, resolvingAgainstBaseURL: false)!
        comps.percentEncodedPath = "/\(repo)/resolve/\(Self.escape(revision))/\(path.split(separator: "/").map { Self.escape(String($0)) }.joined(separator: "/"))"
        return comps.url!
    }

    public struct SearchHit: Equatable, Sendable {
        public let id: String
        public let downloads: Int
        public let likes: Int
        public let pipelineTag: String?
        public let tags: [String]
    }

    /// Search the Hub for speech-to-text or text-to-speech repos, most downloaded first.
    public func search(_ text: String, pipelineTag: String, limit: Int = 20) async throws -> [SearchHit] {
        let req = request("/api/models", query: [
            URLQueryItem(name: "search", value: text), URLQueryItem(name: "pipeline_tag", value: pipelineTag),
            URLQueryItem(name: "sort", value: "downloads"), URLQueryItem(name: "limit", value: String(limit)),
        ])
        let (data, resp) = try await transport.fetch(req)
        guard resp.statusCode == 200 else { throw HFError.http(resp.statusCode, "search") }
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw HFError.badResponse("search results")
        }
        return rows.compactMap { row in
            guard let id = row["id"] as? String else { return nil }
            return SearchHit(id: id, downloads: row["downloads"] as? Int ?? 0, likes: row["likes"] as? Int ?? 0,
                             pipelineTag: row["pipeline_tag"] as? String, tags: row["tags"] as? [String] ?? [])
        }
    }

    static func nextLink(_ resp: HTTPURLResponse) -> String? {
        guard let link = resp.value(forHTTPHeaderField: "Link") else { return nil }
        for part in link.split(separator: ",") where part.contains("rel=\"next\"") {
            if let open = part.firstIndex(of: "<"), let close = part.firstIndex(of: ">"), open < close {
                return String(part[part.index(after: open)..<close])
            }
        }
        return nil
    }

    /// The tree API's `Link` header is server-controlled. Only follow it back to the Hub over
    /// HTTPS; otherwise a compromised or spoofed page could point the client at another host.
    static func nextURL(_ resp: HTTPURLResponse, host: URL) -> URL? {
        guard let next = nextLink(resp), let url = URL(string: next),
              url.scheme == "https", url.host == host.host else { return nil }
        return url
    }
}
