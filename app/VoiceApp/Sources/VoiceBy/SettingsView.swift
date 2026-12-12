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
                              why: "to notice the hotkey in any app", pane: "Privacy_ListenEvent")
                PermissionRow(title: "Accessibility", granted: model.permissions.accessibility,
                              why: "to paste the text where your cursor is", pane: "Privacy_Accessibility",
                              prompt: Accessibility.prompt)
            }
            Section("Dictation") {
                LabeledContent("Hotkey") {
                    if model.capturingHotkey {
                        Text(model.captureMessage ?? "Press the key or combination. Esc cancels.").foregroundStyle(.secondary)
                        Button("Cancel") { model.cancelHotkeyCapture() }
                    } else {
                        Text(model.settings.hotkey.displayName).monospaced()
                        Button("Change…") { model.beginHotkeyCapture() }
                    }
                }
                Picker("Activation", selection: model.binding(\.activation)) {
                    Text("Hold, or tap to latch").tag(Activation.holdOrToggle)
                    Text("Hold to talk").tag(Activation.hold)
                    Text("Tap to start, tap to stop").tag(Activation.toggle)
                }
                Stepper("Tap vs hold cutoff: \(model.settings.holdThresholdMs) ms", value: model.binding(\.holdThresholdMs), in: 100...1000, step: 50)
                Stepper("Keep listening after release: \(model.settings.tailMs) ms", value: model.binding(\.tailMs), in: 0...600, step: 50)
                Picker("Microphone", selection: Binding(get: { model.settings.microphoneUID ?? "" },
                                                        set: { var s = model.settings; s.microphoneUID = $0.isEmpty ? nil : $0; model.apply(s) })) {
                    Text("System default").tag("")
                    ForEach(model.micDevices) { Text($0.name).tag($0.uid) }
                }
                .onAppear { model.refreshMicrophones() }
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
            Section("Memory and history") {
                Stepper(model.settings.unloadAfterMinutes == 0 ? "Keep the model loaded" : "Free the model after \(model.settings.unloadAfterMinutes) min idle",
                        value: model.binding(\.unloadAfterMinutes), in: 0...60)
                Stepper("Keep the last \(model.settings.historyLimit) dictations", value: model.binding(\.historyLimit), in: 0...500, step: 10)
                Button("Clear history") { model.clearHistory() }.disabled(model.history.isEmpty)
                Toggle("Play a sound when listening starts and ends", isOn: model.binding(\.soundFeedback))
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
