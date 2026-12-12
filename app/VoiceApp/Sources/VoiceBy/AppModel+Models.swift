import Foundation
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
        return e.isSystem || installed[id] != nil
    }

    var usableModels: [ModelEntry] { catalogue.filter { isUsable($0.id) } }

    func refreshModels() async {
        installed = Dictionary(uniqueKeysWithValues: await store.installed().map { ($0.id, $0) })
        diskUsed = await store.bytesOnDisk()
        freeBytes = ModelStore.volumeFreeBytes(paths.home)
    }

    /// Ask the Hub what each missing model would download, so the size is shown before the click.
    func loadSizes() async {
        for entry in catalogue where !entry.isSystem && installed[entry.id] == nil && plannedBytes[entry.id] == nil {
            if let plan = try? await store.plan(entry) { plannedBytes[entry.id] = plan.totalBytes }
        }
    }

    func use(_ id: String) {
        guard isUsable(id) else { modelErrors[id] = "Install it first."; return }
        var next = settings
        next.modelID = id
        apply(next)
    }

    func install(_ entry: ModelEntry) {
        guard progress[entry.id] == nil else { return }
        progress[entry.id] = InstallProgress(bytesDone: 0, bytesTotal: 0, currentFile: "")
        modelErrors[entry.id] = nil
        Task {
            do {
                _ = try await store.install(entry) { p in
                    Task { @MainActor in if self.progress[entry.id] != nil { self.progress[entry.id] = p } }
                }
                updates[entry.id] = nil
                // New files for the model in use: drop the old copy so the next dictation loads them.
                if entry.id == settings.modelID { await host.unload() }
            } catch {
                modelErrors[entry.id] = error.localizedDescription
            }
            progress[entry.id] = nil
            await refreshModels()
        }
    }

    func remove(_ entry: ModelEntry) {
        Task {
            if entry.id == settings.modelID { await host.unload() }
            do { try await store.remove(id: entry.id) } catch { modelErrors[entry.id] = error.localizedDescription }
            plannedBytes[entry.id] = nil
            await refreshModels()
            // Removing the model in use leaves dictation with nothing to run on.
            if entry.id == settings.modelID, let fallback = usableModels.first(where: { $0.id != entry.id }) { use(fallback.id) }
        }
    }

    func checkForUpdates() {
        guard !checkingUpdates else { return }
        checkingUpdates = true
        Task {
            for entry in catalogue where installed[entry.id] != nil {
                do { updates[entry.id] = try await store.checkForUpdate(entry) }
                catch { modelErrors[entry.id] = "Update check failed: \(error.localizedDescription)" }
            }
            checkingUpdates = false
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

    func removeCustom(_ entry: ModelEntry) {
        Task {
            if installed[entry.id] != nil { remove(entry) }
            custom.removeAll { $0.id == entry.id }
            try? customStore.save(custom)
        }
    }
}
