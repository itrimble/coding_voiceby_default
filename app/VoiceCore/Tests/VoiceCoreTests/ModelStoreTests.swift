import Testing
import Foundation
@testable import VoiceCore

@Suite("Model store")
struct ModelStoreTests {
    let encoder = bytes(400, seed: 1)
    let decoder = bytes(300, seed: 2)
    let vocab = Data(#"{"0":"a"}"#.utf8)          // small, so not LFS
    let otherPrecision = bytes(9_000, seed: 3)    // in the repo, but not in this variant

    func entry(include: [String]? = nil) -> ModelEntry {
        ModelEntry(id: "tiny", name: "Tiny", engine: "fake", repo: "acme/tiny-coreml",
                   include: include ?? ["Encoder.mlmodelc/**", "Decoder.mlmodelc/**", "vocab.json"],
                   license: "MIT", languages: ["en"])
    }

    func hub(sha: String = "rev1", gated: Bool = false) -> FakeHub {
        let hub = FakeHub()
        hub.set("acme/tiny-coreml", .init(sha: sha, gated: gated, files: [
            "Encoder.mlmodelc/weights/weight.bin": encoder,
            "Decoder.mlmodelc/weights/weight.bin": decoder,
            "vocab.json": vocab,
            "EncoderInt4.mlmodelc/weights/weight.bin": otherPrecision,
        ]))
        return hub
    }

    func store(_ hub: FakeHub, root: URL, cap: Int64 = 4_000_000_000, floor: Int64 = 0, free: Int64 = 1 << 40) -> ModelStore {
        ModelStore(root: root, client: HFClient(transport: hub), limits: .init(maxModelBytes: cap, minFreeBytesAfter: floor),
                   freeSpace: { _ in free })
    }

    @Test func plansOnlyTheFilesTheVariantLoads() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let plan = try await store(hub(), root: root).plan(entry())
        #expect(plan.files.map(\.path) == ["Decoder.mlmodelc/weights/weight.bin", "Encoder.mlmodelc/weights/weight.bin", "vocab.json"])
        #expect(plan.totalBytes == Int64(encoder.count + decoder.count + vocab.count))
        #expect(plan.revision == "rev1")
    }

