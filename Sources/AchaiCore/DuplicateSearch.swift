import CryptoKit
import Foundation

/// Finds identical files with a fixed memory ceiling, however many files there are — the way
/// databases join tables bigger than memory ("Grace hash join"). Identical files always have
/// the same size, so the file list is written to disk split by size into partitions, and each
/// partition is read, grouped and let go before the next. A copy is never lost between
/// partitions: both files of a pair fall into the same one. A partition too big for the
/// ceiling (thousands of files of one size) is split again, on disk, by the first block of
/// the files and then by their whole contents.
///
/// The groups found go to a results file; the list reads only its first groups, and the
/// removal goes through it one group at a time. Everything lives in a temporary folder,
/// removed when the search is let go.
public final class DuplicateSearch: @unchecked Sendable {
    public struct Summary: Sendable {
        public var groups = 0
        public var files = 0
        /// Space freed by keeping one file per group.
        public var bytes: Int64 = 0
        public var stopped = false
        /// Fingerprints taken from the index instead of reading the file.
        public var reused = 0
        /// Fingerprints read from disk (new or changed files, or no index).
        public var read = 0
    }

    public let folder: URL
    /// Largest partition read into memory at once (its file on disk, about the same in memory).
    let budget: Int
    private var partitions: [Writer]
    private(set) public var added = 0
    private(set) public var summary = Summary()
    private let results: Writer
    /// Where each group starts in the results file, to show the biggest first.
    private var index: [(size: Int64, offset: UInt64, count: Int32)] = []
    private static let headSize = 64 * 1024
    /// Fingerprints of earlier searches, so unchanged files are not read again.
    private let contentIndex: ContentIndex?
    /// The folder searched: index entries under it that this search did not meet are gone.
    private let root: String?

