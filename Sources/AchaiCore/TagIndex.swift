import Foundation

/// Where the tagged files are, remembered so a tag in the sidebar lists them at once. A
/// shortcut, not the truth: every path is checked on disk before it is shown, and a scan still
/// runs behind it to find files tagged by other apps. (Finder trusts the Spotlight index, so
/// when the index is wrong, files go missing.)
public struct TagIndex: Codable, Sendable, Equatable {
    /// Tag (as stored with the file) → paths.
    public private(set) var paths: [String: Set<String>] = [:]

    public init() {}

    /// What a file's tags are now: it is added under each, and removed from the others.
    public mutating func learn(_ path: String, tags: [String]) {
        for (tag, set) in paths where set.contains(path) && !tags.contains(where: { Pattern.sameName($0, tag) }) {
            paths[tag]?.remove(path)
            if paths[tag]?.isEmpty == true { paths[tag] = nil }
        }
        for tag in tags {
            let key = paths.keys.first { Pattern.sameName($0, tag) } ?? tag
            paths[key, default: []].insert(path)
        }
    }

    public func paths(for tag: String) -> [String] {
        paths.filter { Pattern.sameName($0.key, tag) }.flatMap(\.value).sorted()
    }

    /// A file or folder moved or renamed: its entry, and everything under a folder, follow.
    public mutating func move(_ old: String, to new: String) {
        for (tag, set) in paths {
            paths[tag] = Set(set.map { path in
                if path == old { return new }
                if path.hasPrefix(old + "/") { return new + path.dropFirst(old.count) }
                return path
            })
        }
    }

    public mutating func forget(_ path: String) {
        for tag in paths.keys {
            paths[tag] = paths[tag]?.filter { $0 != path && !$0.hasPrefix(path + "/") }
            if paths[tag]?.isEmpty == true { paths[tag] = nil }
        }
    }

    /// A full scan of `root` is the truth for everything under it: entries there are replaced
    /// by what the scan found (path → tags).
    public mutating func rebuild(under root: String, with found: [String: [String]]) {
        forget(root)
        for (path, tags) in found where !tags.isEmpty { learn(path, tags: tags) }
    }

    public static func load(from file: URL) -> TagIndex {
        guard let data = try? Data(contentsOf: file),
              let index = try? JSONDecoder().decode(TagIndex.self, from: data) else { return TagIndex() }
        return index
    }

    public func save(to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
