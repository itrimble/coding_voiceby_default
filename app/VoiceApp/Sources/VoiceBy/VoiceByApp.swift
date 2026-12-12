import AppKit
import SwiftUI
import VoiceCore

@main
struct VoiceByApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView().environment(model)
        } label: {
            MenuLabel().environment(model)
        }
        .menuBarExtraStyle(.menu)

        Window("Models", id: "models") { ModelsView().environment(model) }
            .windowResizability(.contentSize)
        Window("Settings", id: "settings") { SettingsView().environment(model) }
            .windowResizability(.contentSize)
    }
}

/// The menu bar icon. It is also the one view that always exists, so it starts the app and opens
/// windows the model asks for (the model list on first run).
struct MenuLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.iconName)
            .accessibilityLabel("Voice by Default: \(model.statusText)")
            .task { await model.start() }
            .onChange(of: model.openWindowRequest) { _, id in
                guard let id else { return }
                NSApp.activate()
                openWindow(id: id)
                model.openWindowRequest = nil
            }
    }
}

struct MenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.statusText)
        Divider()
        Toggle("Dictation", isOn: Binding(get: { model.dictationEnabled }, set: { model.dictationEnabled = $0 }))
        Picker("Model", selection: Binding(get: { model.settings.modelID }, set: { model.use($0) })) {
            ForEach(model.usableModels) { Text($0.name).tag($0.id) }
        }
        Button("Manage Models…") { show("models") }
        Divider()
        Button("Copy Last Transcript") { model.copyLast() }.disabled(model.history.isEmpty)
        Menu("Recent") {
            ForEach(model.history.prefix(8)) { item in
                Button(String(item.text.prefix(60))) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.text, forType: .string)
                }
            }
        }.disabled(model.history.isEmpty)
        Divider()
        Button("Settings…") { show("settings") }
        Button("Quit Voice by Default") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func show(_ id: String) {
        NSApp.activate()
        openWindow(id: id)
    }
}
