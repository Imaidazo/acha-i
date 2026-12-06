import Foundation
import IOKit

/// In what order, and how many at once, to read many files on one disk. On a spinning disk the
/// head pays ~10 ms per jump, so files are read one at a time in the order they lie on the
/// platter, sweeping one way (the "elevator" of disk schedulers) — files of one folder can be
/// spread over 12 GB of it. A solid-state disk answers many reads at once, so they go in
/// parallel. A disk that does not say what it is (behind a USB bridge, like the Seagate
/// Portable) is taken as spinning: that order never makes things worse.
enum ReadOrder {
    case physical
    case parallel
    /// The order the files came in, one at a time (for measuring; ACHAI_LEITURA=pastas).
    case asListed

    /// For the disk `path` is on; asked once per disk.
    static func forFile(_ path: String) -> ReadOrder {
        switch ProcessInfo.processInfo.environment["ACHAI_LEITURA"] {
        case "pastas": return .asListed
        case "fisica": return .physical
        case "paralela": return .parallel
        default: break
        }
        var info = stat()
        guard stat(path, &info) == 0 else { return .physical }
        lock.lock(); defer { lock.unlock() }
        if let known = byDevice[info.st_dev] { return known }
        let order: ReadOrder = isSolidState(path) ? .parallel : .physical
        byDevice[info.st_dev] = order
        return order
    }

    nonisolated(unsafe) private static var byDevice: [dev_t: ReadOrder] = [:]
    private static let lock = NSLock()

    /// What the disk says about itself ("Medium Type"), found up the chain from its volume.
    static func isSolidState(_ path: String) -> Bool {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return false }
        let device = withUnsafePointer(to: &fs.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        guard device.hasPrefix("/dev/") else { return false }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault,
                                                IOBSDNameMatching(kIOMainPortDefault, 0, String(device.dropFirst(5))))
        for _ in 0..<40 where entry != 0 {
            if let traits = IORegistryEntryCreateCFProperty(entry, "Device Characteristics" as CFString,
                                                            kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let medium = traits["Medium Type"] as? String {
                IOObjectRelease(entry)
                return medium == "Solid State"
            }
            var parent: io_registry_entry_t = 0
            let found = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS
            IOObjectRelease(entry)
            entry = found ? parent : 0
        }
        if entry != 0 { IOObjectRelease(entry) }
        return false
    }

    /// Where the file starts on the disk (asked of the file system, ~0.04 ms); files that do not
    /// say go last.
    static func physicalOffset(_ path: String) -> Int64 {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return .max }
        defer { close(fd) }
        var where_ = log2phys(l2p_flags: 0, l2p_contigbytes: 1, l2p_devoffset: 0)
        return fcntl(fd, F_LOG2PHYS_EXT, &where_) == 0 ? where_.l2p_devoffset : .max
    }

    /// `key` of every path, read in the best order for their disk. Same answers as reading them
    /// one by one in any order; only the time changes.
    static func keys(of paths: [String], order: ReadOrder? = nil, _ key: @Sendable (URL) -> Data?) -> [Data?] {
        guard let first = paths.first else { return [] }
        var out = [Data?](repeating: nil, count: paths.count)
        switch order ?? forFile(first) {
        case .asListed:
            for (i, p) in paths.enumerated() { out[i] = autoreleasepool { key(URL(fileURLWithPath: p)) } }
        case .physical:
            // Asked once per file, before sorting — not once per comparison.
            let offsets = paths.map(physicalOffset)
            let order = paths.indices.sorted { offsets[$0] < offsets[$1] }
            for i in order { out[i] = autoreleasepool { key(URL(fileURLWithPath: paths[i])) } }
        case .parallel:
            let workers = min(8, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
            out.withUnsafeMutableBufferPointer { buffer in
                // Each worker writes only its own slots: no two touch the same one.
                nonisolated(unsafe) let slots = buffer
                DispatchQueue.concurrentPerform(iterations: workers) { w in
                    for i in stride(from: w, to: paths.count, by: workers) {
                        slots[i] = autoreleasepool { key(URL(fileURLWithPath: paths[i])) }
                    }
                }
            }
        }
        return out
    }
}
