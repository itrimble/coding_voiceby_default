import AppKit
import SwiftUI
import VoiceCore

/// Drive the native status button directly so a short recording cannot fall
/// between polls. The selected template is restored as soon as dictation ends.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    static let shared = StatusItemController()

    private var item: NSStatusItem?
    private var poll: Task<Void, Never>?
    private var pulse: Task<Void, Never>?
    private var lastIcon: MenuBarIcon?
    private var lastPhase: RecordingPhase?
    private var settingsWindow: NSWindow?
    private var modelsWindow: NSWindow?

    var model: AppModel { .shared }

    func start() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imageScaling = .scaleProportionallyDown
        item.button?.imagePosition = .imageOnly
        item.button?.toolTip = "Voice by Default"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        model.onIndicatorChange = { [weak self] in self?.refreshIndicator() }
        refreshIndicator()
        installMainMenu()

        Task { await model.start() }

        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                self.pollWindowRequest()
            }
        }
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Voice by Default", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    private func pollWindowRequest() {
        if let request = model.openWindowRequest {
            model.openWindowRequest = nil
            switch request {
            case "models": openModels()
            case "settings": openSettings()
            default: break
            }
        }
    }

    private func refreshIndicator() {
        guard let button = item?.button else { return }
        let icon = model.settings.menuBarIcon
        let phase = model.indicator.phase
        if lastIcon != icon || lastPhase != phase {
            button.image = BrandArt.menuIcon(icon, phase: phase)
            lastIcon = icon
            lastPhase = phase
        }
        let description = phase == nil ? "Voice by Default" : "Voice by Default · \(model.statusText)"
        button.toolTip = description
        button.setAccessibilityLabel(description)
        item?.menu?.items.first?.title = model.statusText
        if phase == .listening && model.settings.menuBarPulse && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            startPulse()
        } else {
            stopPulse()
        }
    }

    // MARK: The breathing mark

    private func startPulse() {
        guard pulse == nil else { return }
        pulse = Task { [weak self] in
            var time = 0.0
            while !Task.isCancelled {
                time += 0.05
                let wave = 0.5 + 0.5 * sin(time * 5.6)
                self?.item?.button?.alphaValue = 1 - 0.15 * wave
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func stopPulse() {
        guard pulse != nil else { return }
        pulse?.cancel()
        pulse = nil
        item?.button?.alphaValue = 1
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: model.statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let dictation = NSMenuItem(title: "Dictation", action: #selector(toggleDictation), keyEquivalent: "")
        dictation.target = self
        dictation.state = model.dictationEnabled ? .on : .off
        menu.addItem(dictation)

        let modelItem = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        modelItem.submenu = modelMenu()
        menu.addItem(modelItem)

        let manage = NSMenuItem(title: "Manage Models…", action: #selector(openModels), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        menu.addItem(.separator())

        let copy = NSMenuItem(title: "Copy Last Transcript", action: #selector(copyLast), keyEquivalent: "")
        copy.target = self
        copy.isEnabled = !model.history.isEmpty
        menu.addItem(copy)

        let recent = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
        recent.submenu = recentMenu()
        recent.isEnabled = !model.history.isEmpty
        menu.addItem(recent)
        menu.addItem(.separator())

        let icon = NSMenuItem(title: "Menu Bar Icon", action: nil, keyEquivalent: "")
        icon.submenu = iconMenu()
        menu.addItem(icon)

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let quit = NSMenuItem(title: "Quit Voice by Default", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func modelMenu() -> NSMenu {
        let menu = NSMenu()
        for entry in model.usableModels {
            let item = NSMenuItem(title: entry.name, action: #selector(selectModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.id
            item.state = entry.id == model.settings.modelID ? .on : .off
            menu.addItem(item)
        }
        if menu.items.isEmpty { menu.addItem(withTitle: "No installed models", action: nil, keyEquivalent: "") }
        return menu
    }

    private func recentMenu() -> NSMenu {
        let menu = NSMenu()
        for entry in model.history.prefix(8) {
            let item = NSMenuItem(title: String(entry.text.prefix(60)), action: #selector(copyRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.text
            menu.addItem(item)
        }
        if menu.items.isEmpty { menu.addItem(withTitle: "Nothing yet", action: nil, keyEquivalent: "") }
        return menu
    }

    private func iconMenu() -> NSMenu {
        let menu = NSMenu()
        for choice in MenuBarIcon.allCases {
            let item = NSMenuItem(title: choice.displayName, action: #selector(selectIcon(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = choice == model.settings.menuBarIcon ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    // MARK: Actions

    @objc private func toggleDictation() {
        model.dictationEnabled.toggle()
    }

    @objc private func selectModel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        model.use(id)
    }

    @objc private func copyLast() {
        model.copyLast()
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func selectIcon(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let choice = MenuBarIcon(rawValue: raw) else { return }
        var next = model.settings
        next.menuBarIcon = choice
        model.apply(next)
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 700),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Voice by Default Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView().environment(model))
            window.center()
            settingsWindow = window
        }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func openModels() {
        if modelsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 640),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Voice by Default Models"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ModelsView().environment(model))
            window.center()
            modelsWindow = window
        }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        modelsWindow?.makeKeyAndOrderFront(nil)
    }
}
