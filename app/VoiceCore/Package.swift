// swift-tools-version: 6.0
// VoiceCore: everything the app needs that does not touch a speech engine, the
// screen or the keyboard hardware. Keeping it dependency-free means `swift test`
// stays fast and green on any Mac, including CI. Engines live in ../VoiceApp.
import PackageDescription

let package = Package(
    name: "VoiceCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "VoiceCore", targets: ["VoiceCore"]),
    ],
    targets: [
        .target(name: "VoiceCore"),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"]),
    ]
)
