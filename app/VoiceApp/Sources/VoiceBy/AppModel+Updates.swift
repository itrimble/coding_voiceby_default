import Foundation
import VoiceCore

private struct SavedUpdate: Codable {
    let installed: String
    let available: String
    let bytes: Int64
}

extension AppModel {
    var modelsBusy: Bool { checkingUpdates || transferID != nil || removingModel }
    var availableUpdates: [ModelEntry] {
        catalogue.filter { entry in
            if case .available = updates[entry.id] { return installed[entry.id] != nil }
            return false
        }
    }

    func setAutomaticModelChecks(_ enabled: Bool) {
        automaticModelChecks = enabled
        defaults.set(enabled, forKey: "checkModelsDaily")
        if enabled { checkModelsIfDue() }
    }

    func checkModelsIfDue() {
        guard !modelsBusy, canPreviewSounds, !installed.isEmpty,
              ModelCheckSchedule.isDue(enabled: automaticModelChecks, lastAttempt: lastModelCheck) else { return }
        checkForUpdates()
    }

    // A badge from yesterday is useful after a restart only if the same model is still installed.
    func restoreModelUpdates() {
        guard let data = defaults.data(forKey: "modelUpdates"),
              let cache = try? JSONDecoder().decode([String: SavedUpdate].self, from: data) else { return }
        for (id, update) in cache where installed[id]?.revision == update.installed {
            updates[id] = .available(newBytes: update.bytes, revision: update.available)
        }
    }

    func saveModelUpdates() {
        var cache = [String: SavedUpdate]()
        for entry in availableUpdates {
            if case .available(let bytes, let revision) = updates[entry.id], let current = installed[entry.id] {
                cache[entry.id] = SavedUpdate(installed: current.revision, available: revision, bytes: bytes)
            }
        }
        defaults.set(try? JSONEncoder().encode(cache), forKey: "modelUpdates")
    }

    func checkForUpdates() {
        guard !modelsBusy else { return }
        let targets = catalogue.filter { !$0.isSystem && installed[$0.id] != nil }
        guard !targets.isEmpty else { updateMessage = "No downloaded models to check."; return }
        checkingUpdates = true
        updateMessage = nil
        updateCheck = Task {
            defer { checkingUpdates = false; updateCheck = nil }
            var failures = 0
            for entry in targets {
                if Task.isCancelled { break }
                modelErrors[entry.id] = nil
                do {
                    let result = try await store.checkForUpdate(entry)
                    try Task.checkCancellation()
                    updates[entry.id] = result
                } catch {
                    if Task.isCancelled { break }
                    failures += 1
                    modelErrors[entry.id] = "Check failed. " + error.localizedDescription
                }
            }
            saveModelUpdates()
            if Task.isCancelled { updateMessage = "Update check cancelled."; return }
            lastModelCheck = Date()
            defaults.set(lastModelCheck, forKey: "lastModelCheck")
            if failures > 0 {
                updateMessage = "Couldn’t check \(failures) of \(targets.count). Try again."
            } else {
                updateMessage = availableUpdates.isEmpty ? "All downloaded models are current." : nil
            }
        }
    }

    func install(_ entry: ModelEntry, useAfter: Bool = false) {
        startTransfers([entry], useAfter: useAfter)
    }

    func updateAll() { startTransfers(availableUpdates, useAfter: false) }

    private func startTransfers(_ entries: [ModelEntry], useAfter: Bool) {
        guard !modelsBusy, !entries.isEmpty else { return }
        let token = UUID()
        transferID = token
        let originalChoice = settings.modelID
        let originalLanguage = settings.language
        transfer = Task { [self] in
            defer {
                waitingForIdle = false
                progress.removeAll()
                transferID = nil
                transfer = nil
                saveModelUpdates()
            }
            var failures = 0
            for (index, entry) in entries.enumerated() {
                if Task.isCancelled { break }
                let id = entry.id
                let revision: String?
                if case .available(_, let next) = updates[id] { revision = next } else { revision = nil }
                modelErrors[id] = nil
                updateMessage = entries.count == 1 ? nil : "Updating \(index + 1) of \(entries.count)…"
                progress[id] = InstallProgress(bytesDone: 0, bytesTotal: 0, currentFile: "")
                do {
                    try await store.install(entry, expectedRevision: revision, progress: { [weak self] value in
                        Task { @MainActor in
                            guard let self, self.transferID == token, let previous = self.progress[id],
                                  value.bytesDone >= previous.bytesDone else { return }
                            self.progress[id] = value
                        }
                    }, beforeCommit: { [weak self] in
                        try await self?.waitForIdle()
                    })
                    updates[id] = .upToDate
                    if id == settings.modelID { await host.unload() }
                    await refreshModels()
                    if useAfter && originalChoice == settings.modelID && originalLanguage == settings.language { use(id) }
                } catch {
                    if Task.isCancelled { break }
                    failures += 1
                    modelErrors[id] = error.localizedDescription
                    if error as? ModelError == .revisionChanged { updates[id] = nil }
                }
                progress[id] = nil
            }
            await refreshModels()
            if Task.isCancelled {
                updateMessage = "Cancelled. Completed models are ready to use."
            } else if failures > 0 {
                updateMessage = "\(failures) of \(entries.count) failed. Check the model details."
            } else {
                updateMessage = entries.count > 1 ? "Updated \(entries.count) models." : "Model ready."
            }
        }
    }

    private func waitForIdle() async throws {
        defer { waitingForIdle = false }
        while !canPreviewSounds {
            waitingForIdle = true
            try await Task.sleep(for: .milliseconds(250))
        }
    }
}
