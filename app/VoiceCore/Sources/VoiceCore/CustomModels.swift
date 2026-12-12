import Foundation

/// Models the user adds from Hugging Face. An engine can only load a repo whose files are laid
/// out the way it expects, so a custom entry always borrows its engine, options and file list
/// from a built-in model with the same layout ("like Parakeet v3"). A model family nobody has
/// written an engine for cannot be added from a text field; that takes code.
public enum CustomModels {
    public enum Failure: Error, Equatable, LocalizedError, Sendable {
        case badRepo(String)
        case needsEngineLayout
        case gated(String)
        case alreadyThere(String)

        public var errorDescription: String? {
            switch self {
            case .badRepo(let r): return "“\(r)” is not a Hugging Face repo name. Use owner/name."
            case .needsEngineLayout: return "Pick which built-in model this repo is laid out like."
            case .gated(let r): return "\(r) needs a Hugging Face login and licence acceptance; not supported yet."
            case .alreadyThere(let id): return "\(id) is already in the list."
            }
        }
    }

    /// `owner/name`, each part a plain Hub name.
    public static func isValidRepo(_ repo: String) -> Bool {
        let part = "[A-Za-z0-9][A-Za-z0-9._-]{0,95}"
        return repo.range(of: "^\(part)/\(part)$", options: .regularExpression) != nil && !repo.contains("..")
    }

    public static func id(forRepo repo: String) -> String {
        "custom-" + repo.replacingOccurrences(of: "/", with: "--")
    }

    /// An entry for `repo` that loads like `template`. Pass the repo's `info` to carry over its
    /// licence and refuse gated repos before anything is downloaded.
    public static func entry(repo: String, like template: ModelEntry, info: HFRepoInfo? = nil) throws -> ModelEntry {
        guard isValidRepo(repo) else { throw Failure.badRepo(repo) }
        guard template.repo != nil else { throw Failure.needsEngineLayout }
        if let info, info.gated { throw Failure.gated(repo) }
        let id = id(forRepo: repo)
        guard ModelPathSafety.isSafeID(id) else { throw Failure.badRepo(repo) }
        var e = template
        e.id = id
        e.name = String(repo.split(separator: "/").last ?? "") + " (custom)"
        e.repo = repo
        e.license = info?.license ?? "unknown: check the model card"
        e.note = "Added from Hugging Face. Loaded like \(template.name), so it only works if the repo has the same files."
        return e
    }

    public static func adding(_ entry: ModelEntry, to list: [ModelEntry]) throws -> [ModelEntry] {
        if list.contains(where: { $0.id == entry.id }) || ModelCatalog.builtIn.contains(where: { $0.id == entry.id }) {
            throw Failure.alreadyThere(entry.id)
        }
        return list + [entry]
    }
}

/// The custom list on disk, next to the settings.
public struct CustomModelStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func load() -> [ModelEntry] {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([ModelEntry].self, from: data) else { return [] }
        // Anything hand-edited into an unsafe id or path is dropped, not trusted.
        return list.filter { ModelPathSafety.isSafeID($0.id) && $0.repo.map(CustomModels.isValidRepo) == true }
    }

    public func save(_ list: [ModelEntry]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.iso.encode(list).write(to: url, options: .atomic)
    }
}

extension ModelCatalog {
    /// Built-in models first, then the user's own.
    public static func all(custom: [ModelEntry]) -> [ModelEntry] { builtIn + custom }
}

extension AppPaths {
    public var customModels: URL { home.appendingPathComponent("custom-models.json") }
}
