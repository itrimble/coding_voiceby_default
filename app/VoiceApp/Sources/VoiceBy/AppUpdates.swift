import AppKit
import Observation
import Sparkle

/// Sparkle owns version comparison, signature checks, the consent dialog and the installer.
/// The menu bar app supplies a quiet reminder and keeps a restart out of a dictation.
@MainActor @Observable
final class AppUpdates: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    private(set) var availableVersion: String?
    private(set) var automatic = false
    private(set) var configured = false
    private(set) var issue: String?

    static let feed = "https://github.com/itrimble/coding_voiceby_default/releases/latest/download/appcast.xml"

    func start(for model: AppModel) {
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app",
              Bundle.main.bundleIdentifier == "com.remnantsecurity.voicebydefault",
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String == Self.feed else { return }
        self.model = model
        let driver = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        do {
            try driver.updater.start()
            controller = driver
            automatic = driver.updater.automaticallyChecksForUpdates
            configured = true
        } catch {
            issue = error.localizedDescription
        }
    }

    var canCheck: Bool { controller?.updater.canCheckForUpdates == true }
    var actionTitle: String {
        availableVersion.map { "Update to \($0)…" } ?? "Check for App Updates…"
    }

    func check() {
        guard canCheck else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    func setAutomatic(_ enabled: Bool) {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = enabled
        automatic = updater.automaticallyChecksForUpdates
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus && model?.canPreviewSounds == true
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        availableVersion = update.displayVersionString
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard let model, !model.canPreviewSounds || model.modelsBusy else { return false }
        Task { @MainActor in
            while !model.canPreviewSounds || model.modelsBusy {
                try? await Task.sleep(for: .milliseconds(300))
            }
            installHandler()
        }
        return true
    }
}
