import Foundation

/// One item whose name matched.
public struct Match: Sendable, Hashable {
    public let url: URL
    public let isDirectory: Bool
    public let size: Int64?
    public let modified: Date?
    /// Finder tags, filled in when the scan was asked to read them.
    public var tags: [String] = []

    public var name: String { url.lastPathComponent }

    public init(url: URL, isDirectory: Bool, size: Int64?, modified: Date?, tags: [String] = []) {
        self.url = url
        self.isDirectory = isDirectory
        self.size = size
        self.modified = modified
        self.tags = tags
    }
}

public struct ScanOptions: Sendable {
    /// Also look inside hidden items, system folders, package contents and developer folders
    /// (the equivalent of DOS `DIR /A:H`).
    public var includeSystem: Bool
    /// Only items carrying this Finder tag (case and accents ignored).
    public var tag: String?
    /// Fill in each match's tags (read along with each folder's listing).
    public var readTags: Bool

    public init(includeSystem: Bool = false, tag: String? = nil, readTags: Bool = false) {
        self.includeSystem = includeSystem
        self.tag = tag
        self.readTags = readTags
    }
}

public struct ScanStats: Sendable {
    /// Files and folders whose name was compared.
    public var examined = 0
    /// Folders that could not be read (usually missing Full Disk Access).
    public var unreadable = 0
    /// Which folders those were.
    public var unreadablePaths: [String] = []
    public var cancelled = false

    public init() {}
}

/// Walks the disk live — no index — and reports every item whose name matches the pattern.
public enum Scanner {
    /// Folders skipped unless `includeSystem` is on: tool output and dependencies that nobody
    /// searches for by hand and that flood results with internal names.
    static let developerFolders: Set<String> = [
        "node_modules", ".git", "build", "DerivedData", "Pods", ".venv", "venv",
        "__pycache__", ".gradle", ".build", ".expo", ".next",
    ]

    /// Never entered, whatever the options: other disks are searched by selecting them, and
    /// /System/Volumes repeats the data volume that macOS already shows under `/`.
    static let otherVolumes: Set<String> = ["/Volumes", "/System/Volumes", "/dev", "/net", "/home"]

    /// System locations skipped unless `includeSystem` is on.
    static func isSystemPath(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/System", "/Library", "/private", "/usr", "/bin", "/sbin", "/opt", "/cores",
                home + "/Library"].contains(path)
    }

    /// Whether a path lies where a search does not look by default (hidden items, system
    /// folders, inside packages, developer folders). Used to ignore changes there.
    public static func isSkippedByDefault(_ path: String) -> Bool {
        if isSystemPath(path) || otherVolumes.contains(path) { return true }
        var current = ""
        for part in path.split(separator: "/").map(String.init) {
            current += "/" + part
            if part.hasPrefix(".") || developerFolders.contains(part) || isSystemPath(current)
                || [".app", ".photoslibrary", ".xcodeproj", ".bundle", ".framework"].contains(where: part.hasSuffix) {
                return true
            }
        }
        return false
    }

    /// Scans `root` and its subfolders. `onMatch` is called from the calling thread as items
    /// are found. Stops early, with `stats.cancelled`, when the surrounding Task is cancelled.
    @discardableResult
    public static func scan(
        root: URL,
        pattern: Pattern,
        options: ScanOptions = ScanOptions(),
        onMatch: (Match) -> Void
    ) -> ScanStats {
        var stats = ScanStats()
        var keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
        // Read together with the listing of each folder, not file by file.
        if options.tag != nil || options.readTags { keys.append(.tagNamesKey) }
        var enumOptions: FileManager.DirectoryEnumerationOptions = []
        if !options.includeSystem {
            enumOptions.insert(.skipsHiddenFiles)
            enumOptions.insert(.skipsPackageDescendants)
        }
        var unreadable: [String] = []
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: enumOptions,
            errorHandler: { url, _ in unreadable.append(url.path); return true }
        ) else {
            stats.unreadable = 1
            stats.unreadablePaths = [root.path]
            return stats
        }

        for case let url as URL in walker {
            if stats.examined & 0x3FF == 0, Task.isCancelled {
                stats.cancelled = true
                break
            }
            stats.examined += 1
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false

            if isDirectory {
                let path = url.path
                let name = url.lastPathComponent
                if otherVolumes.contains(path)
                    || (!options.includeSystem
                        && (developerFolders.contains(name) || isSystemPath(path))) {
                    walker.skipDescendants()
                    continue
                }
            }

            if let tag = options.tag,
               !(values?.tagNames ?? []).contains(where: { Pattern.sameName($0, tag) }) {
                continue
            }
            if pattern.matches(url.lastPathComponent) {
                let extra = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                onMatch(Match(
                    url: url,
                    isDirectory: isDirectory && !(values?.isPackage ?? false),
                    size: extra?.fileSize.map(Int64.init),
                    modified: extra?.contentModificationDate,
                    tags: options.readTags ? values?.tagNames ?? [] : []
                ))
            }
        }
        stats.unreadable = unreadable.count
        stats.unreadablePaths = unreadable
        return stats
    }
}
