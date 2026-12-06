import CryptoKit
import Foundation

/// Finds files with identical contents. Reads as little as possible: files of different sizes
/// cannot match, so only same-size files have their first block compared, and only those still
/// tied are read whole (SHA-256).
public enum Duplicates {
    /// Groups of identical files (two or more each), biggest files first. Empty files and
    /// folders are ignored. Stops early, returning what it has, when the Task is cancelled.
    public static func find(in files: [URL], progress: (Int) -> Void = { _ in }) -> [[URL]] {
        var bySize: [Int64: [URL]] = [:]
        for url in files {
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v?.isRegularFile == true, let size = v?.fileSize, size > 0 else { continue }
            bySize[Int64(size), default: []].append(url)
        }

        var groups: [(Int64, [URL])] = []
        var compared = 0
        for (size, sameSize) in bySize where sameSize.count > 1 {
            if Task.isCancelled { break }
            for headGroup in split(sameSize, by: { head($0) }) where headGroup.count > 1 {
                // A file no bigger than the first block was already compared whole.
                let whole = size <= blockSize ? [headGroup] : split(headGroup, by: { fullHash($0) })
                for group in whole where group.count > 1 {
                    groups.append((size, group.sorted { $0.path < $1.path }))
                }
            }
            compared += sameSize.count
            progress(compared)
        }
        return groups.sorted { $0.0 > $1.0 }.map(\.1)
    }

    /// Folders whose files are never treated as spare copies: software projects (a `.git`, a
    /// `package.json`, a Unity `ProjectSettings`…), git repositories (Gitea's backups) and Time
    /// Machine backups. Programs find their files by folder and name, not by contents: two
    /// identical files there are usually both needed, and removing "the copy" breaks the project
    /// or the backup (05/12/2026: 12,811 files of projects went to the Trash). Nobody can tell,
    /// among thousands, which ones have a purpose — so none is offered (José, 06/12/2026).
    public final class ProtectedPlaces {
        static let markers = [".git", "Package.swift", "package.json", "pubspec.yaml", "Cargo.toml",
                              "build.gradle", "build.gradle.kts", "settings.gradle", "pom.xml", "go.mod",
                              "pyproject.toml", "Gemfile", "composer.json", "CMakeLists.txt", "ProjectSettings"]
        private var known: [String: String?] = [:]

        public init() {}

        /// The project or repository folder that `file` lies in, if any.
        public func root(of file: URL) -> String? {
            root(ofFolder: file.deletingLastPathComponent().path)
        }

        private func root(ofFolder path: String) -> String? {
            if let cached = known[path] { return cached }
            var found: String?
            if path == "/" || path.isEmpty {
                found = nil
            } else if Self.isProtected(path) {
                found = path
            } else {
                found = root(ofFolder: (path as NSString).deletingLastPathComponent)
            }
            known[path] = found
            return found
        }

        static func isProtected(_ folder: String) -> Bool {
            // A stray package.json in the home folder or at the top of a disk must not shield
            // everything below it.
            if folder == FileManager.default.homeDirectoryForCurrentUser.path
                || (folder as NSString).deletingLastPathComponent == "/Volumes" { return false }
            let name = (folder as NSString).lastPathComponent.lowercased()
            // A folder merely called "backup" is a person's folder like any other: a file
            // downloaded twice there is a real copy (José, 06/12/2026). Time Machine's is not:
            // it links identical files on purpose.
            if name.hasSuffix(".backupdb") { return true }
            let fm = FileManager.default
            if markers.contains(where: { fm.fileExists(atPath: folder + "/" + $0) }) { return true }
            // A bare git repository (how Gitea and backups keep them): HEAD, objects and refs.
            return ["HEAD", "objects", "refs"].allSatisfy { fm.fileExists(atPath: folder + "/" + $0) }
        }
    }

