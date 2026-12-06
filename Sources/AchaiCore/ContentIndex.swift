import Foundation

/// What tells, without reading a file, that its contents are the ones seen before: size,
/// modification date, the date of the last change of any kind (no program can set that one
/// back) and the file's number on its disk. If any differs, the file is read again.
struct Fingerprint: Equatable {
    let size: Int64
    let modified: Int64
    let changed: Int64
    let inode: UInt64

    static func of(_ path: String) -> Fingerprint? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        func ns(_ t: timespec) -> Int64 { Int64(t.tv_sec) * 1_000_000_000 + Int64(t.tv_nsec) }
        return Fingerprint(size: Int64(info.st_size), modified: ns(info.st_mtimespec),
                           changed: ns(info.st_ctimespec), inode: UInt64(info.st_ino))
    }
}

/// The contents' fingerprints of files compared before (first block and whole), kept on disk so
/// that a new search for duplicates reads only the files that are new or changed since. Split
/// into partitions by file size, like the search itself: only the partitions in use are in
/// memory, and they are written back and let go after each one.
///
/// It never decides anything alone: it only spares reading to find candidates, and every copy
/// is still compared byte by byte before it goes to the Trash.
public final class ContentIndex: @unchecked Sendable {
    struct Entry {
        var print: Fingerprint
        var head: Data?
        var whole: Data?
    }

    public let folder: URL
    static let partitions = 64
    /// One search at a time uses the index (two windows searching for duplicates take turns).
    let gate = NSLock()
    private var loaded: [Int: [String: Entry]] = [:]
    /// Paths asked about since the last flush, per partition: the others under the folder
    /// searched are gone or no longer have a twin, and leave the index.
    private var asked: [Int: Set<String>] = [:]
    private var changed: Set<Int> = []
    private static let magic = Data("ACI1".utf8)

    public init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// ~/Library/Application Support/Acha.i/conteudo
    public static let standard: ContentIndex = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ContentIndex(folder: support.appendingPathComponent("Acha.i/conteudo", isDirectory: true))
    }()

    static func partition(ofSize size: Int64) -> Int {
        Int(DuplicateSearch.mix(UInt64(bitPattern: size)) % UInt64(partitions))
    }

    /// The fingerprint kept for `path`, when the file is still the one it was taken from.
    func entry(_ path: String, size: Int64, now print: Fingerprint) -> Entry? {
        let p = Self.partition(ofSize: size)
        asked[p, default: []].insert(path)
        guard let e = partition(p)[path], e.print == print else { return nil }
        return e
    }

    /// Whether the index has anything for `path` (for tests).
    func knows(_ path: String, size: Int64) -> Bool {
        partition(Self.partition(ofSize: size))[path] != nil
    }

    func store(_ path: String, print: Fingerprint, head: Data? = nil, whole: Data? = nil) {
        let p = Self.partition(ofSize: print.size)
        asked[p, default: []].insert(path)
        var e = partition(p)[path].flatMap { $0.print == print ? $0 : nil } ?? Entry(print: print)
        if let head { e.head = head }
        if let whole { e.whole = whole }
        loaded[p]![path] = e
        changed.insert(p)
    }

    /// Writes the partitions in use and lets them go. Entries under `root` that nobody asked
    /// about were deleted or have no twin any more, and leave; those elsewhere stay.
    func flush(prune root: String?) {
        for (p, var entries) in loaded {
            if let root {
                let prefix = root.hasSuffix("/") ? root : root + "/"
                let seen = asked[p] ?? []
                let before = entries.count
                entries = entries.filter { !$0.key.hasPrefix(prefix) || seen.contains($0.key) }
                if entries.count != before { changed.insert(p) }
            }
            if changed.contains(p) { write(entries, to: p) }
        }
        loaded = [:]
        asked = [:]
        changed = []
    }

    /// Forgets everything (Ajustes › Avançado).
    public func clear() {
        gate.lock(); defer { gate.unlock() }
        loaded = [:]
        asked = [:]
        changed = []
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Space the index takes on disk.
    public var bytesOnDisk: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    // MARK: On disk

    private func partition(_ p: Int) -> [String: Entry] {
        if let known = loaded[p] { return known }
        let entries = read(p)
        loaded[p] = entries
        return entries
    }

    private func url(_ p: Int) -> URL { folder.appendingPathComponent("i\(p)") }

    /// "ACI1", then per file: path length (4) and path, size, modified, changed (8 each), inode
    /// (8), which hashes follow (1: bit 0 first block, bit 1 whole), and those hashes (32 each).
    private func read(_ p: Int) -> [String: Entry] {
        guard let data = try? Data(contentsOf: url(p)), data.prefix(4) == Self.magic else { return [:] }
        var out: [String: Entry] = [:]
        var at = 4
        while data.count - at >= 4 {
            let length = Int(data.loadLE(UInt32.self, at: at))
            let fixed = 4 + length + 8 * 4 + 1
            guard data.count - at >= fixed else { break }
            let start = data.startIndex + at + 4
            let path = String(decoding: data[start..<(start + length)], as: UTF8.self)
            var x = at + 4 + length
            let print = Fingerprint(size: data.loadLE(Int64.self, at: x), modified: data.loadLE(Int64.self, at: x + 8),
                                    changed: data.loadLE(Int64.self, at: x + 16), inode: data.loadLE(UInt64.self, at: x + 24))
            let flags = data[data.startIndex + x + 32]
            x += 33
            let needed = (flags & 1 != 0 ? 32 : 0) + (flags & 2 != 0 ? 32 : 0)
            guard data.count - x >= needed else { break }
            var e = Entry(print: print)
            if flags & 1 != 0 { e.head = data[(data.startIndex + x)..<(data.startIndex + x + 32)]; x += 32 }
            if flags & 2 != 0 { e.whole = data[(data.startIndex + x)..<(data.startIndex + x + 32)]; x += 32 }
            out[path] = e
            at = x
        }
        return out
    }

    private func write(_ entries: [String: Entry], to p: Int) {
        var data = Self.magic
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        for (path, e) in entries {
            let bytes = Array(path.utf8)
            put(UInt32(bytes.count))
            data.append(contentsOf: bytes)
            put(e.print.size); put(e.print.modified); put(e.print.changed); put(e.print.inode)
            let head = e.head.flatMap { $0.count == 32 ? $0 : nil }, whole = e.whole.flatMap { $0.count == 32 ? $0 : nil }
            data.append(UInt8((head != nil ? 1 : 0) | (whole != nil ? 2 : 0)))
            if let head { data.append(head) }
            if let whole { data.append(whole) }
        }
        try? data.write(to: url(p), options: .atomic)
    }
}
