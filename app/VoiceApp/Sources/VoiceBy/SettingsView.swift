import AppKit
import AVFoundation
import SwiftUI
import VoiceCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var spoken = ""
    @State private var written = ""

    var body: some View {
        Form {
            Section("Access macOS needs you to grant") {
                PermissionRow(title: "Microphone", granted: model.permissions.microphone,
                              why: "to hear you", pane: "Privacy_Microphone",
                              prompt: { Task { _ = await AVCaptureDevice.requestAccess(for: .audio) } })
                PermissionRow(title: "Input Monitoring", granted: model.permissions.inputMonitoring,
                              why: "to notice the hotkey in any app", pane: "Privacy_ListenEvent",
                              prompt: HotkeyTap.requestPermission)
                PermissionRow(title: "Accessibility (event posting)", granted: model.permissions.accessibility,
                              why: "to paste the text where your cursor is", pane: "Privacy_Accessibility",
                              prompt: EventPosting.prompt)
                if !model.permissions.inputMonitoring || !model.permissions.accessibility {
                    Text("Switch already on? Remove Voice by Default from the affected list, add this copy again, then quit and reopen the app.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !model.hotkeyReady {
                    Text("Waiting for the keyboard listener. If this persists, quit and reopen the app.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Menu bar icon") {
                IconPicker(selection: model.binding(\.menuBarIcon))
                HStack(spacing: 18) {
                    ForEach(RecordingPhase.allCases, id: \.self) { phase in
                        Label {
                            Text(phase.label)
                        } icon: {
                            Image(systemName: phase.symbol).foregroundStyle(Color(nsColor: phase.color))
                        }
                    }
                }
                .font(.callout)
                Toggle("Pulse while listening", isOn: model.binding(\.menuBarPulse))
            }
            Section("Dictation") {
                LabeledContent("Hotkey") {
                    if model.capturingHotkey {
                        Text(model.captureMessage ?? "Press the key or combination. Esc cancels.").foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelHotkeyCapture() }
                    } else {
                        Text(model.settings.hotkey.displayName).monospaced()
                        Button("Change…") { model.beginHotkeyCapture() }
                            .disabled(!model.hotkeyReady)
                    }
                }
                Picker("Activation", selection: model.binding(\.activation)) {
                    Text("Hold, or tap to latch").tag(Activation.holdOrToggle)
                    Text("Hold to talk").tag(Activation.hold)
                    Text("Tap to start, tap to stop").tag(Activation.toggle)
                }
                Stepper("Tap vs hold cutoff: \(model.settings.holdThresholdMs) ms", value: model.binding(\.holdThresholdMs), in: 100...1000, step: 50)
                Stepper("Keep listening after release: \(model.settings.tailMs) ms", value: model.binding(\.tailMs), in: 0...600, step: 50)
                Picker("Microphone", selection: Binding(get: { MicSelection(model.settings) }, set: { choice in
                    var next = model.settings
                    choice.apply(to: &next)
                    model.apply(next)
                })) {
                    Text("System default").tag(MicSelection.automatic(.system))
                    Text("Bluetooth headset only").tag(MicSelection.automatic(.bluetoothOnly))
                    Text("Prefer Bluetooth, then system default").tag(MicSelection.automatic(.preferBluetooth))
                    if let uid = model.settings.microphoneUID, !model.micDevices.contains(where: { $0.uid == uid }) {
                        Text("Selected mic disconnected").tag(MicSelection.device(uid))
                    }
                    ForEach(model.micDevices) { Text($0.name).tag(MicSelection.device($0.uid)) }
                }
                .onAppear { model.refreshMicrophones() }
                Text(model.microphoneStatus)
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Language", selection: Binding(get: { model.settings.language ?? "" },
                                                      set: { var s = model.settings; s.language = $0.isEmpty ? nil : $0; model.apply(s) })) {
                    Text("Automatic").tag("")
                    ForEach(Self.languages) { Text($0.name).tag($0.code) }
                }
            }
            Section("Output") {
                Picker("Insert text by", selection: model.binding(\.pasteMode)) {
                    Text("Pasting (fast)").tag(PasteMode.clipboardPaste)
                    Text("Typing keys (leaves the clipboard alone)").tag(PasteMode.typeKeys)
                }
                Toggle("Put the clipboard back afterwards", isOn: model.binding(\.restoreClipboard))
                    .disabled(model.settings.pasteMode == .typeKeys)
                Toggle("Add a space after each dictation", isOn: model.binding(\.cleaner.appendTrailingSpace))
            }
            Section("Text cleanup") {
                Toggle("Remove “um”, “uh” and similar", isOn: model.binding(\.cleaner.removeFillers))
                ForEach(model.settings.cleaner.dictionary.sorted(by: { $0.key < $1.key }), id: \.key) { pair in
                    HStack {
                        Text(pair.key); Image(systemName: "arrow.right").foregroundStyle(.secondary); Text(pair.value)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle") { remove(pair.key) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("When I say", text: $spoken)
                    TextField("Write", text: $written)
                    Button("Add") { add() }.disabled(spoken.trimmingCharacters(in: .whitespaces).isEmpty || written.isEmpty)
                }
            }
            Section("Polish the transcript") {
                if Sandbox.isActive {
                    Text("The sandboxed build cannot run a shell command, so post-processing is off. The transcript is inserted as cleaned.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    TextField("Shell command (empty = off)", text: model.binding(\.postProcessCommand))
                        .monospaced()
                    Stepper("Give up after \(Int(model.settings.postProcessTimeout)) s",
                            value: model.binding(\.postProcessTimeout), in: 1...60, step: 1)
                        .disabled(model.settings.postProcessCommand.isEmpty)
                    Text("The command receives the cleaned text on stdin and prints the replacement. A failure, a non-zero exit or a timeout keeps the original text.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Updates") {
                AppUpdateControls()
                Toggle("Check installed models daily", isOn: Binding(
                    get: { model.automaticModelChecks }, set: model.setAutomaticModelChecks))
                Text("App checks contact GitHub. Model checks contact Hugging Face. You choose what to install.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Memory and history") {
                Stepper(model.settings.unloadAfterMinutes == 0 ? "Keep the model loaded" : "Free the model after \(model.settings.unloadAfterMinutes) min idle",
                        value: model.binding(\.unloadAfterMinutes), in: 0...60)
                Stepper("Keep the last \(model.settings.historyLimit) dictations", value: model.binding(\.historyLimit), in: 0...500, step: 10)
                Button("Clear history") { model.clearHistory() }.disabled(model.history.isEmpty)
                HStack {
                    Toggle("Play a sound when listening starts and ends", isOn: model.binding(\.soundFeedback))
                    Spacer()
                    Button("Preview", systemImage: "speaker.wave.2", action: model.previewSounds)
                        .controlSize(.small)
                        .disabled(!model.canPreviewSounds)
                        .help("Hear the start and end sounds without using the microphone.")
                        .accessibilityLabel("Preview listening start and end sounds")
                }
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
                if let message = model.lastMessage { Text(message).font(.caption).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 700)
    }

    private func add() {
        var s = model.settings
        s.cleaner.dictionary[spoken.trimmingCharacters(in: .whitespaces)] = written
        model.apply(s)
        spoken = ""; written = ""
    }

    private func remove(_ key: String) {
        var s = model.settings
        s.cleaner.dictionary[key] = nil
        model.apply(s)
    }

    /// Engines that accept a hint use the ISO code; the others ignore it.
    struct LanguageOption: Identifiable {
        let code: String
        let name: String
        var id: String { code }
    }

    /// Engines that accept a hint use the ISO code; the others ignore it.
    static let languages: [LanguageOption] = [
        .init(code: "en", name: "English"), .init(code: "es", name: "Spanish"),
        .init(code: "fr", name: "French"), .init(code: "de", name: "German"),
        .init(code: "it", name: "Italian"), .init(code: "pt", name: "Portuguese"),
        .init(code: "nl", name: "Dutch"), .init(code: "ja", name: "Japanese"),
        .init(code: "ko", name: "Korean"), .init(code: "zh", name: "Chinese"),
        .init(code: "ru", name: "Russian"), .init(code: "hi", name: "Hindi"),
    ]
}

struct IconPicker: View {
    @Binding var selection: MenuBarIcon

    var body: some View {
        HStack(spacing: 8) {
            ForEach(MenuBarIcon.allCases) { icon in
                Button { selection = icon } label: {
                    VStack(spacing: 5) {
                        if let image = BrandArt.menuIcon(icon) {
                            Image(nsImage: image)
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 22, height: 22)
                                .foregroundStyle(.primary)
                        }
                        Text(icon.displayName)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 66, height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 9)
                            .fill(selection == icon ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(selection == icon ? Color.accentColor : Color.secondary.opacity(0.22))
                    )
                }
                .buttonStyle(.plain)
                .help(icon.displayName)
            }
        }
        .padding(.vertical, 2)
    }
}

struct PermissionRow: View {
    let title: String
    let granted: Bool
    let why: String
    let pane: String
    var prompt: (() -> Void)?

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading) {
                Text(title)
                Text(granted ? "On" : "Needed \(why)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Open Settings") {
                    prompt?()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}

struct AppUpdateControls: View {
    @Environment(AppModel.self) private var model
    private var updates: AppUpdates { model.appUpdates }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Check for app updates daily", isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
                Spacer()
                Button(updates.actionTitle) { updates.check() }
            }
            .disabled(!updates.configured)
            if !updates.configured {
                Text(updates.issue ?? "App updates are available in the packaged app.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
