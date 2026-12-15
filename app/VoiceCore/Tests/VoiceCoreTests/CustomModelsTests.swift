import Foundation
import Testing
@testable import VoiceCore

@Suite("Custom models")
struct CustomModelsTests {
    let template = ModelCatalog.entry(id: "parakeet-v3")!

    @Test(arguments: ["FluidInference/parakeet-tdt-0.6b-v3-coreml", "a/b", "my-org/model_1.0"])
    func realRepoNamesAreAccepted(_ repo: String) { #expect(CustomModels.isValidRepo(repo)) }

    @Test(arguments: ["", "noslash", "a/b/c", "../x/y", "a/..", "/a/b", "a/b ", "a b/c", "a/b\n", "-a/b", "a/b?x=1", "a\\b/c"])
    func malformedRepoNamesAreRefused(_ repo: String) { #expect(!CustomModels.isValidRepo(repo)) }

    @Test func anEntryBorrowsTheTemplatesLayoutButNotItsIdentity() throws {
        let e = try CustomModels.entry(repo: "someone/parakeet-tuned-coreml", like: template)
        #expect(e.id == "custom-someone--parakeet-tuned-coreml")
        #expect(e.repo == "someone/parakeet-tuned-coreml")
        #expect(e.engine == template.engine)
        #expect(e.options == template.options)
        #expect(e.include == template.include)
        #expect(e.name.hasSuffix("(custom)"))
        #expect(ModelPathSafety.isSafeID(e.id))
    }

    @Test func theLicenceComesFromTheRepoNotTheTemplate() throws {
        let info = HFRepoInfo(id: "o/r", sha: "abc", gated: false, license: "mit", lastModified: nil, downloads: nil, pipelineTag: nil)
        #expect(try CustomModels.entry(repo: "o/r", like: template, info: info).license == "mit")
        #expect(try CustomModels.entry(repo: "o/r", like: template).license.contains("unknown"))
    }

    @Test func aGatedRepoIsRefusedBeforeAnyDownload() {
        let info = HFRepoInfo(id: "o/r", sha: "abc", gated: true, license: nil, lastModified: nil, downloads: nil, pipelineTag: nil)
        #expect(throws: CustomModels.Failure.gated("o/r")) { try CustomModels.entry(repo: "o/r", like: template, info: info) }
    }

    @Test func aSystemModelCannotBeATemplate() {
        let apple = ModelCatalog.entry(id: "apple-speech")!
        #expect(throws: CustomModels.Failure.needsEngineLayout) { try CustomModels.entry(repo: "o/r", like: apple) }
    }

    @Test func addingTwiceOrShadowingABuiltInIsRefused() throws {
        let e = try CustomModels.entry(repo: "o/r", like: template)
        let list = try CustomModels.adding(e, to: [])
        #expect(list.count == 1)
        #expect(throws: CustomModels.Failure.alreadyThere(e.id)) { try CustomModels.adding(e, to: list) }
        var shadow = e; shadow.id = "parakeet-v3"
        #expect(throws: CustomModels.Failure.alreadyThere("parakeet-v3")) { try CustomModels.adding(shadow, to: []) }
    }

    @Test func theListSurvivesARestart() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = CustomModelStore(url: dir.appendingPathComponent("custom-models.json"))
        #expect(store.load().isEmpty)
        let e = try CustomModels.entry(repo: "o/r", like: template)
        try store.save([e])
        #expect(store.load() == [e])
    }

    @Test func aHandEditedFileCannotSmuggleInAnUnsafeEntry() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("custom-models.json")
        var evil = try CustomModels.entry(repo: "o/r", like: template)
        evil.id = "../../escape"
        var badRepo = try CustomModels.entry(repo: "o/r2", like: template)
        badRepo.repo = "../x/y"
        let good = try CustomModels.entry(repo: "o/ok", like: template)
        try JSONEncoder().encode([evil, badRepo, good]).write(to: url)
        #expect(CustomModelStore(url: url).load() == [good])
    }

    @Test func aCorruptFileIsAnEmptyList() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("custom-models.json")
        try Data("not json".utf8).write(to: url)
        #expect(CustomModelStore(url: url).load().isEmpty)
    }

    @Test func theMergedCatalogueListsBuiltInsFirst() throws {
        let e = try CustomModels.entry(repo: "o/r", like: template)
        let all = ModelCatalog.all(custom: [e])
        #expect(Array(all.prefix(ModelCatalog.builtIn.count)) == ModelCatalog.builtIn)
        #expect(all.last == e)
    }
}
