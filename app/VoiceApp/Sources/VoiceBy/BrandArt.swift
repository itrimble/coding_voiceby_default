import AppKit
import VoiceCore

/// The hand-drawn menu bar marks live in `Resources/Menu` and are copied from `branding/menu/`.
/// Let macOS tint the idle template. Active colors belong to a separate image.
enum BrandArt {
    static func menuIcon(_ icon: MenuBarIcon, phase: RecordingPhase? = nil) -> NSImage? {
        guard let mask = template(icon) ?? NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)
        else { return nil }
        guard let phase else { return mask }
        let color = phase.color
        let image = NSImage(size: mask.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // Isolate source-in from the background, including the selected menu button.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            mask.draw(in: rect)
            color.setFill()
            rect.fill(using: .sourceIn)
            context.endTransparencyLayer()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func template(_ icon: MenuBarIcon) -> NSImage? {
        let name = "menubar-\(icon.rawValue)Template"
        // Bundle.image(forResource:) is the one that also finds the @2x copy.
        if let image = Bundle.module.image(forResource: name) {
            image.isTemplate = true
            return image
        }
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Menu")
                ?? Bundle.module.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }

    /// The app icon chosen at build time (`BRAND_ICON`, default `01-arc`).
    static var appIcon: NSImage? {
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String {
            let base = (name as NSString).deletingPathExtension
            if let url = Bundle.main.url(forResource: base, withExtension: "icns"),
               let image = NSImage(contentsOf: url) { return image }
        }
        return NSImage(named: "AppIcon")
    }
}
