import Foundation
import CryptoKit

/// What an install would download, worked out before a single byte moves.
public struct ModelPlan: Equatable, Sendable {
    public let entry: ModelEntry
    public let revision: String
    public let files: [HFFile]
    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

public struct InstalledModel: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var repo: String
    public var revision: String
    public var files: [HFFile]
    public var installedAt: Date
    public var loadSubpath: String?
    /// Set by the store when it reads the manifest; not part of the file.
    public var directory: URL = URL(fileURLWithPath: "/")

    public var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
    /// The folder to hand to the engine.
    public var loadDirectory: URL {
        loadSubpath.map { directory.appendingPathComponent($0, isDirectory: true) } ?? directory
    }

    enum CodingKeys: String, CodingKey { case id, repo, revision, files, installedAt, loadSubpath }
}

public enum ModelError: Error, Equatable, LocalizedError, Sendable {
    case overCap(bytes: Int64, cap: Int64)
    case notEnoughDisk(needed: Int64, free: Int64, floor: Int64)
    case noMatchingFiles(String)
    case systemModel
    case busy
    case revisionChanged
    case checksum(String)
    case size(String)
    case http(Int, String)
    case unsafePath(String)
    case badID(String)

    public var errorDescription: String? {
        switch self {
        case .unsafePath(let p): return "Refusing a file path that could escape the model folder: \(p)."
        case .badID(let id): return "\"\(id)\" is not a valid model id (letters, digits, dots, dashes and underscores only)."
        case .overCap(let b, let c): return "This model needs \(Self.gb(b)) GB; the limit is \(Self.gb(c)) GB."
        case .notEnoughDisk(let n, let f, let floor):
            return "Not enough disk space: it needs \(Self.gb(n)) GB and only \(Self.gb(f)) GB is free (keeping \(Self.gb(floor)) GB spare)."
        case .noMatchingFiles(let repo): return "None of the expected files were found in \(repo)."
        case .busy: return "Another model operation is in progress."
        case .revisionChanged: return "The model has changed since your last check. Check again before updating."
        case .systemModel: return "This model is part of macOS; there is nothing to install."
        case .checksum(let p): return "Checksum mismatch for \(p); the download was discarded."
        case .size(let p): return "Wrong size for \(p); the download was discarded."
        case .http(let c, let p): return "Download of \(p) failed with HTTP \(c)."
        }
    }
    static func gb(_ b: Int64) -> String { String(format: "%.2f", Double(b) / 1_000_000_000) }
}

/// Everything that reaches the filesystem from outside (a model id, a path in a Hub repo, a
/// sub-folder name) is checked here first. A custom repo is untrusted input.
public enum ModelPathSafety {
    /// Files the store writes itself; a repo must not be able to overwrite them.
    static let reserved: Set<String> = ["manifest.json"]

    /// A relative path of plain components: no "..", no ".", no empty parts, no backslashes,
    /// no control characters, not absolute.
    public static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    public static func isReserved(_ path: String) -> Bool { reserved.contains(path.lowercased()) }

    /// ASCII letters, digits, dot, dash, underscore; starts with a letter or digit; no "..".
    public static func isSafeID(_ id: String) -> Bool {
        !id.contains("..") && id.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$", options: .regularExpression) != nil
    }

    /// True when `url` is inside `root` once `..` and symlinks are resolved.
    public static func isInside(_ url: URL, root: URL) -> Bool {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let target = url.standardizedFileURL.path
        let resolvedTarget = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
        return (target.hasPrefix(base + "/") || target == base) && (resolvedTarget.hasPrefix(base + "/") || resolvedTarget == base)
    }
}

public struct InstallProgress: Equatable, Sendable {
    public var bytesDone: Int64
    public var bytesTotal: Int64
    public var currentFile: String
    public init(bytesDone: Int64, bytesTotal: Int64, currentFile: String) {
        self.bytesDone = bytesDone; self.bytesTotal = bytesTotal; self.currentFile = currentFile
    }
    public var fraction: Double { bytesTotal > 0 ? Double(bytesDone) / Double(bytesTotal) : 0 }
}

public enum UpdateStatus: Equatable, Sendable {
    case notInstalled
    case upToDate
    case available(newBytes: Int64, revision: String)
}

