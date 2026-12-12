import AppKit
import SwiftUI
import VoiceCore

/// A second launch must not start a second key tap (every dictation would paste twice). The newer
/// copy hands over to the running one, which opens Settings, so the app can always be reached even
/// when its menu bar icon is hidden behind the notch or a crowded menu bar.
enum SingleInstance {
    static let showSettings = Notification.Name("com.remnantsecurity.voicebydefault.showSettings")

    static func handOffIfAlreadyRunning() {
        guard let id = Bundle.main.bundleIdentifier else { return }   // not a bundle: running from `swift run`
        let me = ProcessInfo.processInfo.processIdentifier
        // Only the newer copy leaves, so two launched together cannot both quit.
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier < me }) else { return }
        DistributedNotificationCenter.default().postNotificationName(showSettings, object: nil, userInfo: nil, deliverImmediately: true)
        exit(0)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Double-clicking the app while it runs (Finder, Spotlight, `open`) lands here.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in AppModel.shared.openWindowRequest = "settings" }
        return true
    }
}

@main
struct VoiceByApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    init() { SingleInstance.handOffIfAlreadyRunning() }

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
