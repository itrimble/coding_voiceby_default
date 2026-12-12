// swift-tools-version: 6.0
// VoiceApp: the speech engines, the benchmark, and (next) the menu bar app itself.
// Engines are separate targets so a new model family never touches VoiceCore.
import PackageDescription

let package = Package(
    name: "VoiceApp",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "vbbench", targets: ["vbbench"]),
    ],
    dependencies: [
        .package(path: "../VoiceCore"),
        // Pinned exactly: this is the code that loads the models, so it only moves on purpose.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.6"),
    ],
    targets: [
        // Parakeet on the Neural Engine, loaded from a folder the model store owns.
        .target(name: "EngineFluid", dependencies: [
            .product(name: "VoiceCore", package: "VoiceCore"),
            .product(name: "FluidAudio", package: "FluidAudio"),
        ]),
        // macOS 26's built-in recogniser: no download, a baseline to beat.
        .target(name: "EngineApple", dependencies: [
            .product(name: "VoiceCore", package: "VoiceCore"),
        ]),
        // Head-to-head benchmark: same audio, every engine, accuracy + speed + memory.
        .executableTarget(name: "vbbench", dependencies: [
            .product(name: "VoiceCore", package: "VoiceCore"),
            "EngineFluid", "EngineApple",
        ]),
    ]
)