/// Owns the folder of downloaded models. One place for sizes, one place for what is installed,
/// so the cap, the swap and the update check never disagree.
public actor ModelStore {
    public struct Limits: Equatable, Sendable {
        /// 4 GB, in the decimal gigabytes the Hub shows.
        public var maxModelBytes: Int64 = 4_000_000_000
        /// Free space that must remain after the download. The Mac this was built on runs at 98% full.
        public var minFreeBytesAfter: Int64 = 5_000_000_000
        public init() {}
        public init(maxModelBytes: Int64, minFreeBytesAfter: Int64) {
            self.maxModelBytes = maxModelBytes; self.minFreeBytesAfter = minFreeBytesAfter
        }
    }

    public let root: URL
    private let client: HFClient
    private let limits: Limits
    private let freeSpace: @Sendable (URL) -> Int64
    private let fm = FileManager.default
    // Awaiting a download releases the actor. Only one transfer can reserve disk space at a time.
    private var installingID: String?

    public init(root: URL, client: HFClient, limits: Limits = Limits(),
                freeSpace: @escaping @Sendable (URL) -> Int64 = ModelStore.volumeFreeBytes) {
        self.root = root; self.client = client; self.limits = limits; self.freeSpace = freeSpace
    }

    public static let volumeFreeBytes: @Sendable (URL) -> Int64 = { url in
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe.deleteLastPathComponent()
        }
        // Actual free space. "Available for important usage" also counts purgeable caches macOS
        // might clear later, which on a nearly full disk overstates the room by tens of GB.
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    // MARK: - Reading

    public func installed() -> [InstalledModel] {
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir in
            guard !dir.lastPathComponent.hasSuffix(".partial"), !dir.lastPathComponent.hasSuffix(".old") else { return nil }
            return read(dir)
        }.sorted { $0.id < $1.id }
    }

    public func installed(id: String) -> InstalledModel? {
        guard ModelPathSafety.isSafeID(id) else { return nil }
        return read(directory(for: id))
    }

    public func bytesOnDisk() -> Int64 { installed().reduce(0) { $0 + $1.bytes } }

    /// Callers must have checked the id with `ModelPathSafety.isSafeID` first.
    private func directory(for id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    private func read(_ dir: URL) -> InstalledModel? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              var model = try? JSONDecoder.iso.decode(InstalledModel.self, from: data) else { return nil }
        model.directory = dir
        return model
    }

    // MARK: - Planning

    public func plan(_ entry: ModelEntry) async throws -> ModelPlan {
        guard let repo = entry.repo else { throw ModelError.systemModel }
        guard ModelPathSafety.isSafeID(entry.id) else { throw ModelError.badID(entry.id) }
        if let sub = entry.loadSubpath, !ModelPathSafety.isSafeRelativePath(sub) { throw ModelError.unsafePath(sub) }
        let info = try await client.info(repo: repo)
        if info.gated { throw HFError.gated(repo) }
        let all = try await client.files(repo: repo, revision: info.sha)
        let globs = entry.include.map(Glob.init)
        let chosen = globs.isEmpty ? all : all.filter { Glob.anyMatches(globs, $0.path) }
        guard !chosen.isEmpty else { throw ModelError.noMatchingFiles(repo) }
        // The tree comes from a server we do not control. Refuse the whole install, rather than
        // skip the file, if anything it would write is not a plain relative path.
        var destinations = Set<String>()
        for file in chosen where !ModelPathSafety.isSafeRelativePath(file.path)
            || ModelPathSafety.isReserved(file.path) || !destinations.insert(file.path.lowercased()).inserted {
            throw ModelError.unsafePath(file.path)
        }
        // Every pattern must match something, or the model would load half-installed.
        for g in globs where !chosen.contains(where: { g.matches($0.path) }) {
            throw ModelError.noMatchingFiles("\(repo) (\(g.pattern))")
        }
        // Sizes come from the server. Reject a negative one and refuse to let the sum wrap before
        // it is compared with the cap.
        _ = try Self.checkedTotal(chosen, cap: limits.maxModelBytes)
        let plan = ModelPlan(entry: entry, revision: info.sha, files: chosen.sorted { $0.path < $1.path })
        return plan
    }

    static func checkedTotal(_ files: [HFFile], cap: Int64) throws -> Int64 {
        var total: Int64 = 0
        for file in files {
            guard file.size >= 0 else { throw ModelError.size(file.path) }
            let (sum, overflow) = total.addingReportingOverflow(file.size)
            guard !overflow else { throw ModelError.overCap(bytes: Int64.max, cap: cap) }
            total = sum
        }
        guard total <= cap else { throw ModelError.overCap(bytes: total, cap: cap) }
        return total
    }

    public func checkForUpdate(_ entry: ModelEntry) async throws -> UpdateStatus {
        guard let current = installed(id: entry.id) else { return .notInstalled }
        let latest = try await plan(entry)
        // Compare the files this variant uses, not the repo's commit: other variants in the same
        // repo change all the time and would otherwise flag a false update.
        let same = Set(latest.files) == Set(current.files)
        return same ? .upToDate : .available(newBytes: latest.totalBytes, revision: latest.revision)
    }

    // MARK: - Installing

    @discardableResult
    public func install(_ entry: ModelEntry, expectedRevision: String? = nil,
                        progress: @escaping @Sendable (InstallProgress) -> Void = { _ in },
                        beforeCommit: @Sendable () async throws -> Void = {}) async throws -> InstalledModel {
        guard installingID == nil else { throw ModelError.busy }
        installingID = entry.id
        defer { installingID = nil }
        try Task.checkCancellation()
        let plan = try await plan(entry)
        if let expectedRevision, plan.revision != expectedRevision { throw ModelError.revisionChanged }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let free = freeSpace(root)
        if free - plan.totalBytes < limits.minFreeBytesAfter {
            throw ModelError.notEnoughDisk(needed: plan.totalBytes, free: free, floor: limits.minFreeBytesAfter)
        }

        let staging = root.appendingPathComponent(entry.id + ".partial", isDirectory: true)
        try prepare(staging, allowing: plan.files)

        let total = plan.totalBytes
        var done: Int64 = 0
        for file in plan.files {
            try Task.checkCancellation()
            let dest = staging.appendingPathComponent(file.path)
            // Second line of defence behind `plan`: never write outside the staging folder.
            guard ModelPathSafety.isInside(dest, root: staging) else { throw ModelError.unsafePath(file.path) }
            if fm.fileExists(atPath: dest.path), (try? Self.verify(dest, against: file)) != nil {
                done += file.size  // finished on an earlier attempt
                progress(InstallProgress(bytesDone: done, bytesTotal: total, currentFile: file.path))
                continue
            }
            try? fm.removeItem(at: dest)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)

            var req = URLRequest(url: client.resolveURL(repo: plan.entry.repo!, revision: plan.revision, path: file.path))
            req.setValue("VoiceByDefault/0.1", forHTTPHeaderField: "User-Agent")
            let base = done
            let (tmp, resp) = try await client.transport.download(req, limit: file.size) { got in
                progress(InstallProgress(bytesDone: base + got, bytesTotal: total, currentFile: file.path))
            }
            defer { try? fm.removeItem(at: tmp) }
            guard (200..<300).contains(resp.statusCode) else { throw ModelError.http(resp.statusCode, file.path) }
            try fm.moveItem(at: tmp, to: dest)
            do { try Self.verify(dest, against: file) } catch {
                try? fm.removeItem(at: dest)  // never keep a file that failed its check
                throw error
            }
            done += file.size
            progress(InstallProgress(bytesDone: done, bytesTotal: total, currentFile: file.path))
        }

        try Task.checkCancellation()
        try await beforeCommit()
        try Task.checkCancellation()
        let model = InstalledModel(id: entry.id, repo: plan.entry.repo!, revision: plan.revision, files: plan.files,
                                   installedAt: Date(), loadSubpath: entry.loadSubpath)
        try JSONEncoder.iso.encode(model).write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)

        // Swap in last, so a failed update never costs the model that already works.
        let final = directory(for: entry.id)
        let old = root.appendingPathComponent(entry.id + ".old", isDirectory: true)
        try? fm.removeItem(at: old)
        if fm.fileExists(atPath: final.path) { try fm.moveItem(at: final, to: old) }
        do { try fm.moveItem(at: staging, to: final) } catch {
            if fm.fileExists(atPath: old.path) { try? fm.moveItem(at: old, to: final) }
            throw error
        }
        try? fm.removeItem(at: old)
        var result = model
        result.directory = final
        return result
    }

    /// A previous transfer may have used a different revision. Keep only expected regular
    /// files in staging. The install loop rechecks each file before reusing it.
    private func prepare(_ staging: URL, allowing files: [HFFile]) throws {
        let wanted = Set(files.map(\.path))
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        guard (try? staging.resourceValues(forKeys: keys).isSymbolicLink) != true else {
            throw ModelError.unsafePath(staging.lastPathComponent)
        }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        func clean(_ folder: URL, prefix: String) throws {
            for url in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
                let path = prefix + url.lastPathComponent
                let values = try url.resourceValues(forKeys: keys)
                if values.isSymbolicLink != true {
                    if values.isRegularFile == true, wanted.contains(path) { continue }
                    if values.isDirectory == true, wanted.contains(where: { $0.hasPrefix(path + "/") }) {
                        try clean(url, prefix: path + "/")
                        continue
                    }
                }
                try fm.removeItem(at: url)
            }
        }
        try clean(staging, prefix: "")
    }

    public func remove(id: String) throws {
        guard installingID != id else { throw ModelError.busy }
        guard ModelPathSafety.isSafeID(id) else { throw ModelError.badID(id) }
        let dir = directory(for: id)
        if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
        try? fm.removeItem(at: root.appendingPathComponent(id + ".partial"))
    }

    // MARK: - Verification

    /// Size always; SHA-256 for LFS files; git blob SHA-1 for the small ones.
    static func verify(_ url: URL, against file: HFFile) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attrs[.size] as? NSNumber)?.int64Value == file.size else { throw ModelError.size(file.path) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        if let want = file.lfsSHA256 {
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            guard hasher.finalize().hex == want else { throw ModelError.checksum(file.path) }
        } else {
            var hasher = Insecure.SHA1()
            hasher.update(data: Data("blob \(file.size)\0".utf8))
            while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            guard hasher.finalize().hex == file.oid else { throw ModelError.checksum(file.path) }
        }
    }
}

extension Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

extension JSONEncoder {
    public static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }
}
extension JSONDecoder {
    public static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
