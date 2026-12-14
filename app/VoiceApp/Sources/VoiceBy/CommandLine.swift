import AppKit
import Foundation
import VoiceCore

/// The few things worth doing without opening the app. A menu bar app launched from Finder gets no
/// arguments, so this only runs when someone types the executable by hand or from a script.
enum CommandLineMode {
    static func handleIfNeeded() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let flag = args.first, flag.hasPrefix("--") else { return }
        switch flag {
        case "--help", "-h":
            print(help)
        case "--version":
            print("Voice by Default \(version)")
        case "--list-icons":
            for icon in MenuBarIcon.allCases { print("\(icon.rawValue)\t\(icon.displayName)") }
        case "--set-menu-icon":
            guard let raw = args.dropFirst().first else { usage("--set-menu-icon needs a name; see --list-icons") }
            guard let icon = MenuBarIcon(rawValue: raw) else { usage("Unknown icon '\(raw)'; see --list-icons") }
            if Self.appIsRunning {
                usage("Voice by Default is running; quit it first so it cannot overwrite this change.")
            }
            var settings = store.load()
            settings.menuBarIcon = icon
            do { try store.save(settings) } catch { usage("Could not save settings: \(error.localizedDescription)") }
            print("Menu bar icon: \(icon.displayName). Restart Voice by Default to see it.")
        case "--print-settings":
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(store.load()), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        default:
            return
        }
        exit(0)
    }

    private static var store: SettingsStore { SettingsStore(url: AppPaths.default.settings) }

    /// The running copy holds its own settings in memory and saves them on the next change, which
    /// would silently undo a write made here.
    private static var appIsRunning: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == id && $0.processIdentifier != me
        }
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.3"
    }

    private static func usage(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n\n" + help + "\n").utf8))
        exit(2)
    }

    private static let help = """
    Voice by Default — dictation that works everywhere.

    Usage: VoiceBy [--flag]

      --help                 Show this text
      --version              Print the bundle version
      --list-icons           List the menu bar marks and their ids
      --set-menu-icon NAME   Save one of them (e.g. arc, wave, bubble, keycap, monogram, pulse)
      --print-settings       Print the settings JSON

    Without a handled flag the menu bar app starts normally.
    """
}
