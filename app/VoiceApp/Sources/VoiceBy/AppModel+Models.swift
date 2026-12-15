import Foundation
import Speech
import VoiceCore

/// Model management: what is installed, what each model would cost, installing, updating,
/// removing, swapping, and adding repos from Hugging Face.
extension AppModel {
    var catalogue: [ModelEntry] { ModelCatalog.all(custom: custom) }

    func entry(for id: String) -> ModelEntry {
        catalogue.first { $0.id == id } ?? ModelCatalog.entry(id: AppSettings.default.modelID) ?? ModelCatalog.builtIn[0]
    }

    var currentModel: ModelEntry { entry(for: settings.modelID) }

    /// Can dictation start with this model right now?
    func isUsable(_ id: String) -> Bool {
        guard let e = catalogue.first(where: { $0.id == id }) else { return false }
        return e.isSystem ? systemSpeechAvailable : installed[id] != nil
    }

    var usableModels: [ModelEntry] { catalogue.filter { isUsable($0.id) } }

    var speechLocale: Locale { settings.language.map(Locale.init(identifier:)) ?? .current }

    func refreshSystemSpeech() async {
        let locale = speechLocale
        guard #available(macOS 26.0, *), SpeechTranscriber.isAvailable else {
            systemSpeechAvailable = false
            return
        }
        let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        if speechLocale == locale { systemSpeechAvailable = supported != nil }
    }

    var recommendation: ModelRecommendation {
        ModelRecommendation.choose(for: ModelProfile(
            appleSilicon: MacHardware.appleSilicon, memoryGiB: MacHardware.memoryGiB, freeBytes: freeBytes,
            language: speechLocale.identifier, systemSpeech: systemSpeechAvailable
        ), installed: Set(installed.keys), sizes: plannedBytes, timings: history.map {
            ModelTiming(modelID: $0.modelID, duration: $0.audioSeconds, latency: $0.latencySeconds)
        })
    }

    func refreshModels() async {
        installed = Dictionary(uniqueKeysWithValues: await store.installed().map { ($0.id, $0) })
        diskUsed = await store.bytesOnDisk()
        freeBytes = ModelStore.volumeFreeBytes(paths.home)
    }

    /// Ask the Hub what each missing model would download, so the size is shown before the click.
    func loadSizes() async {
        guard !loadingSizes else { return }
        loadingSizes = true
        defer { loadingSizes = false }
        for entry in catalogue where !entry.isSystem && installed[entry.id] == nil && plannedBytes[entry.id] == nil {
            if Task.isCancelled { return }
            do {
                plannedBytes[entry.id] = try await store.plan(entry).totalBytes
                if progress[entry.id] == nil { modelErrors[entry.id] = nil }
            } catch {
                guard !Task.isCancelled else { return }
                modelErrors[entry.id] = "Size check failed. " + error.localizedDescription
            }
        }
    }

    func use(_ id: String) {
        guard isUsable(id) else { modelErrors[id] = "Install it first."; return }
        var next = settings
        next.modelID = id
        apply(next)
    }

    func remove(_ entry: ModelEntry, forget: Bool = false) {
        guard !modelsBusy, !entry.isSystem, canPreviewSounds else { return }
        removingModel = true
        Task {
            defer { removingModel = false }
            do {
                try await store.remove(id: entry.id)
                if entry.id == settings.modelID { await host.unload() }
                plannedBytes[entry.id] = nil
                updates[entry.id] = nil
                modelErrors[entry.id] = nil
                await refreshModels()
                saveModelUpdates()
                if entry.id == settings.modelID, let fallback = usableModels.first(where: { $0.id != entry.id }) {
                    use(fallback.id)
                }
                if forget {
                    let remaining = custom.filter { $0.id != entry.id }
                    try customStore.save(remaining)
                    custom = remaining
                }
            } catch { modelErrors[entry.id] = error.localizedDescription }
        }
    }

    // MARK: Hugging Face

    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { searchResults = []; searchMessage = nil; return }
        searchMessage = "Searching…"
        Task {
            do {
                searchResults = try await client.search(query, pipelineTag: "automatic-speech-recognition", limit: 20)
                searchMessage = searchResults.isEmpty ? "Nothing found." : nil
            } catch {
                searchResults = []
                searchMessage = error.localizedDescription
            }
        }
    }

    /// Add `repo` to the list, loading it the way built-in model `templateID` loads.
    func addCustom(repo: String, templateID: String) {
        addMessage = nil
        let repo = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let template = ModelCatalog.entry(id: templateID) else { addMessage = "Pick a layout."; return }
        Task {
            do {
                let info = try await client.info(repo: repo)
                let entry = try CustomModels.entry(repo: repo, like: template, info: info)
                custom = try CustomModels.adding(entry, to: custom)
                try customStore.save(custom)
                addMessage = "Added \(entry.name). Install it from the list."
                await loadSizes()
            } catch {
                addMessage = error.localizedDescription
            }
        }
    }
}
