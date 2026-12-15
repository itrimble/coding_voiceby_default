import Foundation
import Testing
@testable import VoiceCore

extension ModelStoreTests {
    @Test func anUpdateCannotSilentlySwitchToANewerRevision() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root)
        try await s.install(entry())
        var next = try #require(h.repo("acme/tiny-coreml"))
        next.sha = "rev3"
        next.files["vocab.json"] = Data("changed".utf8)
        h.set("acme/tiny-coreml", next)
        await #expect(throws: ModelError.revisionChanged) {
            try await s.install(entry(), expectedRevision: "rev2")
        }
        #expect(await s.installed(id: "tiny")?.revision == "rev1")
        #expect(h.downloads.count == 3)
    }

    @Test func cancellationAtTheSwapKeepsTheInstalledCopy() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let h = hub()
        let s = store(h, root: root)
        try await s.install(entry())
        var next = try #require(h.repo("acme/tiny-coreml"))
        next.sha = "rev2"
        next.files["vocab.json"] = Data("new".utf8)
        h.set("acme/tiny-coreml", next)
        await #expect(throws: CancellationError.self) {
            try await s.install(entry(), expectedRevision: "rev2", beforeCommit: {
                await #expect(throws: ModelError.busy) { try await s.remove(id: "tiny") }
                await #expect(throws: ModelError.busy) { try await s.install(entry()) }
                throw CancellationError()
            })
        }
        #expect(await s.installed(id: "tiny")?.revision == "rev1")
        let updated = try await s.install(entry(), expectedRevision: "rev2")
        #expect(updated.revision == "rev2")
        #expect(h.downloads.count == 6)
    }

    @Test func aRetryDoesNotPublishFilesFromAnotherRevision() async throws {
        let root = tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let partial = root.appendingPathComponent("tiny.partial/Encoder.mlmodelc")
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try encoder.write(to: partial.appendingPathComponent("obsolete.bin"))
        let installed = try await store(hub(), root: root).install(entry())
        let stale = installed.directory.appendingPathComponent("Encoder.mlmodelc/obsolete.bin")
        #expect(!FileManager.default.fileExists(atPath: stale.path))
    }
}

extension EngineHostTests {
    @Test func changingTheSpeechLanguageReloadsAnAlreadyLoadedModel() async throws {
        let probes = Probes()
        let h = host(probes)
        await h.select(entry("a"), language: "en")
        _ = try await h.transcribe([0])
        await h.select(entry("a"), language: "fr")
        _ = try await h.transcribe([0])
        #expect(probes.all.count == 2)
    }

    @Test func updatingAnActiveModelWaitsForTheCurrentUtterance() async throws {
        let probes = Probes()
        let h = host(probes)
        await h.select(entry("a"), language: nil)
        _ = try await h.transcribe([0])
        await probes.all[0].hold()
        let running = Task { try await h.transcribe([0]) }
        try await Task.sleep(for: .milliseconds(50))
        await h.unload()
        #expect(await probes.all[0].unloads == 0)
        await probes.all[0].release()
        #expect(try await running.value.text == "a")
        #expect(await probes.all[0].unloads == 1)
        _ = try await h.transcribe([0])
        #expect(probes.all.count == 2)
    }
}
