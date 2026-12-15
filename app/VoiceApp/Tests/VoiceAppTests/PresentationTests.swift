import AppKit
import SwiftUI
import Testing
import VoiceCore
@testable import VoiceBy

/// Optional release captures. Render one native view at a time with isolated defaults.
/// Read only built-in model metadata. Never start a hotkey, a microphone or a paste.
@Suite("Product captures")
@MainActor
struct PresentationTests {
    /// Release smoke test. Only reads public catalogue metadata, never fetches a model.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEBY_CHECK_CATALOG"] == "1"))
    func liveCatalog() async throws {
        let store = ModelStore(root: AppPaths.default.models, client: HFClient(transport: URLSessionTransport()))
        for entry in ModelCatalog.builtIn where !entry.isSystem {
            let plan = try await store.plan(entry)
            #expect(plan.totalBytes > 0)
            #expect(!plan.files.isEmpty)
            let status = try await store.checkForUpdate(entry)
            print("Catalog \(entry.id) \(plan.revision.prefix(8)) \(plan.totalBytes) bytes \(status)")
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICEBY_CAPTURES"] != nil))
    func captureNativeViews() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["VOICEBY_CAPTURES"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: temp)
        }
        _ = NSApplication.shared
        let model = AppModel(paths: AppPaths(home: temp), defaults: defaults)
        let store = ModelStore(root: AppPaths.default.models, client: model.client)
        await model.refreshModels()
        await model.refreshSystemSpeech()
        for entry in ModelCatalog.builtIn where !entry.isSystem {
            if let current = await store.installed(id: entry.id) {
                model.installed[entry.id] = current
                model.diskUsed += current.bytes
            }
        }
        let view = ModelsView().environment(model)
        let size = NSSize(width: 740, height: 672)
        try await capture(view, size: size, to: output.appendingPathComponent("models.png"))
        try await capture(view, size: size, to: output.appendingPathComponent("models-light.png"), dark: false)
        var next = model.settings
        next.language = "fr"
        model.apply(next)
        await model.refreshSystemSpeech()
        try await capture(view, size: size, to: output.appendingPathComponent("french.png"))

        var badge = RecordingIndicator()
        badge.update(.starting)
        try overlay(badge, to: output.appendingPathComponent("opening.png"))
        badge.microphone(.start, at: .now.advanced(by: .seconds(-3)))
        badge.update(.recording(latched: false))
        try overlay(badge, to: output.appendingPathComponent("hold.png"))
        badge.update(.recording(latched: true))
        try overlay(badge, to: output.appendingPathComponent("tap.png"))
        badge.update(.transcribing)
        badge.microphone(.end)
        try overlay(badge, to: output.appendingPathComponent("transcribing.png"))
    }

    private func overlay(_ badge: RecordingIndicator, to url: URL) throws {
        let renderer = ImageRenderer(content: OverlayView(indicator: badge))
        renderer.scale = 3
        let image = try #require(renderer.cgImage)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: url)
    }

    private func capture(_ content: some View, size: NSSize, to url: URL, dark: Bool = true) async throws {
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        window.contentView = host
        defer { window.close() }
        host.frame = frame
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: frame))
        host.cacheDisplay(in: frame, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
    }
}
