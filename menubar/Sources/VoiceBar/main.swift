import AppKit
import VoiceBarCore

// `VoiceBar --print-menu`, `--handy status|stop|start` and `--version` run in the terminal and exit;
// anything else starts the menu bar app.
if let code = CommandLineMode.run(Array(CommandLine.arguments.dropFirst())) { exit(code) }

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)  // menu bar only: no Dock icon, no app menu
application.run()
