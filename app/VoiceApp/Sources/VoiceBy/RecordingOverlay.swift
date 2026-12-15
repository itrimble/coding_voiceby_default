import AppKit
import SwiftUI
import VoiceCore

/// A small floating pill above the Dock while the microphone is live, so the hold is visible in
/// the corner of the eye without looking at the menu bar. It never takes focus and never eats a
/// click; Esc is handled by the existing key tap.
@MainActor
final class RecordingOverlay {
    private let level: MicrophoneLevel
    init(level: MicrophoneLevel) { self.level = level }

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ indicator: RecordingIndicator) {
        hideTask?.cancel()
        if indicator.phase != nil {
            present(indicator)
        } else if indicator.hasNotice {
            present(indicator)
            scheduleHide(after: indicator.didCopy ? 2 : 5)
        } else {
            hide()
        }
    }

    private func present(_ indicator: RecordingIndicator) {
        let panel = panel ?? makePanel()
        self.panel = panel
        let view = OverlayView(indicator: indicator, level: level)
        if let host = panel.contentView as? NSHostingView<OverlayView> {
            host.rootView = view
        } else {
            panel.contentView = NSHostingView(rootView: view)
        }
        // Keep the pill on one screen through latch, key release and transcription.
        guard !panel.isVisible else { return }
        position(panel)
        NSApp.unhideWithoutActivation()
        panel.orderFrontRegardless()
    }

    private func scheduleHide(after seconds: Double) {
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil  // release the elapsed-time timeline
    }

    private func makePanel() -> NSPanel {
        let size = NSSize(width: 320, height: 64)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false

        return panel
    }

    /// Follow the screen the pointer is on, not `NSScreen.main`: this app has no key window, so
    /// `main` is the menu bar's screen and the pill could open on the wrong display.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.minY + 88))
    }
}

struct OverlayView: View {
    let indicator: RecordingIndicator
    var level: MicrophoneLevel?

    var body: some View {
        let copied = indicator.didCopy
        let tint = Color(nsColor: indicator.phase?.color ?? (copied ? .systemGreen : .systemOrange))
        HStack(spacing: 12) {
            Image(systemName: indicator.phase?.symbol ?? (copied ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"))
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(indicator.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .truncationMode(.middle)
                Text(indicator.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(indicator.hasNotice ? 2 : 1)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if indicator.liveSince != nil {
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    VStack(spacing: 4) {
                        Text(indicator.elapsed() ?? "")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .fixedSize()
                        let bars = level?.bars() ?? 0
                        HStack(spacing: 2) {
                            ForEach(0..<5, id: \.self) { index in
                                Capsule()
                                    .fill(index < bars ? tint : Color.white.opacity(0.25))
                                    .frame(width: 6, height: 4)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(width: 320, height: 64)
        .background(Capsule().fill(Color(red: 0.04, green: 0.05, blue: 0.11).opacity(0.96)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.8), lineWidth: 1.5))
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(indicator.title). \(indicator.detail)")
    }
}