    /// The copy to keep in a group: the oldest (most likely the original), else the first path.
    public static func original(of group: [URL]) -> URL? {
        // URLs cache what they read; dates may have changed since the search.
        let group = group.map { URL(fileURLWithPath: $0.path) }
        return group.min { a, b in
            let da = (try? a.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantFuture
            let db = (try? b.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantFuture
            return da == db ? a.path < b.path : da < db
        }
    }

    /// Why a copy was not removed.
    public enum Skip: String, Sendable, Hashable {
        case changed = "mudou desde a busca"
        case sameFile = "é o mesmo arquivo no disco (link)"
        case unreadable = "não pôde ser lido"
        case gone = "não existe mais"
        case protected = "faz parte de um projeto ou repositório"

        /// For people, in the language of the Mac (rawValue stays fixed for code and tests).
        public var description: String {
            switch self {
            case .changed: String(localized: "mudou desde a busca")
            case .sameFile: String(localized: "é o mesmo arquivo no disco (link)")
            case .unreadable: String(localized: "não pôde ser lido")
            case .gone: String(localized: "não existe mais")
            case .protected: String(localized: "faz parte de um projeto ou repositório")
            }
        }
    }

    /// What a removal did. Only counts and a few examples are kept: the list of removed files
    /// would grow with the disk, and where each came from is already in the Trash log on disk.
    public struct Removal: Sendable {
        public var removed = 0
        public var freed: Int64 = 0
        /// Copies left alone, by reason.
        public var skippedCount: [Skip: Int] = [:]
        /// The first of them, by name, for the report.
        public var skippedExamples: [(URL, Skip)] = []
        /// Groups that still have two or more files because a copy was left alone.
        public var remaining: [[URL]] = []
        /// Groups gone through so far.
        public var groupsDone = 0
        public var stopped = false

        public var skipped: Int { skippedCount.values.reduce(0, +) }
        static let exampleLimit = 100

        mutating func skip(_ url: URL, _ reason: Skip) {
            skippedCount[reason, default: 0] += 1
            if skippedExamples.count < Removal.exampleLimit { skippedExamples.append((url, reason)) }
        }
    }

    /// Removes every copy in every group, keeping the oldest file of each, one group at a time
    /// — nothing of a group stays in memory once it is done, so a million copies cost what ten
    /// do. Each copy is compared byte by byte with the file that stays right before it goes —
    /// the search only found candidates — and goes to the Trash, never deleted for good.
    /// `remove` does the removal (the Trash in the app) and returns false if it failed.
    public static func removeCopies<Groups: Sequence>(
        in groups: Groups, remove: (URL, URL) -> Bool, progress: (Removal) -> Void = { _ in },
        left: (([URL]) -> Void)? = nil
    ) -> Removal where Groups.Element == [URL] {
        var out = Removal()
        // Groups still holding duplicates go to `left` when given (to disk, in the app), so
        // they do not pile up here either.
        let keepGroup: ([URL]) -> Void = { group in
            if let left { left(group) } else { out.remaining.append(group) }
        }
        let protected = ProtectedPlaces()
        for group in groups {
            // Stopped: the groups not reached are still duplicates, and stay on the list.
            if out.stopped || Task.isCancelled { out.stopped = true; keepGroup(group); continue }
            defer { out.groupsDone += 1; progress(out) }
            let present = group.filter { FileManager.default.fileExists(atPath: $0.path) }
            for gone in group where !present.contains(gone) { out.skip(gone, .gone) }
            guard let keep = original(of: present) else { continue }
            var staying = [keep]
            var candidates: [URL] = []
            for copy in present where copy != keep {
                // Checked again here, whatever the list says: the last word before a file goes.
                if protected.root(of: copy) != nil { out.skip(copy, .protected); staying.append(copy); continue }
                if sameFile(copy, keep) { out.skip(copy, .sameFile); staying.append(copy); continue }
                candidates.append(copy)
            }
            // The file that stays is read once against all its copies, not once per copy.
            let answers = autoreleasepool { identical(keep, to: candidates) }
            for (copy, answer) in zip(candidates, answers) {
                switch answer {
                case nil: out.skip(copy, .unreadable); staying.append(copy)
                case false?: out.skip(copy, .changed); staying.append(copy)
                case true?:
                    let size = Int64((try? copy.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    if remove(copy, keep) {
                        out.removed += 1
                        out.freed += size
                    } else {
                        out.skip(copy, .unreadable)
                        staying.append(copy)
                    }
                }
            }
            if staying.count > 1 { keepGroup(staying) }
        }
        return out
    }

    /// Byte-by-byte comparison (no hash involved). nil when either file cannot be read.
    public static func identical(_ a: URL, _ b: URL) -> Bool? {
        identical(a, to: [b])[0]
    }

    /// Byte-by-byte comparison of several copies with one file, reading that file once for up
    /// to 32 copies at a time — a group of ten copies used to read it ten times. For each copy:
    /// true, false (different), or nil (could not be read).
    public static func identical(_ keep: URL, to copies: [URL]) -> [Bool?] {
        var answers = [Bool?](repeating: nil, count: copies.count)
        let keepSize = fileSize(keep)
        for start in stride(from: 0, to: copies.count, by: 32) {
            let batch = start..<min(start + 32, copies.count)
            guard let keepSize, let hk = try? FileHandle(forReadingFrom: keep) else { continue }
            skipCache(hk)
            var open: [(Int, FileHandle)] = []
            for i in batch {
                guard let size = fileSize(copies[i]) else { continue }
                if size != keepSize { answers[i] = false; continue }
                guard let h = try? FileHandle(forReadingFrom: copies[i]) else { continue }
                skipCache(h)
                open.append((i, h))
            }
            var alive = open
            while !alive.isEmpty {
                autoreleasepool {
                    // read() answers nil at the end of the file; only a thrown error means unreadable.
                    let chunk: Data
                    do { chunk = try hk.read(upToCount: 1 << 20) ?? Data() } catch {
                        alive.forEach { answers[$0.0] = nil }
                        alive = []
                        return
                    }
                    var still: [(Int, FileHandle)] = []
                    for (i, h) in alive {
                        do {
                            let other = try h.read(upToCount: 1 << 20) ?? Data()
                            if other != chunk { answers[i] = false }
                            else if chunk.isEmpty { answers[i] = true }
                            else { still.append((i, h)) }
                        } catch {
                            answers[i] = nil
                        }
                    }
                    alive = still
                }
            }
            try? hk.close()
            open.forEach { try? $0.1.close() }
        }
        return answers
    }

    static func fileSize(_ url: URL) -> Int? {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    /// Reads that go around the system's disk cache: going through thousands of files once must
    /// not push out what the other apps keep there (and measurements stay honest).
    static func skipCache(_ handle: FileHandle) {
        _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
    }

    /// Two names for the same data on disk (hard link): removing one frees nothing.
    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let ia = (try? URL(fileURLWithPath: a.path).resourceValues(forKeys: key))?.fileResourceIdentifier as? NSObject,
              let ib = (try? URL(fileURLWithPath: b.path).resourceValues(forKeys: key))?.fileResourceIdentifier as? NSObject
        else { return false }
        return ia.isEqual(ib)
    }

    static let blockSize: Int64 = 64 * 1024

    private static func split(_ urls: [URL], by key: (URL) -> Data?) -> [[URL]] {
        var buckets: [Data: [URL]] = [:]
        for url in urls {
            // Unreadable files are left out rather than called duplicates.
            if let k = key(url) { buckets[k, default: []].append(url) }
        }
        return Array(buckets.values)
    }

    private static func head(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: Int(blockSize))
    }

    private static func fullHash(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize())
    }
}
