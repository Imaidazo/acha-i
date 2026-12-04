import Foundation

/// The files copied or cut lately (the Mac's clipboard keeps only the last thing), newest first.
/// Only paths are kept, never contents.
public struct ClipHistory: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable, Identifiable {
        public var id = UUID()
        public var date: Date
        public var paths: [String]
        /// Cut with ⌘X in Acha.i: pasting it moves the files (once).
        public var cut: Bool
        /// The app it was copied in ("Acha.i", "Finder", "Mail"…).
        public var source: String?

        public init(date: Date = Date(), paths: [String], cut: Bool = false, source: String? = nil) {
            self.date = date
            self.paths = paths
            self.cut = cut
            self.source = source
        }

        public var urls: [URL] { paths.map { URL(fileURLWithPath: $0) } }
    }

    public private(set) var entries: [Entry] = []

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    /// Adds on top. Copying the same files again moves them to the top instead of repeating
    /// them. Keeps at most `limit` entries.
    public mutating func add(_ entry: Entry, limit: Int) {
        guard !entry.paths.isEmpty else { return }
        entries.removeAll { Set($0.paths) == Set(entry.paths) }
        entries.insert(entry, at: 0)
        trim(to: limit)
    }

    public mutating func trim(to limit: Int) {
        if entries.count > limit { entries.removeLast(entries.count - max(limit, 0)) }
    }

    public mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func clear() {
        entries.removeAll()
    }

    /// After a cut entry was pasted: the files now live at `paths`, and pasting again copies.
    public mutating func moved(_ id: UUID, to paths: [String]) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].paths = paths
        entries[i].cut = false
    }

    public static func load(from file: URL) -> ClipHistory {
        guard let data = try? Data(contentsOf: file),
              let history = try? JSONDecoder().decode(ClipHistory.self, from: data) else { return ClipHistory() }
        return history
    }

    public func save(to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
