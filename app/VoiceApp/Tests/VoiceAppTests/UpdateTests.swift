import AppKit
import CryptoKit
import Foundation
import Testing
import VoiceCore
@testable import VoiceBy

/// The provider serves a tiny revision for each file in the two published layouts.
private actor TestModelServer: HTTPTransport {
    var revision = "release1"
    var broken = false
    var requests = 0

    func advance(failV2: Bool = false) {
        revision = "release2"
        broken = failV2
    }

    private func response(_ url: URL) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        requests += 1
        if url.path.contains("/tree/") {
            let entry = try #require(ModelCatalog.builtIn.first { $0.repo.map { url.path.contains($0) } == true })
            let data = Data(revision.utf8)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let files: [[String: Any]] = entry.include.map { pattern in
                ["type": "file", "path": pattern.replacingOccurrences(of: "**", with: "weight.bin"),
                 "oid": "file", "size": data.count, "lfs": ["oid": digest]]
            }
            return try (JSONSerialization.data(withJSONObject: files), response(url))
        }
        return try (JSONSerialization.data(withJSONObject: ["sha": revision]), response(url))
    }

    func download(_ request: URLRequest, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> (URL, HTTPURLResponse) {
        let url = try #require(request.url)
        if broken && url.path.contains("v2-coreml") { throw URLError(.cannotConnectToHost) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(revision.utf8).write(to: tmp)
        progress(limit)
        return (tmp, response(url))
    }
}

@Suite("App and model updates", .serialized)
@MainActor
struct UpdateTests {
    let v2 = ModelCatalog.entry(id: "parakeet-v2-en")!
    let v3 = ModelCatalog.entry(id: "parakeet-v3")!

    private func isolated(_ test: (AppModel, TestModelServer) async throws -> Void) async rethrows {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let server = TestModelServer()
        let model = AppModel(paths: AppPaths(home: root), client: HFClient(transport: server), defaults: defaults)
        try await test(model, server)
    }

    @Test func checkAndUpdateAllKeepSelectionAndRecoverAfterOneFailure() async throws {
        try await isolated { model, server in
            try await model.store.install(v2)
            try await model.store.install(v3)
            await model.refreshModels()
            await server.advance(failV2: true)
            model.checkForUpdates()
            await model.updateCheck?.value
            #expect(model.availableUpdates.map(\.id) == [v2.id, v3.id])
            let other = AppModel(paths: model.paths, client: model.client, defaults: model.defaults)
            await other.refreshModels()
            other.restoreModelUpdates()
            #expect(other.availableUpdates.count == 2)

            model.updateAll()
            await model.transfer?.value
            #expect(!model.modelsBusy)
            #expect(model.installed[v2.id]?.revision == "release1")
            #expect(model.installed[v3.id]?.revision == "release2")
            #expect(model.modelErrors[v2.id] != nil)
            #expect(model.settings.modelID == v2.id)
            #expect(model.availableUpdates.map(\.id) == [v2.id])

            await server.advance()
            model.updateAll()
            await model.transfer?.value
            #expect(model.modelErrors.isEmpty)
            #expect(model.availableUpdates.isEmpty)
            #expect(model.installed[v2.id]?.revision == "release2")
            #expect(model.settings.modelID == v2.id)
        }
    }

    @Test func installAndUseChangesSelectionOnlyAfterVerification() async {
        await isolated { model, _ in
            #expect(!model.isUsable("apple-speech"))
            #expect(!model.isUsable(v3.id))
            model.install(v3, useAfter: true)
            #expect(model.settings.modelID == v2.id)
            await model.transfer?.value
            #expect(model.settings.modelID == v3.id)
            #expect(model.isUsable(v3.id))
            #expect(model.progress.isEmpty)
        }
    }

    @Test func modelChecksRequireOptInAndRememberTheirLastAttempt() async throws {
        try await isolated { model, server in
            try await model.store.install(v2)
            await model.refreshModels()
            let before = await server.requests
            model.checkModelsIfDue()
            #expect(!model.checkingUpdates)
            #expect(await server.requests == before)
            model.setAutomaticModelChecks(true)
            await model.updateCheck?.value
            #expect(await server.requests > before)
            #expect(model.updates[v2.id] == .upToDate)
            let again = AppModel(paths: model.paths, client: model.client, defaults: model.defaults)
            await again.refreshModels()
            #expect(again.automaticModelChecks && again.lastModelCheck != nil)
            again.checkModelsIfDue()
            #expect(!again.checkingUpdates)
        }
    }

    @Test func rawSwiftExecutablesNeverStartAReleaseUpdater() async {
        await isolated { model, _ in
            model.appUpdates.start(for: model)
            #expect(!model.appUpdates.canCheck)
            #expect(!model.appUpdates.configured)
            #expect(model.appUpdates.responds(to: NSSelectorFromString("updater:shouldPostponeRelaunchForUpdate:untilInvokingBlock:")))
            #expect(model.appUpdates.responds(to: NSSelectorFromString("standardUserDriverWillHandleShowingUpdate:forUpdate:state:")))
        }
    }
}