    /// With an index, the partitions are the index's own (one partition of the search is one of
    /// the index), so each can be written back, and cleaned, as soon as it is done.
    public init(budget: Int = 32 << 20, partitions: Int = 64, index: ContentIndex? = nil, root: String? = nil) throws {
        let partitions = index == nil ? partitions : ContentIndex.partitions
        self.contentIndex = index
        self.root = root.map(Self.realPath)
        Self.removeLeftovers()
        // The process number in the name tells, later, whether its owner is still running.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "achai-duplicados-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        folder = dir
        self.budget = budget
        self.partitions = try (0..<partitions).map { try Writer(dir.appendingPathComponent("p\($0)")) }
        results = try Writer(dir.appendingPathComponent("grupos"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Folders of searches whose Acha.i ended without cleaning up (force quit, crash): they
    /// can hold hundreds of MB. Those of a running Acha.i, this one or another, stay.
    static func removeLeftovers() {
        let temp = FileManager.default.temporaryDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []
        for name in names where name.hasPrefix("achai-duplicados-") {
            let parts = name.split(separator: "-")
            // Older folders had no process number: nobody is using them any more.
            let owner = parts.count > 2 ? pid_t(parts[2]) : nil
            if let owner, kill(owner, 0) == 0 || errno == EPERM { continue }
            try? FileManager.default.removeItem(at: temp.appendingPathComponent(name))
        }
    }

    // MARK: Listing

    /// A file to compare. Empty files are never duplicates of anything worth removing.
    public func add(_ path: String, size: Int64) {
        guard size > 0 else { return }
        added += 1
        partitions[Int(Self.mix(UInt64(bitPattern: size)) % UInt64(partitions.count))]
            .write(Record(size: size, key: [], path: path))
    }

    // MARK: Comparing

    /// Goes through the partitions one by one. `progress` gets how many files were gone
    /// through. Stops early, with `summary.stopped`, when the Task is cancelled.
    @discardableResult
    public func run(progress: (Int) -> Void = { _ in }) -> Summary {
        partitions.forEach { $0.close() }
        contentIndex?.gate.lock()
        defer { contentIndex?.gate.unlock() }
        var done = 0
        for partition in partitions {
            if Task.isCancelled { summary.stopped = true; break }
            // Temporary system objects (open files, paths) are let go after each partition, or
            // a long run keeps them all until it ends.
            done += autoreleasepool { process(partition.url, level: 0) }
            // Cleaned only after a partition went all the way: a stop halfway leaves entries not
            // yet met that are still good.
            contentIndex?.flush(prune: Task.isCancelled ? nil : root)
            try? FileManager.default.removeItem(at: partition.url)
            progress(done)
        }
        results.flush()
        return summary
    }

    /// Most files of one key compared in memory at once: past it, the group is split again on
    /// disk by the next key. A partition small on disk can still hold 200,000 files of one
    /// size, and comparing them together took 400 MB.
    private var maxInMemory: Int { max(64, budget / 1024) }

    /// Reads one partition (or splits it again when it is too big) and writes its groups.
    /// Level 0: same size. 1: same size and first block. 2: same size and whole contents.
    /// Returns how many files it went through.
    private func process(_ file: URL, level: Int) -> Int {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if bytes > budget && level < 2 {
            return split(file, level: level)
        }
        guard let data = try? Data(contentsOf: file) else { return 0 }
        var records: [Record] = []
        Reader.parse(data) { records.append($0) }
        var byKey: [Data: [Int]] = [:]
        for (i, r) in records.enumerated() { byKey[r.groupKey, default: []].append(i) }
        var tooMany: [Int] = [], candidates: [Int] = []
        for members in byKey.values where members.count > 1 {
            if level < 2 && members.count > maxInMemory { tooMany += members } else { candidates += members }
        }
        // All candidates of the partition are read together, not group by group (groups are
        // mostly two or three files: nothing to put in order within them).
        if !candidates.isEmpty, !Task.isCancelled {
            autoreleasepool { compare(candidates.map { records[$0] }, level: level) }
        }
        if !tooMany.isEmpty {
            spill(level: level) { each in tooMany.forEach { each(records[$0]) } }
        }
        return records.count
    }

    /// Compares, in memory, files that share this level's key with another, and writes the
    /// groups found: the first block where it was not compared yet, then the whole contents
    /// of files bigger than that block.
    private func compare(_ files: [Record], level: Int) {
        var current = files
        if level == 0 {
            current = keyed(current, whole: false)
        }
        var needWhole: [Record] = []
        for group in Self.grouped(current) {
            if level == 2 || group[0].size <= Int64(Self.headSize) {
                emit(group.map(\.path), size: group[0].size)
            } else {
                needWhole += group
            }
        }
        if !needWhole.isEmpty, !Task.isCancelled {
            for group in Self.grouped(keyed(needWhole, whole: true)) {
                emit(group.map(\.path), size: group[0].size)
            }
        }
    }

    /// The records with their key replaced by the fingerprint of the file's first block (or of
    /// all of it): from the index when the file is unchanged, else read — in the best order for
    /// the disk. Unreadable files are left out rather than called duplicates.
    private func keyed(_ records: [Record], whole: Bool) -> [Record] {
        var out = [Record?](repeating: nil, count: records.count)
        var prints = [Fingerprint?](repeating: nil, count: records.count)
        var toRead: [Int] = []
        for (i, r) in records.enumerated() {
            if let contentIndex, let print = Fingerprint.of(r.path) {
                prints[i] = print
                if let e = contentIndex.entry(r.path, size: r.size, now: print), let k = whole ? e.whole : e.head {
                    out[i] = Record(size: r.size, key: [UInt8](k), path: r.path)
                    continue
                }
            }
            toRead.append(i)
        }
        summary.reused += records.count - toRead.count
        summary.read += toRead.count
        let keys = ReadOrder.keys(of: toRead.map { records[$0].path }, whole ? Self.fullHash : Self.headHash)
        for (j, i) in toRead.enumerated() {
            guard let k = keys[j] else { continue }
            let r = records[i]
            out[i] = Record(size: r.size, key: [UInt8](k), path: r.path)
            // The fingerprint was taken before reading: a file changed meanwhile will not match
            // it next time, and is read again.
            if let print = prints[i] {
                contentIndex?.store(r.path, print: print, head: whole ? nil : k, whole: whole ? k : nil)
            }
        }
        return out.compactMap { $0 }
    }

    /// Records sharing size and key, two or more each.
    private static func grouped(_ records: [Record]) -> [[Record]] {
        var byKey: [Data: [Record]] = [:]
        for r in records { byKey[r.groupKey, default: []].append(r) }
        return byKey.values.filter { $0.count > 1 }
    }

    /// A partition bigger than the ceiling: first drop the files whose size nobody else has
    /// (most files, and they need not be read), then spill the rest by the next key.
    private func split(_ file: URL, level: Int) -> Int {
        var sizeCount: [Int64: Int32] = [:]
        if level == 0 {
            Reader.stream(file) { sizeCount[$0.size, default: 0] += 1 }
        }
        var seen = 0
        spill(level: level) { each in
            Reader.stream(file) { r in
                seen += 1
                if level == 0, sizeCount[r.size, default: 0] < 2 { return }
                each(r)
            }
        }
        return seen
    }

    /// Spreads records over smaller partitions on disk by the next key — the first block, then
    /// the whole contents — and goes through each of them.
    private func spill(level: Int, feed: ((Record) -> Void) -> Void) {
        let parts = 16
        let sub = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sub) }
        guard let writers = try? (0..<parts).map({ try Writer(sub.appendingPathComponent("p\($0)")) }) else { return }
        // Read in batches, each in the best order for the disk.
        var pending: [Record] = []
        func drain() {
            autoreleasepool {
                for r in keyed(pending, whole: level != 0) {
                    let bucket = Self.mix(UInt64(bitPattern: r.size) ^ r.key.prefix(8).reduce(0) { $0 << 8 | UInt64($1) })
                    writers[Int(bucket % UInt64(parts))].write(r)
                }
            }
            pending.removeAll(keepingCapacity: true)
        }
        feed { r in
            if Task.isCancelled { return }
            pending.append(r)
            if pending.count >= 4096 { drain() }
        }
        if !Task.isCancelled { drain() }
        writers.forEach { $0.close() }
        for w in writers where !Task.isCancelled {
            _ = autoreleasepool { process(w.url, level: level + 1) }
        }
    }

    // MARK: Results

    /// A group of identical files, written to the results file.
    public func addGroup(_ group: [URL]) {
        guard group.count > 1, let first = group.first else { return }
        let size = Int64((try? first.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        emit(group.map(\.path), size: size)
    }

    /// Finishes writing groups added with `addGroup`.
    public func finish() {
        partitions.forEach { $0.close() }
        results.flush()
    }

    private func emit(_ group: [String], size: Int64) {
        let paths = group.sorted()
        index.append((size, results.offset, Int32(paths.count)))
        results.writeGroup(size: size, paths: paths)
        summary.groups += 1
        summary.files += paths.count
        summary.bytes += size * Int64(paths.count - 1)
    }

    /// Every group, read from disk one at a time.
    public func groups() -> AnySequence<[URL]> {
        let url = results.url
        return AnySequence { GroupIterator(url: url) }
    }

    /// The biggest groups, until they add up to `rows` files — what the list shows.
    public func firstGroups(rows: Int) -> [[URL]] {
        guard let handle = try? FileHandle(forReadingFrom: results.url) else { return [] }
        defer { try? handle.close() }
        var out: [[URL]] = []
        var total = 0
        for entry in index.sorted(by: { $0.size > $1.size }) where total < rows {
            try? handle.seek(toOffset: entry.offset)
            guard let data = try? handle.read(upToCount: 12),
                  data.count == 12 else { continue }
            let count = Int(data.loadLE(UInt32.self, at: 0))
            var paths: [URL] = []
            for _ in 0..<count {
                guard let len = try? handle.read(upToCount: 4), len.count == 4,
                      let bytes = try? handle.read(upToCount: Int(len.loadLE(UInt32.self, at: 0))) else { break }
                paths.append(URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self)))
            }
            out.append(paths)
            total += paths.count
        }
        return out
    }

    // MARK: Keys

    @Sendable static func headHash(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        Duplicates.skipCache(handle)
        let head: Data?
        do { head = try handle.read(upToCount: headSize) } catch { return nil }
        return Data(SHA256.hash(data: head ?? Data()))
    }

    @Sendable static func fullHash(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        Duplicates.skipCache(handle)
        var hasher = SHA256()
        while true {
            // read() answers nil at the end of the file; only a thrown error means unreadable.
            let chunk: Data?
            do { chunk = try handle.read(upToCount: 1 << 20) } catch { return nil }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize())
    }

    /// A folder by the name the walk reports for what is inside it: /private/var/… for /var/…,
    /// the target for a link. (URL's resolvingSymlinksInPath drops /private, and then no path
    /// of the walk starts with it.)
    public static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Spreads numbers evenly over the partitions (splitmix64).
    static func mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - On-disk records

/// One file in a partition: its size, the key it was grouped by so far (empty, or a 32-byte
/// hash), and its path. On disk: size (8 bytes), key length (1), key, path length (4), path.
struct Record {
    let size: Int64
    let key: [UInt8]
    let path: String

    var groupKey: Data {
        var d = Data(count: 8)
        d.withUnsafeMutableBytes { $0.storeBytes(of: size.littleEndian, as: Int64.self) }
        return d + key
    }
}

/// Appends records to a file through a buffer, so the disk sees few large writes.
final class Writer {
    let url: URL
    private let handle: FileHandle
    private var buffer = Data()
    private var written: UInt64 = 0
    private var closed = false

    /// Where the next byte will go in the file.
    var offset: UInt64 { written + UInt64(buffer.count) }

    init(_ url: URL) throws {
        self.url = url
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    deinit { close() }

    func write(_ r: Record) {
        let path = Array(r.path.utf8)
        append(r.size)
        buffer.append(UInt8(r.key.count))
        buffer.append(contentsOf: r.key)
        append(UInt32(path.count))
        buffer.append(contentsOf: path)
        if buffer.count >= 64 * 1024 { flush() }
    }

    /// A group in the results file: count (4), size (8), then each path (length 4 + bytes).
    func writeGroup(size: Int64, paths: [String]) {
        append(UInt32(paths.count))
        append(size)
        for p in paths {
            let bytes = Array(p.utf8)
            append(UInt32(bytes.count))
            buffer.append(contentsOf: bytes)
        }
        if buffer.count >= 64 * 1024 { flush() }
    }

    private func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { buffer.append(contentsOf: $0) }
    }

    func flush() {
        guard !buffer.isEmpty, !closed else { return }
        try? handle.write(contentsOf: buffer)
        written += UInt64(buffer.count)
        buffer.removeAll(keepingCapacity: true)
    }

    func close() {
        guard !closed else { return }
        flush()
        try? handle.close()
        closed = true
    }
}

/// Reads records back, a megabyte at a time for big files.
enum Reader {
    static func parse(_ data: Data, _ each: (Record) -> Void) {
        var at = 0
        while let (r, next) = record(in: data, at: at) {
            each(r)
            at = next
        }
    }

    static func stream(_ url: URL, _ each: (Record) -> Void) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        var pending = Data()
        while true {
            guard let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            pending.append(chunk)
            var at = 0
            while let (r, next) = record(in: pending, at: at) {
                each(r)
                at = next
            }
            pending = Data(pending[pending.startIndex.advanced(by: at)...])
        }
    }

    /// The record starting at `at`, and where the next one starts; nil if it is not all there.
    static func record(in data: Data, at: Int) -> (Record, Int)? {
        let base = data.startIndex + at
        guard data.endIndex - base >= 9 else { return nil }
        let size = data.loadLE(Int64.self, at: at)
        let keyLength = Int(data[base + 8])
        guard data.endIndex - base >= 9 + keyLength + 4 else { return nil }
        let key = [UInt8](data[(base + 9)..<(base + 9 + keyLength)])
        let pathLength = Int(data.loadLE(UInt32.self, at: at + 9 + keyLength))
        let start = base + 13 + keyLength
        guard data.endIndex - start >= pathLength else { return nil }
        let path = String(decoding: data[start..<(start + pathLength)], as: UTF8.self)
        return (Record(size: size, key: key, path: path), at + 13 + keyLength + pathLength)
    }
}

/// Goes through the results file one group at a time.
struct GroupIterator: IteratorProtocol {
    private let handle: FileHandle?
    private var pending = Data()
    private var done = false