    @Test func installsAndVerifiesEveryFile() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root)
        let model = try await s.install(entry())
        #expect(model.revision == "rev1")
        #expect(FileManager.default.contents(atPath: model.directory.appendingPathComponent("vocab.json").path) == vocab)
        #expect(FileManager.default.fileExists(atPath: model.directory.appendingPathComponent("Encoder.mlmodelc/weights/weight.bin").path))
        #expect(!FileManager.default.fileExists(atPath: model.directory.appendingPathComponent("EncoderInt4.mlmodelc").path))
        #expect(h.downloads.count == 3)  // never touched the 9 KB file we did not ask for
        #expect(await s.installed().map(\.id) == ["tiny"])
        #expect(await s.bytesOnDisk() == Int64(encoder.count + decoder.count + vocab.count))
    }

    @Test func refusesAModelOverTheCapBeforeDownloading() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root, cap: 500)
        await #expect(throws: ModelError.overCap(bytes: 709, cap: 500)) { try await s.install(entry()) }
        #expect(h.downloads.isEmpty)
        #expect(await s.installed().isEmpty)
    }

    @Test func theCapAppliesToTheVariantNotTheWholeRepo() async throws {
        // The repo holds 9 KB of other precisions; a 1 KB cap still admits the 709-byte variant.
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        _ = try await store(hub(), root: root, cap: 1_000).install(entry())
    }

    @Test func refusesWhenTheDiskWouldBeTooFull() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root, floor: 5_000, free: 5_300)  // 5300 - 709 < 5000
        await #expect(throws: ModelError.notEnoughDisk(needed: 709, free: 5_300, floor: 5_000)) { try await s.install(entry()) }
        #expect(h.downloads.isEmpty)
    }

    @Test func aCorruptDownloadIsRejectedAndNotInstalled() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        var repo = h.repo("acme/tiny-coreml")!
        repo.corrupt = ["Encoder.mlmodelc/weights/weight.bin"]
        h.set("acme/tiny-coreml", repo)
        let s = store(h, root: root)
        await #expect(throws: ModelError.checksum("Encoder.mlmodelc/weights/weight.bin")) { try await s.install(entry()) }
        #expect(await s.installed().isEmpty)
    }

    @Test func missingPatternMeansNotInstallable() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let s = store(hub(), root: root)
        await #expect(throws: ModelError.noMatchingFiles("acme/tiny-coreml (Joint.mlmodelc/**)")) {
            try await s.plan(entry(include: ["Encoder.mlmodelc/**", "Joint.mlmodelc/**"]))
        }
    }

    @Test func gatedReposAreRefusedPlainly() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let s = store(hub(gated: true), root: root)
        await #expect(throws: HFError.gated("acme/tiny-coreml")) { try await s.plan(entry()) }
    }

    @Test func systemModelsHaveNothingToInstall() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let apple = ModelCatalog.entry(id: "apple-speech")!
        await #expect(throws: ModelError.systemModel) { try await store(hub(), root: root).plan(apple) }
    }

    @Test func updateCheckIgnoresChangesToOtherVariants() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root)
        #expect(try await s.checkForUpdate(entry()) == .notInstalled)
        try await s.install(entry())
        #expect(try await s.checkForUpdate(entry()) == .upToDate)

        // The repo moves to a new commit, but only a file this variant does not use changed.
        var repo = h.repo("acme/tiny-coreml")!
        repo.sha = "rev2"; repo.files["EncoderInt4.mlmodelc/weights/weight.bin"] = bytes(9_500, seed: 9)
        h.set("acme/tiny-coreml", repo)
        #expect(try await s.checkForUpdate(entry()) == .upToDate)
    }

    @Test func updateCheckSeesAChangedFileAndInstallReplacesInPlace() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root)
        try await s.install(entry())

        var repo = h.repo("acme/tiny-coreml")!
        repo.sha = "rev2"; repo.files["Encoder.mlmodelc/weights/weight.bin"] = bytes(450, seed: 7)
        h.set("acme/tiny-coreml", repo)
        #expect(try await s.checkForUpdate(entry()) == .available(newBytes: Int64(450 + decoder.count + vocab.count), revision: "rev2"))

        let updated = try await s.install(entry())
        #expect(updated.revision == "rev2")
        #expect(FileManager.default.contents(atPath: updated.directory.appendingPathComponent("Encoder.mlmodelc/weights/weight.bin").path) == bytes(450, seed: 7))
        #expect(try await s.checkForUpdate(entry()) == .upToDate)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(leftovers == ["tiny"])  // no .old or .partial folders left behind
    }

    @Test func aFailedUpdateKeepsTheWorkingModel() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root)
        try await s.install(entry())

        var repo = h.repo("acme/tiny-coreml")!
        repo.sha = "rev2"; repo.files["Decoder.mlmodelc/weights/weight.bin"] = bytes(320, seed: 8)
        repo.corrupt = ["Decoder.mlmodelc/weights/weight.bin"]
        h.set("acme/tiny-coreml", repo)
        await #expect(throws: ModelError.self) { try await s.install(entry()) }

        let still = try #require(await s.installed(id: "tiny"))
        #expect(still.revision == "rev1")
        #expect(FileManager.default.contents(atPath: still.directory.appendingPathComponent("Decoder.mlmodelc/weights/weight.bin").path) == decoder)
    }

    @Test func anInterruptedInstallResumesWithoutRedownloadingFinishedFiles() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        // Leave a finished file behind in the staging folder, as an interrupted run would.
        let staging = root.appendingPathComponent("tiny.partial/Encoder.mlmodelc/weights", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try encoder.write(to: staging.appendingPathComponent("weight.bin"))

        _ = try await store(h, root: root).install(entry())
        #expect(!h.downloads.contains("Encoder.mlmodelc/weights/weight.bin"))
        #expect(h.downloads.count == 2)
    }

    @Test func removeDeletesTheModel() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let s = store(hub(), root: root)
        try await s.install(entry())
        try await s.remove(id: "tiny")
        #expect(await s.installed().isEmpty)
    }

    @Test func progressReachesTheTotal() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let seen = LockedBox<InstallProgress?>(nil)
        _ = try await store(hub(), root: root).install(entry()) { seen.set($0) }
        let last = try #require(seen.get())
        #expect(last.bytesDone == last.bytesTotal)
        #expect(last.fraction == 1)
    }

    // MARK: - A custom repo is untrusted input

    @Test(arguments: ["../../escape.bin", "a/../../escape.bin", "/etc/passwd", "a\\b.bin", "a//b.bin", "./x.bin", "manifest.json", "Manifest.JSON"])
    func hostilePathsInARepoAreRefusedBeforeAnythingIsDownloaded(path: String) async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let hub = FakeHub()
        hub.set("evil/model", .init(sha: "r1", files: [path: bytes(300), "ok.json": Data("{}".utf8)]))
        let s = ModelStore(root: root.appendingPathComponent("Models"), client: HFClient(transport: hub),
                           limits: .init(maxModelBytes: 4_000_000_000, minFreeBytesAfter: 0), freeSpace: { _ in 1 << 40 })
        let e = ModelEntry(id: "evil", name: "Evil", engine: "fake", repo: "evil/model", include: [], license: "MIT", languages: ["en"])
        await #expect(throws: ModelError.unsafePath(path)) { try await s.install(e) }
        #expect(hub.downloads.isEmpty)
        // Nothing was written next to, or above, the models folder.
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("escape.bin").path))
        #expect(!FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("escape.bin").path))
    }

    @Test(arguments: ["../x", "a/b", "", ".hidden", "x y", "x\0y", String(repeating: "a", count: 81), "é"])
    func unsafeModelIDsAreRefused(id: String) async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        let s = store(hub(), root: root)
        var e = entry(); e.id = id
        await #expect(throws: ModelError.badID(id)) { try await s.plan(e) }
        #expect(await s.installed(id: id) == nil)
        await #expect(throws: ModelError.badID(id)) { try await s.remove(id: id) }
    }

    @Test func ordinaryModelIDsAreAccepted() {
        for id in ["parakeet-ultra", "qwen3_asr.0.6b", "A1", "x"] { #expect(ModelPathSafety.isSafeID(id), "\(id)") }
    }

    @Test func aSubfolderThatEscapesIsRefused() async throws {
        let root = tempDir(); defer { try? FileManager.default.removeItem(at: root) }
        var e = entry(); e.loadSubpath = "../outside"
        await #expect(throws: ModelError.unsafePath("../outside")) { try await store(hub(), root: root).plan(e) }
    }

    @Test func aSymlinkInsideTheStagingFolderCannotRedirectAWrite() throws {
        let base = tempDir(); defer { try? FileManager.default.removeItem(at: base) }
        let staging = base.appendingPathComponent("staging"), outside = base.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: staging.appendingPathComponent("link"), withDestinationURL: outside)
        #expect(!ModelPathSafety.isInside(staging.appendingPathComponent("link/file.bin"), root: staging))
        #expect(ModelPathSafety.isInside(staging.appendingPathComponent("a/b/file.bin"), root: staging))
        #expect(!ModelPathSafety.isInside(staging.appendingPathComponent("../outside/file.bin"), root: staging))
    }

    @Test func catalogueEntriesAreWellFormed() {
        let ids = ModelCatalog.builtIn.map(\.id)
        #expect(Set(ids).count == ids.count)
        for e in ModelCatalog.builtIn where !e.isSystem {
            #expect(!e.include.isEmpty, "\(e.id) must list the files it loads, or the whole repo would count against the cap")
            #expect(e.repo?.contains("/") == true)
        }
        #expect(ModelCatalog.entry(id: AppSettings.default.modelID) != nil)
    }

    @Test func declaredSizesMustBeNonNegativeAndCannotWrap() {
        func file(_ size: Int64) -> HFFile { HFFile(path: "f", size: size, oid: "oid") }
        #expect(throws: ModelError.size("f")) {
            try ModelStore.checkedTotal([file(-1)], cap: 100)
        }
        #expect(throws: ModelError.overCap(bytes: Int64.max, cap: 100)) {
            try ModelStore.checkedTotal([file(Int64.max), file(1)], cap: 100)
        }
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock(); private var value: T
    init(_ v: T) { value = v }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
}

