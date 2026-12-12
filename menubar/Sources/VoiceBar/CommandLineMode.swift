import Foundation
import VoiceBarCore

enum AppInfo {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
}

/// Terminal entry points. They use the same code as the menu, so a shell script can test the real thing.
enum CommandLineMode {
    static func run(_ args: [String]) -> Int32? {
        guard let first = args.first else { return nil }
        let runner = ProcessRunner()
        let paths = VoiceStackPaths.current()
        let handy = HandyControl(settings: HandySettings.current(), runner: runner)
        switch first {
        case "--version":
            print(AppInfo.version)
            return 0
        case "--help", "-h":
            print("""
            VoiceBar            start the menu bar app
            VoiceBar --print-menu       print the menu as it would be shown now
            VoiceBar --handy status     is Handy (dictation) running?
            VoiceBar --handy stop       pause dictation
            VoiceBar --handy start      resume dictation
            """)
            return 0
        case "--print-menu":
            let cli = VoiceCLI(binary: paths.voiceBinary, runner: runner)
            let state = try? cli.state()
            let voices = (try? cli.voices()) ?? []
            let dictation: DictationState = handy.isRunning() ? .on : .off
            let context = MenuContext(state: state, dictation: dictation, voices: voices, version: AppInfo.version)
            print(MenuModel.render(MenuModel.build(context)))
            return 0
        case "--handy":
            switch args.dropFirst().first {
            case "status"?:
                let found = handy.processes()
                print(found.mains.isEmpty ? "stopped" : "running", "main:", found.mains, "workers:", found.workers)
                return found.mains.isEmpty ? 1 : 0
            case "stop"?:
                return report(handy.stop())
            case "start"?:
                return report(handy.start())
            default:
                FileHandle.standardError.write(Data("usage: VoiceBar --handy status|stop|start\n".utf8))
                return 2
            }
        default:
            return nil  // not ours (for example a launcher argument): start the app
        }
    }

    private static func report(_ result: DictationResult) -> Int32 {
        switch result {
        case .done: print("done"); return 0
        case .alreadyInState: print("already in that state"); return 0
        case .failed(let message): FileHandle.standardError.write(Data((message + "\n").utf8)); return 1
        }
    }
}