    init(url: URL) {
        handle = try? FileHandle(forReadingFrom: url)
    }

    mutating func next() -> [URL]? {
        while !done {
            if let (group, used) = Self.group(in: pending) {
                pending = Data(pending[pending.startIndex.advanced(by: used)...])
                return group
            }
            guard let chunk = try? handle?.read(upToCount: 1 << 20), !chunk.isEmpty else {
                done = true
                try? handle?.close()
                break
            }
            pending.append(chunk)
        }
        return nil
    }

    static func group(in data: Data) -> ([URL], Int)? {
        guard data.count >= 12 else { return nil }
        let count = Int(data.loadLE(UInt32.self, at: 0))
        var at = 12
        var urls: [URL] = []
        for _ in 0..<count {
            guard data.count - at >= 4 else { return nil }
            let length = Int(data.loadLE(UInt32.self, at: at))
            guard data.count - at - 4 >= length else { return nil }
            let start = data.startIndex + at + 4
            urls.append(URL(fileURLWithPath: String(decoding: data[start..<(start + length)], as: UTF8.self)))
            at += 4 + length
        }
        return (urls, at)
    }
}

extension Data {
    /// A little-endian integer at `offset` from the start, wherever the bytes are aligned.
    func loadLE<T: FixedWidthInteger>(_: T.Type, at offset: Int) -> T {
        var value: T = 0
        Swift.withUnsafeMutableBytes(of: &value) { dest in
            _ = self.copyBytes(to: dest, from: (startIndex + offset)..<(startIndex + offset + MemoryLayout<T>.size))
        }
        return T(littleEndian: value)
    }
}
