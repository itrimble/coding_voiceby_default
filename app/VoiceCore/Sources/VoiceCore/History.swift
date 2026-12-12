import Foundation

public struct HistoryItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var text: String
    public var modelID: String
    public var audioSeconds: Double
    /// Key release to text on screen, the number that decides whether dictation feels instant.
    public var latencySeconds: Double

    public init(id: UUID = UUID(), date: Date = Date(), text: String, modelID: String,
                audioSeconds: Double, latencySeconds: Double) {
        self.id = id; self.date = date; self.text = text; self.modelID = modelID
        self.audioSeconds = audioSeconds; self.latencySeconds = latencySeconds
    }
}

/// The last few dictations, newest first. Text only: no audio is kept, so nothing you said
/// aloud sits on disk after it has been typed.
public actor HistoryStore {
    private let url: URL
    private var limit: Int
    private var items: [HistoryItem]

    public init(url: URL, limit: Int) {
        self.url = url
        self.limit = max(0, limit)
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder.iso.decode([HistoryItem].self, from: data) {
            items = Array(saved.prefix(max(0, limit)))
        } else {
            items = []
        }
    }

    public func all() -> [HistoryItem] { items }
    public func last() -> HistoryItem? { items.first }

    public func add(_ item: HistoryItem) {
        guard limit > 0 else { return }
        items.insert(item, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
        persist()
    }

    public func setLimit(_ newLimit: Int) {
        limit = max(0, newLimit)
        if items.count > limit { items.removeLast(items.count - limit) }
        persist()
    }

    public func clear() { items = []; persist() }

    private func persist() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.iso.encode(items) { try? data.write(to: url, options: .atomic) }
    }
}
