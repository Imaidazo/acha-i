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
    /// nil until the folder has been opened once.
    private(set) var children: [FolderNode]?

    init(url: URL, name: String? = nil, isVolume: Bool = false) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.isVolume = isVolume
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
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsInternalKey]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls
            .map { url -> (FolderNode, Bool) in
                let v = try? url.resourceValues(forKeys: Set(keys))
                let name = v?.volumeLocalizedName ?? url.lastPathComponent
                return (FolderNode(url: url, name: name, isVolume: true), v?.volumeIsInternal ?? false)
            }
            .sorted { $0.1 && !$1.1 }
            .map(\.0)
    }
}
