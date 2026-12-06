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
    /// How many of them macOS kept closed for privacy (Full Disk Access opens these); the
    /// rest belong to someone else, and no app can read them.
    public var privacyBlocked = 0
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

    /// A folder of another account on this Mac that only its owner can read. Only that
    /// account's Public folder is open to everyone (and not its write-only Drop Box); Finder
    /// and Spotlight do not look into the rest either.
    static func isOtherAccountPrivate(_ path: String, home: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "Users", parts[1] != "Shared",
              "/Users/\(parts[1])" != home else { return false }
        if parts.count >= 3 && parts[2] != "Public" { return true }
        return access(path, R_OK | X_OK) != 0
    }

    /// Whether macOS refused a folder for privacy (EPERM), which Full Disk Access lifts, rather
    /// than because it belongs to someone else (EACCES).
    static func isPrivacyBlock(_ error: Error) -> Bool {
        let error = error as NSError
        let posix = error.domain == NSPOSIXErrorDomain ? error : error.userInfo[NSUnderlyingErrorKey] as? NSError
        return posix?.domain == NSPOSIXErrorDomain && posix?.code == Int(EPERM)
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
        var privacyBlocked = 0
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: enumOptions,
            errorHandler: { url, error in
                unreadable.append(url.path)
                if isPrivacyBlock(error) { privacyBlocked += 1 }
                return true
            }
        ) else {
            stats.unreadable = 1
            stats.unreadablePaths = [root.path]
            return stats
        }

        // The system's temporary objects for each item (its URL, the details read) are let go
        // every thousand items; left to the end of the walk they added up to hundreds of MB.
        var finished = false
        while !finished {
            autoreleasepool {
                for _ in 0..<1000 {
                    guard let url = walker.nextObject() as? URL else { finished = true; return }
                    if stats.examined & 0x3FF == 0, Task.isCancelled {
                        stats.cancelled = true
                        finished = true
                        return
                    }
                    stats.examined += 1
                    let values = try? url.resourceValues(forKeys: Set(keys))
                    let isDirectory = values?.isDirectory ?? false

                    if isDirectory {
                        let path = url.path
                        let name = url.lastPathComponent
                        if otherVolumes.contains(path) || isOtherAccountPrivate(path, home: home)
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
            }
        }
        stats.unreadable = unreadable.count
        stats.unreadablePaths = unreadable
        stats.privacyBlocked = privacyBlocked
        return stats
    }
}