@Suite("Hugging Face client")
struct HFClientTests {
    @Test func resolveURLEscapesPathsAndPinsTheRevision() {
        let c = HFClient(transport: FakeHub())
        let url = c.resolveURL(repo: "acme/tiny", revision: "abc123", path: "Encoder.mlmodelc/weights/weight.bin")
        #expect(url.absoluteString == "https://huggingface.co/acme/tiny/resolve/abc123/Encoder.mlmodelc/weights/weight.bin")
        let spaced = c.resolveURL(repo: "acme/tiny", revision: "abc", path: "a b/c.json")
        #expect(spaced.absoluteString.hasSuffix("/a%20b/c.json"))
    }

    @Test func paginationFollowsTheNextLink() {
        let url = URL(string: "https://huggingface.co/api/models/x/y/tree/main")!
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                   headerFields: ["Link": "<https://huggingface.co/api/models/x/y/tree/main?cursor=2>; rel=\"next\""])!
        #expect(HFClient.nextLink(resp) == "https://huggingface.co/api/models/x/y/tree/main?cursor=2")
    }

    @Test func paginationWillNotFollowAnotherHostOrPlainHTTP() {
        let base = URL(string: "https://huggingface.co")!
        func response(_ link: String) -> HTTPURLResponse {
            HTTPURLResponse(url: URL(string: "https://huggingface.co/api/models/x/y/tree/main")!,
                            statusCode: 200, httpVersion: nil, headerFields: ["Link": link])!
        }
        #expect(HFClient.nextURL(response("<https://evil.example/steal>; rel=\"next\""), host: base) == nil)
        #expect(HFClient.nextURL(response("<http://huggingface.co/next>; rel=\"next\""), host: base) == nil)
        #expect(HFClient.nextURL(response("<https://huggingface.co/next>; rel=\"next\""), host: base)?.path == "/next")
    }

    @Test func infoReportsTheCommit() async throws {
        let hub = FakeHub()
        hub.set("acme/tiny", .init(sha: "deadbeef", files: [:]))
        let info = try await HFClient(transport: hub).info(repo: "acme/tiny")
        #expect(info.sha == "deadbeef")
        #expect(info.gated == false)
        #expect(info.license == "cc-by-4.0")
    }

    @Test func unknownRepoIsAnHTTPError() async {
        await #expect(throws: HFError.http(404, "nope/missing")) { try await HFClient(transport: FakeHub()).info(repo: "nope/missing") }
    }
}

@Suite("Free disk space")
struct FreeSpaceTests {
    @Test func countsRealFreeSpaceNotPurgeableSpace() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let reported = ModelStore.volumeFreeBytes(dir)
        var fs = statfs()
        #expect(statfs(dir.path, &fs) == 0)
        let real = Int64(fs.f_bavail) * Int64(fs.f_bsize)
        // Within 2 GB of what the filesystem says (free space moves a little while the test runs).
        #expect(abs(reported - real) < 2_000_000_000, "reported \(reported), filesystem says \(real)")
        // And never more than the generous figure that includes purgeable space.
        let generous = try dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
        #expect(reported <= generous)
    }

    @Test func aFolderThatDoesNotExistYetUsesItsParentsVolume() {
        let missing = tempDir().appendingPathComponent("not/created/yet")
        #expect(ModelStore.volumeFreeBytes(missing) > 0)
    }
}
