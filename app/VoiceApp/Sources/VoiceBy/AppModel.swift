import AppKit
import AVFoundation
import EngineRegistry
import Foundation
import Observation
import os
import ServiceManagement
import SwiftUI
import VoiceCore

/// Settings readable from the audio and paste threads without hopping to the main actor.
final class SettingsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AppSettings
    init(_ value: AppSettings) { stored = value }
    var value: AppSettings {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

struct PermissionStatus: Equatable {
    var microphone = false
    var accessibility = false
    var inputMonitoring = false
    var allGranted: Bool { microphone && accessibility && inputMonitoring }
}

/// Everything the windows show and every action they take. Decisions live in VoiceCore; this
/// class wires them to the microphone, the keyboard and the screen.
private let log = Logger(subsystem: "com.remnantsecurity.voicebydefault", category: "app")

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    // MARK: What the windows show
    private(set) var settings: AppSettings
    private(set) var state: DictationState = .idle
    private(set) var history: [HistoryItem] = []
    private(set) var permissions = PermissionStatus()
    private(set) var hotkeyReady = false
    private(set) var micDevices: [MicDevice] = []
    var dictationEnabled = true
    private(set) var capturingHotkey = false
    var captureMessage: String?

    // Models (see AppModel+Models.swift)
    var custom: [ModelEntry] = []
    var installed: [String: InstalledModel] = [:]
    var plannedBytes: [String: Int64] = [:]
    var progress: [String: InstallProgress] = [:]
    var updates: [String: UpdateStatus] = [:]
    var modelErrors: [String: String] = [:]
    var diskUsed: Int64 = 0
    var freeBytes: Int64 = 0
    var searchResults: [HFClient.SearchHit] = []
    var searchMessage: String?
    var addMessage: String?
    var checkingUpdates = false

    // MARK: Plumbing
    @ObservationIgnored let paths = AppPaths.default
    @ObservationIgnored let settingsStore: SettingsStore
    @ObservationIgnored let customStore: CustomModelStore
    @ObservationIgnored let historyStore: HistoryStore
    @ObservationIgnored let store: ModelStore
    @ObservationIgnored let client: HFClient
    @ObservationIgnored let host: EngineHost
    @ObservationIgnored let controller: DictationController
    @ObservationIgnored let box: SettingsBox
    @ObservationIgnored let tap = HotkeyTap()
    @ObservationIgnored var matcher: HotkeyMatcher
    @ObservationIgnored var recorder = HotkeyRecorder()
    @ObservationIgnored var started = false
    @ObservationIgnored private let states: AsyncStream<DictationState>

    init() {
        let paths = AppPaths.default
        try? FileManager.default.createDirectory(at: paths.home, withIntermediateDirectories: true)
        let settingsStore = SettingsStore(url: paths.settings)
        let loaded = settingsStore.load()
        let client = HFClient(transport: URLSessionTransport())
        let store = ModelStore(root: paths.models, client: client)
        let box = SettingsBox(loaded)
        let (states, stateSink) = AsyncStream.makeStream(of: DictationState.self, bufferingPolicy: .unbounded)
        let host = EngineHost(factory: { try EngineRegistry.make(for: $0) }, lookup: { await store.installed(id: $0) })
        let history = HistoryStore(url: paths.history, limit: loaded.historyLimit)

        self.settings = loaded
        self.settingsStore = settingsStore
        self.customStore = CustomModelStore(url: paths.customModels)
        self.historyStore = history
        self.store = store
        self.client = client
        self.host = host
        self.box = box
        self.states = states
        self.matcher = HotkeyMatcher(hotkey: loaded.hotkey, cancelKey: loaded.cancelKey)
        self.controller = DictationController(
            config: .init(loaded),
            dependencies: .init(
                recorder: MicRecorder(deviceUID: { box.value.microphoneUID }),
                engine: host,
                output: Paster(mode: { box.value.pasteMode }, restoreClipboard: { box.value.restoreClipboard }),
                history: history,
                onState: { stateSink.yield($0) }))
    }

    // MARK: Start-up

    func start() async {
        guard !started else { return }
        started = true
        log.notice("starting")
        DistributedNotificationCenter.default().addObserver(forName: SingleInstance.showSettings, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppModel.shared.openWindowRequest = "settings" }
        }
        custom = customStore.load()
        history = await historyStore.all()
        micDevices = MicDevices.all()
        await host.select(entry(for: settings.modelID), language: settings.language)
        await refreshModels()
        refreshPermissions()
        startHotkeys(askForAccess: true)

        Task { [weak self, states] in
            for await next in states { await self?.stateChanged(next) }
        }
        Task { [weak self, tap] in
            for await raw in tap.events { await self?.handle(raw) }
        }
        // Retry the keyboard tap and the permission display while the user is granting access.
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                self.refreshPermissions()
                if !self.hotkeyReady { self.startHotkeys() }
            }
        }
        // Give the model's memory back when it has been idle.
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                let minutes = self.settings.unloadAfterMinutes
                if minutes > 0 { await self.host.unloadIfIdle(after: Double(minutes) * 60) }
            }
        }
        log.notice("started: model=\(self.settings.modelID, privacy: .public) usable=\(self.isUsable(self.settings.modelID)) hotkeyReady=\(self.hotkeyReady) mic=\(self.permissions.microphone) input=\(self.permissions.inputMonitoring) ax=\(self.permissions.accessibility)")
        // First run: nothing to dictate with yet, so open the model list.
        if !isUsable(settings.modelID) { openWindowRequest = "models" }
    }

    /// A window the menu should open once it can; the scene reads and clears it.
    var openWindowRequest: String?

    func beginHotkeyCapture() {
        recorder = HotkeyRecorder()
        captureMessage = nil
        capturingHotkey = true
    }

    func cancelHotkeyCapture() { capturingHotkey = false; captureMessage = nil }

    private func finishCapture(_ raw: RawKeyEvent) {
        switch recorder.handle(raw) {
        case .waiting: break
        case .rejected(let why): captureMessage = why
        case .cancelled: cancelHotkeyCapture()
        case .captured(let key):
            var next = settings
            next.hotkey = key
            apply(next)
            cancelHotkeyCapture()
        }
    }

    /// Start the key tap. `askForAccess` shows macOS's Input Monitoring prompt; only the first
    /// attempt does, the retries just notice that the user has since said yes.
    func startHotkeys(askForAccess: Bool = false) {
        hotkeyReady = tap.start()
        if !hotkeyReady, askForAccess { HotkeyTap.requestPermission() }
    }

    func refreshPermissions() {
        permissions = PermissionStatus(
            microphone: AVCaptureAuthorized(),
            accessibility: Accessibility.isTrusted,
            inputMonitoring: HotkeyTap.hasPermission)
    }

    // MARK: Keys and states

    private func handle(_ raw: RawKeyEvent) async {
        if capturingHotkey { finishCapture(raw); return }
        guard dictationEnabled else { return }
        for event in matcher.handle(raw) { await controller.handle(event) }
    }

    private func stateChanged(_ next: DictationState) async {
        let previous = state
        state = next
        if settings.soundFeedback {
            switch (previous, next) {
            case (_, .recording) where previous != next: NSSound(named: "Tink")?.play()
            case (.transcribing, .idle): NSSound(named: "Pop")?.play()
            case (_, .failed): NSSound(named: "Basso")?.play()
            default: break
            }
        }
        if case .idle = next { history = await historyStore.all() }
    }

    // MARK: Settings

    func apply(_ new: AppSettings) {
        let old = settings
        guard new != old else { return }
        settings = new
        box.value = new
        try? settingsStore.save(new)
        if old.hotkey != new.hotkey || old.cancelKey != new.cancelKey {
            matcher = HotkeyMatcher(hotkey: new.hotkey, cancelKey: new.cancelKey)
        }
        Task { [controller, host, historyStore] in
            await controller.update(.init(new))
            if old.modelID != new.modelID || old.language != new.language {
                await host.select(self.entry(for: new.modelID), language: new.language)
            }
            if old.historyLimit != new.historyLimit { await historyStore.setLimit(new.historyLimit) }
        }
    }

    func binding<T>(_ path: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: path] }, set: { value in
            var next = self.settings
            next[keyPath: path] = value
            self.apply(next)
        })
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { lastMessage = "Launch at login: \(error.localizedDescription)" }
        }
    }
    var lastMessage: String?

    func clearHistory() {
        Task { await historyStore.clear(); history = [] }
    }

    func copyLast() {
        guard let text = history.first?.text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func refreshMicrophones() { micDevices = MicDevices.all() }

    // MARK: Status text and icon

    var statusText: String {
        if !hotkeyReady { return "Needs Input Monitoring: open Settings" }
        if !dictationEnabled { return "Dictation is off" }
        switch state {
        case .idle:
            let how = settings.activation == .toggle ? "tap" : "hold"
            return "Ready · \(how) \(settings.hotkey.displayName)"
        case .starting: return "Opening the microphone…"
        case .recording(let latched): return latched ? "Listening… tap again to finish" : "Listening…"
        case .transcribing: return "Transcribing…"
        case .failed(let message): return message
        }
    }

    var iconName: String {
        if !dictationEnabled { return "mic.slash" }
        switch state {
        case .idle: return hotkeyReady ? "mic" : "exclamationmark.triangle"
        case .starting, .recording: return "mic.fill"
        case .transcribing: return "waveform"
        case .failed: return "exclamationmark.triangle"
        }
    }
}

private func AVCaptureAuthorized() -> Bool {
    AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
}
