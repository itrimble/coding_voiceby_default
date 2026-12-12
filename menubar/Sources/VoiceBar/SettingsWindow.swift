import AppKit
import SwiftUI
import VoiceBarCore

/// What the Settings window edits. Every change goes through `voice set`, so the config file stays the one source of truth.
final class SettingsModel: ObservableObject {
    @Published var loaded = false
    @Published var voices: [String] = []
    @Published var voice = "af_heart"
    @Published var speed = 1.0
    @Published var volume = 0.8
    @Published var label = "project"
    @Published var speakHeadless = false
    @Published var handyRunning = false
    @Published var problem: String?

    private let cli: VoiceCLI
    private let handy: HandyControl
    private let queue = DispatchQueue(label: "voicebar.settings")
    private var applied: [String: String] = [:]  // last value the config is known to hold, so no change means no write

    init(cli: VoiceCLI, handy: HandyControl) {
        self.cli = cli
        self.handy = handy
    }

    func load() {
        queue.async { [self] in
            let state = Result { try cli.state() }
            let list = (try? cli.voices()) ?? []
            let running = handy.isRunning()
            DispatchQueue.main.async {
                self.voices = list
                self.handyRunning = running
                switch state {
                case .success(let s):
                    self.voice = s.voice
                    self.speed = s.speed
                    self.volume = s.volume
                    self.label = s.label
                    self.speakHeadless = s.speakHeadless
                    self.applied = ["voice": s.voice, "speed": Self.number(s.speed), "volume": Self.number(s.volume),
                                    "label": s.label, "speak_headless": s.speakHeadless ? "true" : "false"]
                    self.problem = nil
                    self.loaded = true
                case .failure(let error):
                    self.problem = "\(error). Re-run scripts/install-voice-out.sh to update the voice command."
                }
            }
        }
    }

    static func number(_ value: Double) -> String { String(format: "%.2f", value) }

    func commit(_ key: String, _ value: String) {
        guard loaded, applied[key] != value else { return }
        applied[key] = value
        queue.async { [self] in
            let result = cli.set(key, value)
            DispatchQueue.main.async {
                self.problem = result.succeeded ? nil : "Could not save \(key): \(result.errorText)"
                if !result.succeeded { self.applied[key] = nil }
            }
        }
    }

    func hear() {
        queue.async { [self] in _ = cli.tryVoice(voice) }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    let handyApp: String

    var body: some View {
        Form {
            Section("Narration") {
                Picker("Voice", selection: Binding(get: { model.voice },
                                                   set: { model.voice = $0; model.commit("voice", $0) })) {
                    ForEach(voiceOptions, id: \.self) { id in Text(VoiceNames.display(id)).tag(id) }
                }
                Button("Hear it") { model.hear() }
                LabeledContent("Speed \(MenuModel.speedTitle(model.speed))") {
                    Slider(value: $model.speed, in: 0.8...1.3, step: 0.05) { editing in
                        if !editing { model.commit("speed", SettingsModel.number(model.speed)) }
                    }
                }
                LabeledContent("Volume \(MenuModel.volumeTitle(model.volume))") {
                    Slider(value: $model.volume, in: 0.0...1.0, step: 0.05) { editing in
                        if !editing { model.commit("volume", SettingsModel.number(model.volume)) }
                    }
                }
                Picker("Say before each summary", selection: Binding(get: { model.label },
                                                                    set: { model.label = $0; model.commit("label", $0) })) {
                    Text("The project").tag("project")
                    Text("Project and agent").tag("project+agent")
                    Text("Nothing").tag("off")
                }
                Toggle("Also speak for scripted runs", isOn: Binding(
                    get: { model.speakHeadless },
                    set: { model.speakHeadless = $0; model.commit("speak_headless", $0 ? "true" : "false") }))
            }
            Section("Dictation") {
                Text("Handy listens for your dictation key. Pause or resume it from the menu bar icon.")
                    .foregroundStyle(.secondary)
                Button("Open Handy Settings…") { NSWorkspace.shared.open(URL(fileURLWithPath: handyApp
                    .replacingOccurrences(of: "/Contents/MacOS/handy", with: ""))) }
                    .disabled(!model.handyRunning)  // opening Handy while paused would start it outside its LaunchAgent
            }
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("Changes apply to the next summary.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 540)  // a grouped Form has no ideal height of its own: without this the window is only a title bar
        .disabled(!model.loaded && model.problem == nil)
    }

    private var voiceOptions: [String] {
        model.voices.contains(model.voice) || model.voices.isEmpty ? (model.voices.isEmpty ? [model.voice] : model.voices)
            : [model.voice] + model.voices
    }
}

final class SettingsWindowController: NSWindowController {
    private let model: SettingsModel

    init(cli: VoiceCLI, handy: HandyControl, handyApp: String) {
        model = SettingsModel(cli: cli, handy: handy)
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, handyApp: handyApp)))
        window.title = "Voice Bar Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show() {
        model.load()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
