import AppKit

// Plain AppKit entry point: the status item, its pulse and the two windows are all owned by
// AppKit, so nothing in the SwiftUI scene lifecycle can freeze the menu bar drawing.
CommandLineMode.handleIfNeeded()
SingleInstance.handOffIfAlreadyRunning()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
