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
    func applicationDidFinishLaunching(_ notification: Notification) {
        StatusItemController.shared.start()
    }

    /// Double-clicking the app while it runs (Finder, Spotlight, `open`) lands here.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        StatusItemController.shared.openSettings()
        return true
    }

    /// Closing Settings must not end dictation.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
