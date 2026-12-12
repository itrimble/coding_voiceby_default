import Foundation
import VoiceCore

// vbbench: same audio, every engine, accuracy + speed + memory.
//
//   vbbench install --model parakeet-ultra --set DIR [--models DIR]
//   vbbench run     --model parakeet-ultra --set DIR [--models DIR] [--repeat 3] [--out FILE]
//   vbbench compare --models-list apple-speech,parakeet-ultra --set DIR --out DIR [--install] [--repeat 3]
//
// Results go to --out (default under Application Support, outside the repo). Nothing here writes
// audio or transcripts anywhere a git add could reach.

func argument(_ name: String, in args: [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let args = Array(CommandLine.arguments.dropFirst())
let paths = AppPaths.default
let modelsDir = argument("--models", in: args).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? paths.models

func usage() -> Never {
    log("""
    usage:
      vbbench install --model ID --set DIR [--models DIR]
      vbbench run     --model ID --set DIR [--models DIR] [--repeat N] [--out FILE]
      vbbench compare --models-list ID,ID,... --set DIR --out DIR [--models DIR] [--repeat N] [--install]
    models: \(ModelCatalog.builtIn.map(\.id).joined(separator: ", "))
    """)
    exit(2)
}

guard let command = args.first else { usage() }
guard let setPath = argument("--set", in: args) else { usage() }
let setDir = URL(fileURLWithPath: setPath, isDirectory: true)
let repeats = Int(argument("--repeat", in: args) ?? "3") ?? 3
let install = args.contains("--install")

do {
    switch command {
    case "install":
        guard let model = argument("--model", in: args) else { usage() }
        try await installModel(modelID: model, modelsDir: modelsDir)
    case "run":
        guard let model = argument("--model", in: args) else { usage() }
        let result = try await runOne(modelID: model, setDir: setDir, modelsDir: modelsDir, repeats: repeats)
        let data = try JSONEncoder.iso.encode(result)
        if let out = argument("--out", in: args) { try data.write(to: URL(fileURLWithPath: out), options: .atomic) }
        else { FileHandle.standardOutput.write(data) }
    case "compare":
        guard let list = argument("--models-list", in: args), let out = argument("--out", in: args) else { usage() }
        try await compare(models: list.split(separator: ",").map(String.init), setDir: setDir, modelsDir: modelsDir,
                          outDir: URL(fileURLWithPath: out, isDirectory: true), repeats: repeats, install: install)
    default:
        usage()
    }
} catch {
    log("vbbench: \(error.localizedDescription)")
    exit(1)
}
