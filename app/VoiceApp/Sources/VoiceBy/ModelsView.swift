import SwiftUI
import VoiceCore

struct ModelsView: View {
    @Environment(AppModel.self) private var model
    @State private var repo = ""
    @State private var layout = "parakeet-v3"

    private let limits = ModelStore.Limits()
    private func gb(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List {
                Section("Models") {
                    ForEach(model.catalogue) { ModelRow(entry: $0) }
                }
                Section("Add from Hugging Face") {
                    HStack {
                        TextField("owner/name, or words to search for", text: $repo)
                            .onSubmit { model.search(repo) }
                        Button("Search") { model.search(repo) }
                    }
                    if let message = model.searchMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                    ForEach(model.searchResults, id: \.id) { hit in
                        Button { repo = hit.id } label: {
                            HStack {
                                Text(hit.id)
                                Spacer()
                                Text("\(hit.downloads.formatted(.number.notation(.compactName))) downloads").font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                    Picker("Files are laid out like", selection: $layout) {
                        ForEach(ModelCatalog.builtIn.filter { !$0.isSystem }) { Text($0.name).tag($0.id) }
                    }
                    Text("A model only works if its repo has the same files as the one you pick here. Newer model families need a new engine in the app.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Checksums come from Hugging Face itself, so add only repos you trust. Every file is size- and hash-checked, but the model is still untrusted data.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Add") { model.addCustom(repo: repo, templateID: layout) }
                            .disabled(!CustomModels.isValidRepo(repo.trimmingCharacters(in: .whitespaces)))
                        if let message = model.addMessage { Text(message).font(.caption) }
                    }
                }
            }
            Divider()
            HStack {
                Text("Models on disk: \(gb(model.diskUsed)) · \(gb(model.freeBytes)) free · each model up to \(gb(limits.maxModelBytes)), and \(gb(limits.minFreeBytesAfter)) always left free")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(model.checkingUpdates ? "Checking…" : "Check for Updates") { model.checkForUpdates() }
                    .disabled(model.checkingUpdates)
            }.padding(10)
        }
        .frame(width: 640, height: 640)
        .task { await model.refreshModels(); await model.loadSizes() }
    }
}

struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let entry: ModelEntry

    private var installedModel: InstalledModel? { model.installed[entry.id] }
    private var inUse: Bool { model.settings.modelID == entry.id }

    private var sizeText: String {
        if entry.isSystem { return "built in" }
        if let m = installedModel { return m.bytes.formatted(.byteCount(style: .file)) }
        if let planned = model.plannedBytes[entry.id] { return planned.formatted(.byteCount(style: .file)) }
        return "size unknown"
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(entry.name).font(.headline)
                    if inUse { Text("In use").font(.caption2).padding(.horizontal, 6).background(.green.opacity(0.25), in: Capsule()) }
                    if case .available = model.updates[entry.id] { Text("Update").font(.caption2).padding(.horizontal, 6).background(.orange.opacity(0.3), in: Capsule()) }
                }
                Text(entry.note).font(.caption).foregroundStyle(.secondary)
                Text("\(sizeText) · \(entry.license) · \(entry.languages.joined(separator: ", "))").font(.caption2).foregroundStyle(.secondary)
                if let p = model.progress[entry.id] {
                    ProgressView(value: p.fraction) { Text("Downloading \(Int(p.fraction * 100))%").font(.caption2) }
                }
                if let error = model.modelErrors[entry.id] { Text(error).font(.caption).foregroundStyle(.red) }
            }
            Spacer()
            actions
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var actions: some View {
        if model.progress[entry.id] != nil {
            ProgressView().controlSize(.small)
        } else if entry.isSystem || installedModel != nil {
            if !inUse { Button("Use") { model.use(entry.id) } }
            if case .available = model.updates[entry.id] { Button("Update") { model.install(entry) } }
            if !entry.isSystem {
                Menu {
                    Button("Remove from disk", role: .destructive) { model.remove(entry) }
                    if entry.id.hasPrefix("custom-") { Button("Remove from list", role: .destructive) { model.removeCustom(entry) } }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            }
        } else {
            Button("Install") { model.install(entry) }
            if entry.id.hasPrefix("custom-") {
                Button("Remove", role: .destructive) { model.removeCustom(entry) }
            }
        }
    }
}
