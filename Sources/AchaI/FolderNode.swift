import Foundation
import Observation

/// A disk or folder in the sidebar tree. Its subfolders are read only when it is expanded, and
/// off the main thread: reading a protected folder can block on a macOS permission prompt, and
/// the window must not freeze meanwhile.
@MainActor
@Observable
final class FolderNode: Identifiable, Hashable {
    let url: URL
    let name: String
    let isVolume: Bool
    /// A disk the user can eject (external, removable, disk image, network).
    let isEjectable: Bool
    /// SF Symbol for favorites; nil for disks and ordinary folders.
    let symbol: String?
    /// nil until the folder has been opened once.
    private(set) var children: [FolderNode]?
    /// The tree version its subfolders were read at (see SearchModel.treeVersion).
    var readAt = -1

    init(url: URL, name: String? = nil, isVolume: Bool = false, isEjectable: Bool = false, symbol: String? = nil) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.isVolume = isVolume
        self.isEjectable = isEjectable
        self.symbol = symbol
    }

    nonisolated var id: URL { url }
    nonisolated static func == (a: FolderNode, b: FolderNode) -> Bool { a.url == b.url }
    nonisolated func hash(into h: inout Hasher) { h.combine(url) }

    /// Reads the subfolders again (after a folder was created here).
    func reloadChildren() async {
        children = nil
        await loadChildren()
    }

    func loadChildren() async {
        guard children == nil else { return }
        let url = self.url
        let found = await Task.detached(priority: .userInitiated) { FolderNode.subfolders(of: url) }.value
        children = found.map { FolderNode(url: $0) }
    }

    /// Visible subfolders, sorted as Finder does. Packages (.app and the like) are files here.
    nonisolated static func subfolders(of url: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        return items
            .filter {
                let v = try? $0.resourceValues(forKeys: keys)
                return v?.isDirectory == true && v?.isPackage != true
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Mounted disks, internal first, as the roots of the tree.
    static func volumes() -> [FolderNode] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsInternalKey, .volumeIsEjectableKey,
                                      .volumeIsRemovableKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls
            .map { url -> (FolderNode, Bool) in
                let v = try? url.resourceValues(forKeys: Set(keys))
                let name = v?.volumeLocalizedName ?? url.lastPathComponent
                let isInternal = v?.volumeIsInternal ?? false
                // As in Finder: anything but the startup disk and other internal disks can be
                // ejected (external drives, pen drives, disk images, network shares).
                let ejectable = url.path != "/" && (!isInternal || v?.volumeIsEjectable == true
                    || v?.volumeIsRemovable == true || v?.volumeIsLocal == false)
                return (FolderNode(url: url, name: name, isVolume: true, isEjectable: ejectable), isInternal)
            }
            .sorted { $0.1 && !$1.1 }
            .map(\.0)
    }

    /// iCloud Drive's folder on this Mac, when iCloud Drive is turned on.
    static func iCloudDrive() -> FolderNode? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return FolderNode(url: url, name: "iCloud Drive", symbol: "icloud")
    }

    /// Settings key for a favorite ("barra.Downloads"…): the folder's name on disk, which does
    /// not change with the Mac's language.
    static func sidebarID(_ url: URL) -> String { url.lastPathComponent }

    /// Finder's usual favorites, with the names macOS shows in the Mac's language. Those turned
    /// off in Ajustes › Barra lateral are left out, unless `ignoringSettings`.
    static func favorites(ignoringSettings: Bool = false) -> [FolderNode] {
        let fm = FileManager.default
        let places: [(URL, String)] = [
            (fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0], "arrow.down.circle"),
            (URL(fileURLWithPath: "/Applications"), "a.square"),
            (fm.urls(for: .desktopDirectory, in: .userDomainMask)[0], "menubar.dock.rectangle"),
            (fm.urls(for: .documentDirectory, in: .userDomainMask)[0], "doc"),
            (fm.urls(for: .moviesDirectory, in: .userDomainMask)[0], "film"),
            (fm.urls(for: .picturesDirectory, in: .userDomainMask)[0], "photo"),
            (fm.urls(for: .musicDirectory, in: .userDomainMask)[0], "music.note"),
        ]
        return places
            .filter { fm.fileExists(atPath: $0.0.path) }
            .filter { ignoringSettings || Pref.bool(Pref.sidebar(sidebarID($0.0)), default: true) }
            .map { FolderNode(url: $0.0, name: fm.displayName(atPath: $0.0.path), symbol: $0.1) }
    }
}
