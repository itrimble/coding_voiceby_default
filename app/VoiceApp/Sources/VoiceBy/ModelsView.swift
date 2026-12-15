import SwiftUI
import VoiceCore

private func bytes(_ count: Int64) -> String { count.formatted(.byteCount(style: .file)) }

struct ModelsView: View {
    @Environment(AppModel.self) private var model
    @State private var showCustom = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    RecommendationCard()
                    HStack {
                        Text("Speech models").font(.headline)
                        Spacer()
                        Text("\(bytes(model.diskUsed)) installed  ·  \(bytes(model.freeBytes)) free")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(model.catalogue) { entry in
                            if entry.id != model.catalogue.first?.id { Divider() }
                            ModelRow(entry: entry)
                        }
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
                    DisclosureGroup("Add from Hugging Face", isExpanded: $showCustom) {
                        CustomModelForm().padding(.top, 10)
                    }
                    Text("Downloads are limited to 4 GB per model and leave at least 5 GB free.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(20)
            }
            Divider()
            ModelUpdateBar()
        }
        .frame(minWidth: 670, idealWidth: 720, minHeight: 480, idealHeight: 648)
    }
}

private struct RecommendationCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let choice = model.recommendation
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Recommended for this Mac", systemImage: "desktopcomputer")
                    .font(.headline).foregroundStyle(Color.accentColor)
                Spacer()
                Picker("Language", selection: Binding(get: { model.settings.language ?? "" }, set: { value in
                    var next = model.settings
                    next.language = value.isEmpty ? nil : value
                    model.apply(next)
                })) {
                    Text("Automatic").tag("")
                    ForEach(SettingsView.languages) { Text($0.name).tag($0.code) }
                }.fixedSize().controlSize(.small)
            }
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(choice.id.map { model.entry(for: $0).name } ?? "No compatible model found")
                        .font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(choice.reason).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if let id = choice.id { action(id).fixedSize() }
            }
            let language = Locale.current.localizedString(forLanguageCode: model.speechLocale.language.languageCode?.identifier ?? "") ?? model.speechLocale.identifier
            Text("\(MacHardware.chip)  ·  \(MacHardware.memoryGiB) GB memory  ·  \(language)  ·  Chosen locally")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.18)))
    }

    @ViewBuilder private func action(_ id: String) -> some View {
        if model.isUsable(id) && id == model.settings.modelID {
            Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green).fontWeight(.medium)
        } else if model.isUsable(id) {
            Button("Use This Model") { model.use(id) }.buttonStyle(.borderedProminent)
                .disabled(model.modelsBusy)
        } else if let size = model.plannedBytes[id] {
            Button("Install & Use · \(bytes(size))") { model.install(model.entry(for: id), useAfter: true) }
                .buttonStyle(.borderedProminent).disabled(model.modelsBusy)
        } else {
            Button(model.loadingSizes ? "Checking size…" : "Retry Size Check") {
                Task { await model.loadSizes() }
            }.disabled(model.loadingSizes)
        }
    }
}

private struct CustomModelForm: View {
    @Environment(AppModel.self) private var model
    @State private var repo = ""
    @State private var layout = "parakeet-v3"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
}

struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let entry: ModelEntry
    private var local: InstalledModel? { model.installed[entry.id] }
    private var inUse: Bool { model.settings.modelID == entry.id && model.isUsable(entry.id) }
    private var custom: Bool { entry.id.hasPrefix("custom-") }

    private var detail: String {
        if entry.isSystem {
            return model.systemSpeechAvailable ? "Managed by macOS" : "Unavailable for this Mac or language"
        }
        if let local { return "\(bytes(local.bytes))  ·  \(local.revision.prefix(8))" }
        return model.plannedBytes[entry.id].map(bytes) ?? (model.loadingSizes ? "Checking size…" : "Size unavailable")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.isSystem ? "apple.logo" : (local == nil ? "arrow.down.circle" : "waveform"))
                .font(.title3).foregroundStyle(inUse ? Color.accentColor : .secondary).frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(entry.name).font(.headline)
                    if inUse { Text("In use").foregroundStyle(.green).font(.caption.weight(.semibold)) }
                }
                Text(entry.note).font(.callout).foregroundStyle(.secondary)
                Text(entry.isSystem ? detail : "\(detail)  ·  \(entry.license)").font(.caption).foregroundStyle(.secondary)
                if case .available(let size, let revision) = model.updates[entry.id] {
                    Text("Update available  ·  \(bytes(size))  ·  \(revision.prefix(8))")
                        .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                }
                if let p = model.progress[entry.id] {
                    ProgressView(value: p.fraction) {
                        Text(model.waitingForIdle ? "Waiting for dictation to finish…" :
                                p.bytesTotal == 0 ? "Preparing…" : "\(bytes(p.bytesDone)) of \(bytes(p.bytesTotal))")
                            .font(.caption).monospacedDigit()
                    }
                }
                if let error = model.modelErrors[entry.id] {
                    Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if model.progress[entry.id] != nil {
                Button("Cancel") { model.transfer?.cancel() }
            } else {
                actions.disabled(model.modelsBusy)
            }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if model.isUsable(entry.id) {
                if !inUse { Button("Use") { model.use(entry.id) } }
                if case .available = model.updates[entry.id] {
                    Button("Update") { model.install(entry) }.buttonStyle(.borderedProminent)
                }
            } else if !entry.isSystem {
                if model.plannedBytes[entry.id] != nil {
                    Button("Install") { model.install(entry) }
                } else {
                    Button("Check Size") { Task { await model.loadSizes() } }.disabled(model.loadingSizes)
                }
            }
            if local != nil || custom {
                Menu {
                    if local != nil {
                        Button("Remove from disk", role: .destructive) { model.remove(entry) }
                    }
                    if custom {
                        Button("Remove from list and disk", role: .destructive) { model.remove(entry, forget: true) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize().disabled(!model.canPreviewSounds)
                    .accessibilityLabel("Manage \(entry.name)")
            }
        }.fixedSize()
    }
}

private struct ModelUpdateBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Check installed models daily", isOn: Binding(
                    get: { model.automaticModelChecks }, set: model.setAutomaticModelChecks))
                    .help("Contact Hugging Face once a day. Downloads always require a click.")
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if model.checkingUpdates {
                ProgressView().controlSize(.small)
                Button("Cancel Check") { model.updateCheck?.cancel() }
            } else if model.transferID != nil {
                Button("Cancel Downloads") { model.transfer?.cancel() }
            } else {
                if !model.availableUpdates.isEmpty {
                    Button("Update All (\(model.availableUpdates.count))") { model.updateAll() }
                        .buttonStyle(.borderedProminent)
                }
                Button("Check for Model Updates") { model.checkForUpdates() }
                    .disabled(model.modelsBusy || model.installed.isEmpty)
            }
        }.padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var status: String {
        if model.checkingUpdates { return "Checking Hugging Face…" }
        if let message = model.updateMessage { return message }
        if model.installed.isEmpty { return "Install a model to check for updates." }
        if let date = model.lastModelCheck { return "Last checked \(date.formatted(date: .abbreviated, time: .shortened))" }
        return "Checks contact Hugging Face. You choose when to download."
    }
}
