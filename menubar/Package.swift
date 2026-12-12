// swift-tools-version: 5.9
import PackageDescription

// Voice Bar: the menu bar icon for voice-by-default.
// VoiceBarCore is Foundation only (all the logic, all the tests); VoiceBar is the thin AppKit shell.
let package = Package(
    name: "VoiceBar",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "VoiceBar", targets: ["VoiceBar"])],
    targets: [
        .target(name: "VoiceBarCore"),
        .executableTarget(name: "VoiceBar", dependencies: ["VoiceBarCore"]),
        .testTarget(name: "VoiceBarCoreTests", dependencies: ["VoiceBarCore"]),
    ]
)
