import AchaiCore
import AppKit
import CoreServices
import Observation

/// Keeps the tag index complete, so a tag in the sidebar can be answered by the index alone.
///
/// - Once per place (the home folder, each external disk) the disk is read for every tag.
/// - From then on it follows macOS's journal of file changes (FSEvents, the same one Finder
///   and Time Machine use): a tag added or removed by any app, Finder included, updates the
///   index.
/// - While Acha.i is closed the journal keeps recording; on the next launch it is read from
///   where it stopped. If macOS no longer has that part of the journal, the place is read again.
@MainActor
@Observable
final class TagWatcher {
    static let shared = TagWatcher()

    /// Places being read for the first time (or again).
    private(set) var building: Set<String> = []
    private var indexedRoots: Set<String>
    private var lastEventID: FSEventStreamEventId
    @ObservationIgnored private var stream: FSEventStreamRef?
    @ObservationIgnored private var pendingSave: DispatchWorkItem?

    private static let rootsKey = "etiquetasLugares"
    private static let eventKey = "etiquetasEvento"

    private init() {
        indexedRoots = Set(Pref.defaults.stringArray(forKey: TagWatcher.rootsKey) ?? [])
        lastEventID = UInt64(Pref.defaults.string(forKey: TagWatcher.eventKey) ?? "") ?? 0
    }

    /// The home folder and the external disks mounted now.
    var roots: [URL] {
        [FileManager.default.homeDirectoryForCurrentUser]
            + FolderNode.volumes().map(\.url).filter { $0.path != "/" }
    }

    /// The index can answer for every place.
    var ready: Bool {
        building.isEmpty && roots.allSatisfy { indexedRoots.contains($0.path) }
    }

    /// At launch and whenever a disk comes or goes.
    func start() {
        let places = roots
        for root in places where !indexedRoots.contains(root.path) { build(root) }
        listen(to: places)
    }

    private func build(_ root: URL) {
        guard !building.contains(root.path) else { return }
        building.insert(root.path)
        // Changes made while reading are replayed from this point afterwards.
        let startedAt = FSEventsGetCurrentEventId()
        Task.detached(priority: .utility) {
            var found: [String: [String]] = [:]
            Scanner.scan(root: root, pattern: AchaiCore.Pattern("*")!, options: ScanOptions(readTags: true)) {
                if !$0.tags.isEmpty { found[$0.url.path] = $0.tags }
            }
            await TagWatcher.shared.finishBuild(root, found: found, startedAt: startedAt)
        }
    }

    private func finishBuild(_ root: URL, found: [String: [String]], startedAt: FSEventStreamEventId) {
        TagStore.shared.rebuild(under: root, with: found)
        building.remove(root.path)
        indexedRoots.insert(root.path)
        if lastEventID == 0 || startedAt < lastEventID { lastEventID = startedAt }
        save()
    }

    // MARK: The journal

    private func listen(to places: [URL]) {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        let since = lastEventID == 0 ? FSEventStreamEventId(kFSEventStreamEventIdSinceNow) : lastEventID
        let callback: FSEventStreamCallback = { _, _, count, paths, flags, ids in
            guard let list = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            let events = (0..<count).map { (list[$0], flags[$0], ids[$0]) }
            MainActor.assumeIsolated { TagWatcher.shared.handle(events) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                                             | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, callback, nil, places.map(\.path) as CFArray, since, 1.0, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    private func handle(_ events: [(String, FSEventStreamEventFlags, FSEventStreamEventId)]) {
        let lost = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                          | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
        let touched = UInt32(kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemRenamed
                             | kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved)
        for (path, flags, id) in events {
            if flags & lost != 0 {
                // The journal skipped something: read that place again.
                if let root = roots.first(where: { path == $0.path || path.hasPrefix($0.path + "/") }) {
                    indexedRoots.remove(root.path)
                    build(root)
                }
            } else if flags & touched != 0 {
                check(URL(fileURLWithPath: path))
            }
            if id > lastEventID && flags & UInt32(kFSEventStreamEventFlagHistoryDone) == 0 { lastEventID = id }
        }
        save()
    }

    /// One file's tags may have changed (or it was created, renamed, removed).
    private func check(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            if !Trash.contains(url) { TagStore.shared.learn(url) } else { TagStore.shared.forget(url) }
        } else {
            TagStore.shared.forget(url)
        }
    }

    /// Saved at most every 2 seconds. (Waiting for 2 quiet seconds never happened: the
    /// journal hardly ever stops, so nothing was ever saved.)
    private func save() {
        guard pendingSave == nil else { return }
        let work = DispatchWorkItem {
            Pref.defaults.set(Array(TagWatcher.shared.indexedRoots), forKey: TagWatcher.rootsKey)
            Pref.defaults.set(String(TagWatcher.shared.lastEventID), forKey: TagWatcher.eventKey)
            TagWatcher.shared.pendingSave = nil
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }
}
