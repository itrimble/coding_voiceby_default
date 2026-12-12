import AppKit
import VoiceBarCore

private final class ActionBox: NSObject {
    let action: MenuAction
    init(_ action: MenuAction) { self.action = action }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let paths = VoiceStackPaths.current()
    private let runner = ProcessRunner()
    private lazy var cli = VoiceCLI(binary: paths.voiceBinary, runner: runner)
    private let handySettings = HandySettings.current()
    private lazy var handy = HandyControl(settings: handySettings, runner: runner)
    private let work = DispatchQueue(label: "voicebar.work")

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var settings: SettingsWindowController?
    private var timer: Timer?

    // Everything below is only touched on the main thread.
    private var state: VoiceState?
    private var dictation: DictationState = .unknown
    private var lastDictationOn: Bool?
    private var busy: String?
    private var voices: [String] = []
    private var voiceError: String?
    private var voicesAttempt: Date?
    private var shown: [MenuItemModel] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) {
            NSApp.terminate(nil)  // already running: one icon is enough
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateIcon()
        refresh()
        // Terminal `voice off`, or Handy quit from its own icon, should show up without opening the menu.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    // MARK: state

    private func refresh() {
        work.async { [self] in
            let newState = try? cli.state()
            let running = handy.isRunning()
            DispatchQueue.main.async { self.apply(state: newState, handyRunning: running) }
        }
    }

    private func apply(state newState: VoiceState?, handyRunning: Bool) {
        state = newState
        if busy == nil {
            if !FileManager.default.fileExists(atPath: handySettings.binary) {
                dictation = .unknown
            } else {
                dictation = handyRunning ? .on : .off
            }
        }
        if let on = dictation.isOn { lastDictationOn = on }
        updateIcon()
        rebuildMenu()
    }

    private func fetchVoicesIfNeeded() {
        let retryAfter: TimeInterval = voices.isEmpty ? 30 : 600
        if let last = voicesAttempt, Date().timeIntervalSince(last) < retryAfter { return }
        voicesAttempt = Date()
        work.async { [self] in
            let result = Result { try cli.voices() }
            DispatchQueue.main.async {
                switch result {
                case .success(let list): self.voices = list; self.voiceError = nil
                case .failure: if self.voices.isEmpty { self.voiceError = "Voice server not reachable" }
                }
                self.rebuildMenu()
            }
        }
    }

    // MARK: icon and menu

    private func updateIcon() {
        let narration = state.map { !$0.muted }
        let dictationOn = dictation.isOn ?? lastDictationOn
        let text = StatusIcon.description(narration: narration, dictation: dictationOn)
        let image = NSImage(systemSymbolName: StatusIcon.symbol(narration: narration, dictation: dictationOn),
                            accessibilityDescription: text)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.title = image == nil ? "VB" : ""
        statusItem.button?.toolTip = text
    }

    private func rebuildMenu() {
        let model = MenuModel.build(MenuContext(state: state, dictation: dictation, voices: voices,
                                                version: AppInfo.version, voiceError: voiceError))
        guard model != shown else { return }
        shown = model
        menu.removeAllItems()
        model.forEach { menu.addItem(makeItem($0)) }
    }

    private func makeItem(_ model: MenuItemModel) -> NSMenuItem {
        switch model.kind {
        case .separator:
            return .separator()
        case .header, .item:
            let item = NSMenuItem(title: model.title, action: model.action == nil ? nil : #selector(chosen(_:)),
                                  keyEquivalent: model.keyEquivalent)
            item.target = self
            item.isEnabled = model.enabled && model.kind == .item
            item.state = model.checked ? .on : .off
            if let action = model.action { item.representedObject = ActionBox(action) }
            return item
        case .submenu(let children):
            let item = NSMenuItem(title: model.title, action: nil, keyEquivalent: "")
            let sub = NSMenu(title: model.title)
            sub.autoenablesItems = false
            children.forEach { sub.addItem(makeItem($0)) }
            item.submenu = sub
            item.isEnabled = model.enabled
            return item
        }
    }

    // NSMenuDelegate: runs just before the menu is drawn. Only cheap, local checks here; the slower
    // refresh runs in the background and redraws the menu when it finishes.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if var current = state {
            let flag = FileManager.default.fileExists(atPath: paths.muteFlag)
            current.muted = flag || current.configMuted == true
            current.mutedBy = flag ? "flag" : current.configMuted == true ? "config" : nil
            state = current
        }
        rebuildMenu()
        refresh()
        fetchVoicesIfNeeded()
    }

    // MARK: actions

    @objc private func chosen(_ sender: NSMenuItem) {
        guard let action = (sender.representedObject as? ActionBox)?.action else { return }
        handle(action)
    }

    private func handle(_ action: MenuAction) {
        switch action {
        case .toggleNarration: toggleNarration()
        case .toggleDictation: toggleDictation()
        case .repeatLast: work.async { [self] in _ = cli.repeatLast() }
        case .stopSpeaking: work.async { [self] in _ = cli.stopSpeaking() }
        case .setVoice(let name): change("voice", name)
        case .setSpeed(let value): change("speed", String(format: "%.2f", value))
        case .setVolume(let value): change("volume", String(format: "%.2f", value))
        case .openSettings: showSettings()
        case .openConfig: NSWorkspace.shared.open(URL(fileURLWithPath: paths.config))
        case .quit: NSApp.terminate(nil)
        }
    }

    private func change(_ key: String, _ value: String) {
        work.async { [self] in
            let result = cli.set(key, value)
            DispatchQueue.main.async {
                if !result.succeeded { self.alert("Could not change \(key)", result.errorText) }
                self.refresh()
            }
        }
    }

    private func toggleNarration() {
        guard let current = state else { return }
        let mute = !current.muted
        let clearConfig = !mute && current.configMuted == true
        work.async { [self] in
            let result = cli.setMuted(mute, clearConfig: clearConfig)
            DispatchQueue.main.async {
                if !result.succeeded { self.alert("Could not change narration", result.errorText) }
                self.refresh()
            }
        }
    }

    private func toggleDictation() {
        let turningOff: Bool
        switch dictation {
        case .on: turningOff = true
        case .off: turningOff = false
        case .working, .unknown: return
        }
        busy = turningOff ? "Pausing dictation…" : "Starting dictation…"
        dictation = .working(busy ?? "")
        updateIcon()
        rebuildMenu()
        work.async { [self] in
            let result = turningOff ? handy.stop() : handy.start()
            DispatchQueue.main.async {
                self.busy = nil
                if case .failed(let message) = result { self.alert("Dictation", message) }
                self.refresh()
            }
        }
    }

    private func showSettings() {
        if settings == nil { settings = SettingsWindowController(cli: cli, handy: handy, handyApp: handySettings.binary) }
        settings?.show()
    }

    private func alert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
