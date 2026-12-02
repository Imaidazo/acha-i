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
    public enum Skip: String, Sendable {
        case changed = "mudou desde a busca"
        case sameFile = "é o mesmo arquivo no disco (link)"
        case unreadable = "não pôde ser lido"
        case gone = "não existe mais"

        /// For people, in the language of the Mac (rawValue stays fixed for code and tests).
        public var description: String {
            switch self {
            case .changed: String(localized: "mudou desde a busca")
            case .sameFile: String(localized: "é o mesmo arquivo no disco (link)")
            case .unreadable: String(localized: "não pôde ser lido")
            case .gone: String(localized: "não existe mais")
            }
        }
    }

    /// Removes every copy in every group, keeping the oldest file of each. Each copy is
    /// compared byte by byte with the file that stays right before it goes — the search only
    /// found candidates — and goes to the Trash, never deleted for good. `remove` does the
    /// removal (the Trash in the app) and returns false if it failed.
    public static func removeCopies(
        in groups: [[URL]], remove: (URL, URL) -> Bool
    ) -> (removed: [URL], freed: Int64, skipped: [(URL, Skip)]) {
        var removed: [URL] = [], skipped: [(URL, Skip)] = [], freed: Int64 = 0
        for group in groups {
            if Task.isCancelled { break }
            let present = group.filter { FileManager.default.fileExists(atPath: $0.path) }
            skipped += group.filter { !present.contains($0) }.map { ($0, .gone) }
            guard let keep = original(of: present) else { continue }
            for copy in present where copy != keep {
                if sameFile(copy, keep) { skipped.append((copy, .sameFile)); continue }
                switch identical(copy, keep) {
                case nil: skipped.append((copy, .unreadable))
                case false?: skipped.append((copy, .changed))
                case true?:
                    let size = Int64((try? copy.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    if remove(copy, keep) {
                        removed.append(copy)
                        freed += size
                    } else {
                        skipped.append((copy, .unreadable))
                    }
                }
            }
        }
        return (removed, freed, skipped)
    }

    /// Byte-by-byte comparison (no hash involved). nil when either file cannot be read.
    public static func identical(_ a: URL, _ b: URL) -> Bool? {
        guard let ha = try? FileHandle(forReadingFrom: a), let hb = try? FileHandle(forReadingFrom: b) else { return nil }
        defer { try? ha.close(); try? hb.close() }
        let sizeA = (try? a.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        let sizeB = (try? b.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        guard let sizeA, sizeA == sizeB else { return sizeA == nil || sizeB == nil ? nil : false }
        while true {
            // read() answers nil at the end of the file; only a thrown error means unreadable.
            let ca: Data, cb: Data
            do {
                ca = try ha.read(upToCount: 1 << 20) ?? Data()
                cb = try hb.read(upToCount: 1 << 20) ?? Data()
            } catch {
                return nil
            }
            if ca != cb { return false }
            if ca.isEmpty { return true }
        }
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
