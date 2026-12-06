import Foundation

/// Remembers where each item Acha.i sent to the Trash came from, so "Devolver" can put it
/// back. macOS keeps that information for Finder in a private format no other app can read.
public struct TrashLog: Sendable {
    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    /// ~/Library/Application Support/Acha.i/lixeira.json
    public static let standard: TrashLog = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return TrashLog(file: support.appendingPathComponent("Acha.i/lixeira.json"))
    }()

    public func record(original: URL, trashed: URL) {
        record([(original, trashed)])
    }

    /// Many at once: the whole log is read and written once, not once per item (removing
    /// 15,000 duplicates one by one rewrote a growing file 15,000 times).
    public func record(_ items: [(original: URL, trashed: URL)]) {
        guard !items.isEmpty else { return }
        var map = load()
        for item in items {
            map[item.trashed.standardizedFileURL.path] = item.original.standardizedFileURL.path
        }
        save(map)
    }

    public func original(of trashed: URL) -> URL? {
        load()[trashed.standardizedFileURL.path].map { URL(fileURLWithPath: $0) }
    }

    public func forget(_ trashed: URL) {
        forget([trashed])
    }

    /// Many at once — the log is read and written once (one by one, 1,800 items took a minute:
    /// each rewrite of a 3 MB log costs ~34 ms).
    public func forget(_ items: [URL]) {
        guard !items.isEmpty else { return }
        var map = load()
        for item in items { map.removeValue(forKey: item.standardizedFileURL.path) }
        save(map)
    }

    /// Where each item came from (nil when unknown), reading the log once.
    public func originals(of items: [URL]) -> [URL?] {
        let map = load()
        return items.map { map[$0.standardizedFileURL.path].map { URL(fileURLWithPath: $0) } }
    }

    private func load() -> [String: String] {
        guard let data = try? Data(contentsOf: file),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    private func save(_ map: [String: String]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(map).write(to: file, options: .atomic)
    }
}
