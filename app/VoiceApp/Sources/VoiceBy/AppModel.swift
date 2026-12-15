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
    private(set) var indicator = RecordingIndicator()
    @ObservationIgnored var onIndicatorChange: (() -> Void)?
    private(set) var history: [HistoryItem] = []
    private(set) var permissions = PermissionStatus()
    private(set) var hotkeyReady = false
    private(set) var micDevices: [MicDevice] = []
    private(set) var defaultMicID: UInt32?
    var microphoneStatus: String {
        do {
            let mic = try MicSelection(settings).resolve(in: micDevices, defaultID: defaultMicID)
            return "Input · " + mic.name
        } catch {
            return error.localizedDescription
        }
    }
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
    var systemSpeechAvailable = false
    var loadingSizes = false
    var updateMessage: String?
    var lastModelCheck: Date?
    var automaticModelChecks: Bool
    var transferID: UUID?
    var waitingForIdle = false
    var removingModel = false
    @ObservationIgnored var transfer: Task<Void, Never>?
    @ObservationIgnored var updateCheck: Task<Void, Never>?
    @ObservationIgnored let defaults: UserDefaults
    let appUpdates = AppUpdates()

    // MARK: Plumbing
    @ObservationIgnored let paths: AppPaths
    @ObservationIgnored let settingsStore: SettingsStore
    @ObservationIgnored let customStore: CustomModelStore
    @ObservationIgnored let historyStore: HistoryStore
    @ObservationIgnored let store: ModelStore
    @ObservationIgnored let client: HFClient
    @ObservationIgnored let host: EngineHost
    @ObservationIgnored let controller: DictationController
    @ObservationIgnored let box: SettingsBox
    @ObservationIgnored private let overlay: RecordingOverlay
    @ObservationIgnored let tap = HotkeyTap()
    @ObservationIgnored var matcher: HotkeyMatcher
    @ObservationIgnored var recorder = HotkeyRecorder()
    @ObservationIgnored var started = false

    private enum DictationUpdate: Sendable {
        case state(DictationState)
        case input(MicDevice)
        case outcome(DictationOutcome)
        case cue(ListeningCue, ContinuousClock.Instant)
    }

    @ObservationIgnored private let dictationUpdates: AsyncStream<DictationUpdate>
    @ObservationIgnored private let sounds = ListeningSounds()

    init(paths: AppPaths = .default, client: HFClient = HFClient(transport: URLSessionTransport()),
         defaults: UserDefaults = .standard) {
        self.paths = paths
        self.defaults = defaults
        self.automaticModelChecks = defaults.bool(forKey: "checkModelsDaily")
        self.lastModelCheck = defaults.object(forKey: "lastModelCheck") as? Date
        try? FileManager.default.createDirectory(at: paths.home, withIntermediateDirectories: true)
        paths.tightenPermissions()
        let settingsStore = SettingsStore(url: paths.settings)
        let loaded = settingsStore.load()
        let store = ModelStore(root: paths.models, client: client)
        let box = SettingsBox(loaded)
        let level = MicrophoneLevel()
        self.overlay = RecordingOverlay(level: level)
        let (dictationUpdates, sink) = AsyncStream.makeStream(of: DictationUpdate.self, bufferingPolicy: .unbounded)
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
        self.dictationUpdates = dictationUpdates
        self.matcher = HotkeyMatcher(hotkey: loaded.hotkey, cancelKey: loaded.cancelKey)
        self.controller = DictationController(
            config: .init(loaded),
            dependencies: .init(
                recorder: MicRecorder(level: level, selection: { MicSelection(box.value) },
                                      onInput: { sink.yield(.input($0)) }),
                engine: host,
                output: Paster(mode: { box.value.pasteMode }, restoreClipboard: { box.value.restoreClipboard }),
                history: history,
                onListeningCue: { sink.yield(.cue($0, .now)) },
                onOutcome: { sink.yield(.outcome($0)) },
                onState: { sink.yield(.state($0)) }))
    }

    // MARK: Start-up

    func start() async {
        guard !started else { return }
        started = true
        URLSessionTransport.cleanStaleDownloads()
        log.notice("starting")
        if let icon = BrandArt.appIcon { NSApp.applicationIconImage = icon }
        DistributedNotificationCenter.default().addObserver(forName: SingleInstance.showSettings, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppModel.shared.openWindowRequest = "settings" }
        }
        custom = customStore.load()
        history = await historyStore.all()
        refreshMicrophones()
        await host.select(entry(for: settings.modelID), language: settings.language)
        await refreshModels()
        await refreshPermissions(askForAccess: true)
        await refreshSystemSpeech()
        restoreModelUpdates()
        appUpdates.start(for: self)
        Task { [weak self] in
            while !Task.isCancelled {
                self?.checkModelsIfDue()
                try? await Task.sleep(for: .seconds(3600))
            }
        }

        Task { [weak self, dictationUpdates] in
            for await update in dictationUpdates {
                guard let self else { return }
                switch update {
                case .state(let state): await self.stateChanged(state)
                case .input(let input):
                    self.indicator.inputName = input.name
                    log.notice("dictation input bluetooth=\(input.isBluetooth)")
                case .outcome(let outcome):
                    self.indicator.outcome = outcome
                    switch outcome {
                    case .noSpeech: log.notice("dictation result=no-speech")
                    case .noText: log.notice("dictation result=no-text")
                    case .transcript: log.notice("dictation result=transcript")
                    }
                case .cue(let cue, let time):
                    self.indicator.microphone(cue, at: time)
                    self.showIndicator()
                    if self.settings.soundFeedback { self.sounds.play(cue) }
                }
            }
        }
        Task { [weak self, tap] in
            for await input in tap.events { await self?.handle(input) }
        }
        // Retry the keyboard tap and the permission display while the user is granting access.
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                await self.refreshPermissions()
                if NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeKey }) {
                    self.refreshMicrophones()
                }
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

    private func refreshPermissions(askForAccess: Bool = false) async {
        if askForAccess && !HotkeyTap.hasPermission { HotkeyTap.requestPermission() }
        let current = PermissionStatus(
            microphone: AVCaptureAuthorized(),
            accessibility: EventPosting.isTrusted,
            inputMonitoring: HotkeyTap.hasPermission)
        let lostListener = hotkeyReady && (!current.inputMonitoring || !tap.isEnabled)
        let ready = tap.refresh(inputMonitoring: current.inputMonitoring)
        if permissions != current || hotkeyReady != ready || lostListener {
            log.notice("keyboard ready=\(ready) input=\(current.inputMonitoring) mic=\(current.microphone) paste=\(current.accessibility)")
        }
        permissions = current
        hotkeyReady = ready
        if lostListener {
            // A missed key-up must never leave the mic running or the next press stuck.
            matcher = HotkeyMatcher(hotkey: settings.hotkey, cancelKey: settings.cancelKey)
            cancelHotkeyCapture()
            await controller.listenerDisconnected()
        }
    }

    // MARK: Keys and states

    private func handle(_ input: HotkeyTap.Input) async {
        guard hotkeyReady else { return }
        if capturingHotkey { finishCapture(input.raw); return }
        guard dictationEnabled else { return }
        for event in matcher.handle(input.raw) {
            await controller.handle(event, at: input.timestamp)
        }
    }

    var canPreviewSounds: Bool {
        guard indicator.liveSince == nil else { return false }
        return switch indicator.state {
        case .idle, .failed: true
        default: false
        }
    }

    func previewSounds() {
        guard canPreviewSounds else { return }
        sounds.previewPair()
    }

    private func showIndicator() {
        onIndicatorChange?()
        overlay.show(indicator)
    }

    private func stateChanged(_ next: DictationState) async {
        indicator.update(next)
        showIndicator()
        if next == .starting { sounds.stop() }  // cancel a preview before the mic opens
        if case .failed = next {
            if case .transcript = indicator.outcome {
                log.notice("dictation result=output-failed")
            } else {
                log.notice("dictation result=capture-or-recognition-failed")
            }
            if settings.soundFeedback { NSSound(named: "Basso")?.play() }
        }
        switch next {
        case .idle, .failed:
            history = await historyStore.all()
        default: break
        }
    }

    // MARK: Settings

    func apply(_ new: AppSettings) {
        let old = settings
        guard new != old else { return }
        if old.soundFeedback && !new.soundFeedback { sounds.stop() }
        if old.language != new.language {
            systemSpeechAvailable = false
            Task { await refreshSystemSpeech() }
        }
        settings = new
        if old.menuBarIcon != new.menuBarIcon || old.menuBarPulse != new.menuBarPulse {
            onIndicatorChange?()
        }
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
            if old.historyLimit != new.historyLimit {
                await historyStore.setLimit(new.historyLimit)
                self.history = await historyStore.all()
            }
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

    var copyableTranscript: HistoryItem? {
        settings.historyLimit > 0 ? indicator.copyable(in: history) : nil
    }

    func copyLast() {
        guard let item = copyableTranscript else { return }
        copy(item.id)
    }

    func copy(_ id: UUID) {
        guard settings.historyLimit > 0, let item = history.first(where: { $0.id == id }) else { return }
        let copied = Paster.write(item.text, to: .general, transient: false)
        guard indicator.phase == nil else { return }
        var confirmation = RecordingIndicator()
        confirmation.copyNotice = copied ? .copied(item.date) : .failed
        overlay.show(confirmation)
    }

    func refreshMicrophones() {
        let inputs = MicDevices.all()
        if inputs != micDevices { micDevices = inputs }
        defaultMicID = MicDevices.defaultID
    }

    // MARK: Status text and icon

    var statusText: String {
        if indicator.phase != nil { return "\(indicator.title) · \(indicator.detail)" }
        if case .failed(let message) = indicator.state { return message }
        if indicator.hasNotice { return indicator.title + " · " + indicator.detail }
        if !dictationEnabled { return "Dictation is off" }
        if !permissions.inputMonitoring { return "Allow Input Monitoring in Settings" }
        if !hotkeyReady { return "Keyboard listener unavailable. Retrying…" }
        if !permissions.microphone { return "Allow Microphone access in Settings" }
        let how = switch settings.activation {
        case .hold: "hold"
        case .toggle: "tap"
        case .holdOrToggle: "hold or tap"
        }
        let status = permissions.accessibility ? "Ready" : "Clipboard only"
        return "\(status) · \(how) \(settings.hotkey.displayName)"
    }
}

private func AVCaptureAuthorized() -> Bool {
    AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
}
