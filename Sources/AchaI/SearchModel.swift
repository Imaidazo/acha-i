import AchaiCore
import AppKit
import Foundation
import Observation

/// One line of the result list.
/// Totals of a duplicates search, over every group.
struct DuplicateTotals: Sendable {
    var groups = 0
    var files = 0
    var bytes: Int64 = 0
}

struct Row: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let folder: String
    let isDirectory: Bool
    let size: Int64
    let modified: Date
    /// For Visualizar › Ordenar por › Tipo: the extension, as a sortable kind.
    var kind: String { isDirectory ? "" : url.pathExtension.lowercased() }
    /// Duplicates view: which group of identical files this belongs to (1, 2, …).
    var group = 0
    /// Finder tags.
    var tags: [String] = []

    var id: URL { url }

    init(_ m: Match) {
        url = m.url
        name = m.name
        folder = m.url.deletingLastPathComponent().path
        isDirectory = m.isDirectory
        size = m.size ?? -1
        modified = m.modified ?? .distantPast
        tags = Tags.of(m.url)
    }

    static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .tagNamesKey]

    /// Reads the item's details from disk.
    init(url: URL) {
        let v = try? url.resourceValues(forKeys: Set(Row.keys))
        self.init(Match(
            url: url,
            isDirectory: (v?.isDirectory ?? false) && !(v?.isPackage ?? false),
            size: v?.fileSize.map(Int64.init),
            modified: v?.contentModificationDate))
    }

    /// A folder's visible contents (hidden ones too when asked).
    static func list(_ folder: URL, includeHidden: Bool) -> [Row] {
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: options)) ?? []
        return items.map(Row.init(url:))
    }
}

enum ViewMode: String, CaseIterable, Identifiable {
    case icons, list, columns
    var id: Self { self }
    var title: String {
        switch self { case .icons: String(localized: "Ícones"); case .list: String(localized: "Lista"); case .columns: String(localized: "Colunas") }
    }
    var symbol: String {
        switch self { case .icons: "square.grid.2x2"; case .list: "list.bullet"; case .columns: "rectangle.split.3x1" }
    }
}

/// Windows shown inside Acha.i (never Finder's panels).
enum Sheet: Identifiable {
    case pickFolder(FileOps.Mode, [URL])
    case info(URL)
    case createFolder(URL)
    case goToFolder
    case connectToServer
    case network
    case diskBusy(URL, String, [DiskHolder], refused: Bool)
    /// Renaming something not in the list (a folder of the sidebar tree).
    case rename(URL)

    var id: String {
        switch self {
        case .pickFolder(let mode, let urls): "pick-\(mode)-\(urls.count)"
        case .info(let url): "info-\(url.path)"
        case .createFolder(let url): "create-\(url.path)"
        case .rename(let url): "rename-\(url.path)"
        case .goToFolder: "goto"
        case .connectToServer: "connect"
        case .network: "network"
        case .diskBusy(let url, _, let holders, let refused): "busy-\(url.path)-\(holders.count)-\(refused)"
        }
    }
}

/// The macOS Trash: one folder per disk. Acha.i shows them together as "Lixeira".
enum Trash {
    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")

    static func folders() -> [URL] {
        let uid = getuid()
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return [home] + volumes
            .filter { $0.path != "/" }
            .map { $0.appendingPathComponent(".Trashes/\(uid)") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func contains(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return folders().contains { path.hasPrefix($0.standardizedFileURL.path + "/") }
    }
}

/// Sorts as asked; with Ajustes › "pastas no topo", folders come first when sorting by name.
func sorted(_ rows: [Row], _ order: [KeyPathComparator<Row>]) -> [Row] {
    let byOrder = rows.sorted(using: order)
    guard Pref.bool(Pref.foldersFirst, default: false), order.first?.keyPath == \Row.name else { return byOrder }
    return byOrder.filter(\.isDirectory) + byOrder.filter { !$0.isDirectory }
}

/// The name as shown: with every extension (Ajustes › Avançado), or as Finder shows it.
func shownName(_ url: URL) -> String {
    Pref.bool(Pref.showAllExtensions, default: true) ? url.lastPathComponent : FileManager.default.displayName(atPath: url.path)
}

func isFolder(_ url: URL) -> Bool {
    let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
    return v?.isDirectory == true && v?.isPackage != true
}

/// What the right-hand panel shows: the selected folder's contents when nothing is typed, or
/// the results of a search under it (subfolders included, like DOS `DIR /S`).
@MainActor
@Observable
final class SearchModel {
    var folder: URL?
    var query = ""
    var includeSystem = Pref.bool(Pref.includeSystemByDefault, default: false)
    var sortOrder = [KeyPathComparator(\Row.name, comparator: .localizedStandard)]
    var selection = Set<URL>()
    var viewMode = ViewMode(rawValue: Pref.defaults.string(forKey: Pref.defaultView) ?? "") ?? .list
    var sheet: Sheet?
    // View options (Visualizar), remembered between launches.
    var showPathBar = UserDefaults.standard.object(forKey: "mostrarCaminho") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showPathBar, forKey: "mostrarCaminho") }
    }
    var showStatusBar = UserDefaults.standard.object(forKey: "mostrarEstado") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showStatusBar, forKey: "mostrarEstado") }
    }
    /// Thumbnail size in the icon view (Visualizar › Aumentar/Diminuir ícones).
    var iconSize = UserDefaults.standard.object(forKey: "tamanhoIcones") as? Double ?? 64 {
        didSet { UserDefaults.standard.set(iconSize, forKey: "tamanhoIcones") }
    }
    /// Ir › Pastas recentes, newest first.
    private(set) var recentFolders: [URL] =
        (UserDefaults.standard.stringArray(forKey: "pastasRecentes") ?? []).map { URL(fileURLWithPath: $0) }

    /// Folders opened in the sidebar tree (it follows the folder on screen).
    var treeExpanded: Set<URL> = []

    /// The item whose name is being edited in place (Enter, as in Finder).
    var editingURL: URL?
    /// Column view: the item picked in each column, left to right.
    var columnPath: [URL] = []
    /// Bumped when the disk changes under the folder on screen; columns reload on it.
    private(set) var refreshToken = 0
    /// Goes up when folders were renamed, moved, created or thrown away here: open folders of the
    /// sidebar tree read their subfolders again.
    private(set) var treeVersion = 0

    private(set) var rows: [Row] = []
    private(set) var searching = false
    private(set) var isSearchResult = false
    /// The list shows groups of identical files.
    private(set) var isDuplicates = false
    /// Duplicates view: files left out because they belong to a project or a backup.
    private(set) var protectedLeftOut = 0
    /// Duplicates view: every group found, kept on disk. The list shows only the first ones.
    private var duplicateSearch: DuplicateSearch?
    /// Duplicates view: totals over every group, not just the rows on screen.
    private(set) var duplicateTotals = DuplicateTotals()
    /// "Remover todos os duplicados" is running (it can be stopped).
    private(set) var removing = false
    private var removalTask: Task<Void, Never>?
    /// Shown while a long job runs ("Comparando 1.234 arquivos…").
    private(set) var progressText: String?
    private(set) var examined = 0
    private(set) var unreadable = 0
    private(set) var unreadablePaths: [String] = []
    /// Of those, the ones Full Disk Access would open.
    private(set) var unreadableByPrivacy = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var wasStopped = false
    /// The pattern that produced `rows`, shown in the status line.
    private(set) var lastPattern = ""
    /// A copy, move or trash is running (the status line says which).
    private(set) var busy: String?

    private var task: Task<Void, Never>?
    private var generation = 0
    private var history: [URL] = []
    private var forwardStack: [URL] = []
    /// Selected once the folder listing arrives ("Ir para a pasta", after paste…).
    private var pendingSelection: URL?
    private var watcher: FolderWatcher?
    /// ⌘X only marks; the files move on ⌘V. Valid while the pasteboard still holds that cut.
    /// Shared by every window: cut in one, paste in another, and the files move.
    @MainActor private static var cut: (urls: Set<URL>, changeCount: Int)?

    var isTrash: Bool { folder == Trash.home }
    var canGoBack: Bool { !history.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { folder.map { $0.path != "/" && !isTrash } ?? false }

    /// The item the footer path and the preview describe: the single selected item, otherwise
    /// the folder being shown.
    var focusURL: URL? {
        selection.count == 1 ? selection.first : folder
    }

    /// Where "Nova pasta" and "Colar" put things: in columns, the deepest open folder.
    var targetFolder: URL? {
        if isTrash { return nil }
        if viewMode == .columns, !isSearchResult, let last = columnPath.last {
            return isFolder(last) ? last : last.deletingLastPathComponent()
        }
        return folder
    }

    var totalSize: Int64 { rows.reduce(0) { $0 + max($1.size, 0) } }

    /// The lists draw at most this many rows: each drawn row costs the window time, and with
    /// tens of thousands it stopped answering (05/12/2026). Actions still cover every row.
    nonisolated static let shownLimit = 5_000
    var shownRows: ArraySlice<Row> { rows.prefix(SearchModel.shownLimit) }

    /// Duplicates view: space freed by keeping one file per group.
    var duplicateSavings: (groups: Int, bytes: Int64) { (duplicateTotals.groups, duplicateTotals.bytes) }

    /// Called when the folder, the option or the typed text is submitted.
    func run() {
        isDuplicates = false
        duplicateSearch = nil
        let text = query.trimmingCharacters(in: .whitespaces)
        if let pattern = AchaiCore.Pattern(text), !isTrash {
            search(pattern, text: text)
        } else {
            listFolder()
        }
    }

    // MARK: Navigation

    /// Shows `url`'s contents, clearing the search. Remembered for "Voltar".
    func navigate(to url: URL, remember: Bool = true) {
        if remember, let current = folder, current != url {
            history.append(current)
            forwardStack.removeAll()
        }
        folder = url
        query = ""
        selection = []
        columnPath = []
        // Leaving the folder drops a rename that was started and not used.
        editingURL = nil
        addRecent(url)
        watch(url)
        run()
    }

    private func addRecent(_ url: URL) {
        guard url != Trash.home else { return }
        recentFolders.removeAll { $0 == url }
        recentFolders.insert(url, at: 0)
        recentFolders = Array(recentFolders.prefix(10))
        UserDefaults.standard.set(recentFolders.map(\.path), forKey: "pastasRecentes")
    }

    /// Ir › Ir para a pasta…: just the folder's name is enough ("Documentos", "fotos 2025");
    /// a path ("~/…", "/Volumes/…") works too. Finder's places and the disks are matched by the
    /// name people see; any other name is looked for in the home folder and on the other disks.
    /// Returns an error message to show, or nil when the sheet can close.
    func goTo(path typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return String(localized: "Digite o nome de uma pasta.") }
        if text.contains("/") || text.hasPrefix("~") {
            let path = (text as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
                return String(localized: "Essa pasta não existe.")
            }
            sheet = nil
            let url = URL(fileURLWithPath: path)
            if isDirectory.boolValue && PathBar.isFolder(url) { navigate(to: url) } else { revealInFolder(url) }
            return nil
        }
        let places = (FolderNode.favorites() + FolderNode.volumes()).map { ($0.name, $0.url) }
            + GoPlace.all.map { ($0.name, $0.url) }
        if let place = places.first(where: { AchaiCore.Pattern.sameName($0.0, text) }) {
            sheet = nil
            navigate(to: place.1)
            return nil
        }
        sheet = nil
        findFolder(named: text)
        return nil
    }

    /// Looks for folders called `name` (case and accents ignored): one found opens it; several
    /// are listed to choose from; none is said so.
    private func findFolder(named name: String) {
        cancelRunning()
        generation += 1
        let gen = generation
        let back = folder
        rows = []
        selection = []
        searching = true
        isSearchResult = true
        lastPattern = name
        progressText = String(localized: "Procurando a pasta “\(name)”…")
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [home] + FolderNode.volumes().map(\.url).filter { $0.path != "/" }
        let options = ScanOptions(includeSystem: includeSystem)
        task = Task.detached(priority: .userInitiated) { [weak self] in
            var found: [Row] = []
            for root in roots where !Task.isCancelled {
                Scanner.scan(root: root, pattern: AchaiCore.Pattern(name) ?? AchaiCore.Pattern("*")!, options: options) {
                    if $0.isDirectory, AchaiCore.Pattern.sameName($0.name, name) { found.append(Row($0)) }
                }
            }
            await self?.finishFindFolder(found, name: name, back: back, gen: gen)
        }
    }

    private func finishFindFolder(_ found: [Row], name: String, back: URL?, gen: Int) {
        guard gen == generation else { return }
        searching = false
        progressText = nil
        task = nil
        switch found.count {
        case 0:
            Dialogs.inform(String(localized: "Nenhuma pasta chamada “\(name)” foi encontrada."))
            if let back { navigate(to: back, remember: false) }
        case 1:
            navigate(to: found[0].url)
        default:
            rows = sorted(found, sortOrder)
        }
    }

    /// Ir › Conectar ao servidor…: mounts smb://, afp://, nfs://… and opens it. macOS asks for
    /// the password itself when needed.
    func connect(to address: String) -> String? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespaces)), url.scheme != nil, url.host != nil else {
            return String(localized: "Endereço inválido. Exemplo: smb://servidor/pasta")
        }
        sheet = nil
        busy = String(localized: "Conectando a \(url.host ?? address)…")
        ServerMount.mount(url) { [weak self] mountPoint, failure in
            self?.busy = nil
            if let mountPoint {
                self?.navigate(to: mountPoint)
            } else {
                Dialogs.reportFailures([(url, failure ?? String(localized: "não foi possível conectar"))])
            }
        }
        return nil
    }

    func sort(by order: KeyPathComparator<Row>) {
        sortOrder = [order]
        resort()
    }

    // MARK: Print and share

    /// Arquivo › Imprimir (see Printing). Folders are skipped.
    func printSelection() {
        Printing.print(selectedRows().filter { !$0.isDirectory }.map(\.url))
    }

    func goBack() {
        guard let previous = history.popLast() else { return }
        if let current = folder { forwardStack.append(current) }
        navigate(to: previous, remember: false)
    }

    /// Only possible after going back, like a browser.
    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        if let current = folder { history.append(current) }
        navigate(to: next, remember: false)
    }

    func goUp() {
        guard let current = folder, canGoUp else { return }
        navigate(to: current.deletingLastPathComponent())
    }

    /// A click on the folder already on screen (in the tree): it becomes the focus again, the
    /// columns opened inside it close, and paste or new folder go there.
    func refocusRoot() {
        columnPath = []
        selection = []
    }

    /// Column view: picking `url` in column `index` drops the columns to its right. Called on
    /// every click, also on an item already selected: the last click is the focus.
    func pickInColumn(_ index: Int, _ url: URL?) {
        columnPath = Array(columnPath.prefix(index))
        if let url { columnPath.append(url) }
        selection = url.map { [$0] } ?? []
    }

    // MARK: Actions on the selection

    /// Rows for the given ids (or the selection), also for items that are not in the main
    /// list (the columns show folders of their own).
    func selectedRows(_ ids: Set<URL>? = nil) -> [Row] {
        let ids = ids ?? selection
        let known = Dictionary(rows.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.sorted { $0.path < $1.path }.map { known[$0] ?? Row(url: $0) }
    }

    /// Double click / Cmd-O: one folder opens inside Acha.i; files open in their default apps.
    func open(_ ids: Set<URL>? = nil) {
        let chosen = selectedRows(ids)
        if chosen.count == 1, let only = chosen.first, only.isDirectory {
            navigate(to: only.url)
            return
        }
        for row in chosen where !row.isDirectory {
            NSWorkspace.shared.open(row.url)
        }
    }

    /// Shows the item inside the folder that holds it, selected.
    func revealInFolder(_ url: URL) {
        pendingSelection = url
        navigate(to: url.deletingLastPathComponent())
    }

    func trash(_ ids: Set<URL>? = nil) {
        let urls = selectedRows(ids).map(\.url)
        guard !urls.isEmpty, !isTrash, refusesEssential(urls) == false else { return }
        busy = String(localized: "Movendo para a Lixeira…")
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = FileOps.trash(urls)
            // Logged in one go: one by one, each rewrite of the whole log cost ~34 ms per file.
            TrashLog.standard.record(outcome.done.map { (original: $0.0, trashed: $0.1) })
            await self?.finishOperation(outcome, removing: true)
        }
    }

    /// Lixeira › Devolver: back to where Acha.i took it from, shown there. Items thrown away by
    /// other apps have no recorded origin: their destination is asked.
    func putBack(_ ids: Set<URL>? = nil) {
        var unknown: [URL] = []
        var restored: URL?
        var failed: [(URL, String)] = []
        var returned: [URL] = []
        let items = selectedRows(ids).map(\.url)
        for (url, original) in zip(items, TrashLog.standard.originals(of: items)) {
            guard let original else { unknown.append(url); continue }
            do {
                restored = try FileOps.putBack(url, to: original)
                returned.append(url)
                if let restored { TagStore.shared.learn(restored) }
            } catch {
                failed.append((url, error.localizedDescription))
            }
        }
        TrashLog.standard.forget(returned)
        if !returned.isEmpty { treeVersion += 1 }
        if !failed.isEmpty { Dialogs.reportFailures(failed) }
        if !unknown.isEmpty {
            sheet = .pickFolder(.move, unknown)
        } else if let restored {
            revealInFolder(restored)
        }
    }

    /// Copies or moves the selection: first asks for the destination in Acha.i's own picker.
    func transfer(_ mode: FileOps.Mode, _ ids: Set<URL>? = nil) {
        let urls = selectedRows(ids).map(\.url)
        guard !urls.isEmpty else { return }
        if mode == .move, refusesEssential(urls) { return }
        sheet = .pickFolder(mode, urls)
    }

    func performTransfer(_ mode: FileOps.Mode, _ urls: [URL], to destination: URL) {
        sheet = nil
        busy = mode == .copy ? String(localized: "Copiando…") : String(localized: "Movendo…")
        // A copy into the folder it already sits in is a duplicate: keep both without asking.
        let sameFolder = urls.allSatisfy {
            $0.deletingLastPathComponent().standardizedFileURL == destination.standardizedFileURL
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let resolver = ConflictResolver()
            let outcome = FileOps.transfer(urls, to: destination, mode: mode) {
                sameFolder ? .keepBoth : resolver.ask($0)
            }
            TrashLog.standard.forget(outcome.done.map(\.0).filter(Trash.contains))
            await self?.finishOperation(outcome, removing: mode == .move, select: outcome.done.last?.1)
        }
    }

    func duplicate(_ ids: Set<URL>? = nil) {
        var failed: [(URL, String)] = []
        var last: URL?
        for row in selectedRows(ids) {
            do { last = try FileOps.duplicate(row.url) } catch { failed.append((row.url, error.localizedDescription)) }
        }
        if !failed.isEmpty { Dialogs.reportFailures(failed) }
        treeVersion += 1
        if let last, !isSearchResult { pendingSelection = last; refresh() }
    }

    /// Lixeira › Limpar: deletes for good, after confirmation, every item in the Trash of every
    /// disk.
    func emptyTrash() {
        let folders = Trash.folders()
        let count = folders.reduce(0) { total, folder in
            total + ((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?
                .filter { $0 != ".DS_Store" }.count ?? 0)
        }
        guard count > 0 else {
            Dialogs.inform(String(localized: "A Lixeira já está vazia."))
            return
        }
        guard Dialogs.confirmEmptyTrash(count: count) else { return }
        busy = String(localized: "Limpando a Lixeira…")
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcome = FileOps.emptyTrash(folders)
            TrashLog.standard.forget(outcome.done.map(\.0))
            await self?.finishOperation(outcome, removing: true)
        }
    }

    // MARK: Tags

    /// Right-click › Etiquetas, or files dropped on a tag in the sidebar.
    func toggleTag(_ tag: String, on urls: [URL]) {
        do { try Tags.toggle(tag, on: urls) } catch {
            Dialogs.reportFailures(urls.map { ($0, error.localizedDescription) })
        }
        for i in rows.indices where urls.contains(rows[i].url) { rows[i].tags = Tags.of(rows[i].url) }
        urls.forEach(TagStore.shared.learn)
        refreshToken += 1
    }

    /// Adds a tag (files dropped on it in the sidebar), without removing it from any.
    func addTag(_ tag: String, to urls: [URL]) {
        let missing = urls.filter { !Tags.has(tag, $0) }
        if !missing.isEmpty { toggleTag(tag, on: missing) }
    }

    /// A tag in the sidebar. Once the tag index is complete (TagWatcher), it alone answers, at
    /// once: each file it lists is checked on disk; none means none anywhere. Until then (the
    /// first reading of the disks is still running) the disks are searched as before.
    func findTagged(_ tag: String) {
        let title = TagCatalog.title(of: tag)
        let known = TagStore.shared.index.paths(for: tag)
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) && Tags.has(tag, $0) && !Trash.contains($0) }
        if TagWatcher.shared.ready {
            guard !known.isEmpty else {
                Dialogs.inform(String(localized: "Não há arquivos com a etiqueta “\(title)”."))
                return
            }
            cancelRunning()
            generation += 1
            selection = []
            isSearchResult = true
            lastPattern = title
            examined = known.count
            unreadable = 0
            unreadablePaths = []
            unreadableByPrivacy = 0
            wasStopped = false
            elapsed = 0
            rows = sorted(known.map(Row.init(url:)), sortOrder)
            return
        }
        cancelRunning()
        generation += 1
        let gen = generation
        selection = []
        examined = 0
        unreadable = 0
        unreadablePaths = []
        unreadableByPrivacy = 0
        wasStopped = false
        isSearchResult = true
        lastPattern = title
        rows = sorted(known.map(Row.init(url:)), sortOrder)
        searching = true
        progressText = String(localized: "O índice de etiquetas ainda está sendo preparado; desta vez a busca percorre o disco…")
        let roots = [FileManager.default.homeDirectoryForCurrentUser] + FolderNode.volumes().map(\.url).filter { $0.path != "/" }
        let options = ScanOptions(includeSystem: includeSystem, tag: tag)
        let start = Date()
        task = Task.detached(priority: .utility) { [weak self] in
            var found: [Row] = []
            var stats = ScanStats()
            for root in roots where !Task.isCancelled {
                let s = Scanner.scan(root: root, pattern: AchaiCore.Pattern("*")!, options: options) { found.append(Row($0)) }
                stats.examined += s.examined
                stats.unreadable += s.unreadable
                stats.unreadablePaths += s.unreadablePaths
                stats.privacyBlocked += s.privacyBlocked
                stats.cancelled = stats.cancelled || s.cancelled
            }
            let elapsed = Date().timeIntervalSince(start)
            await self?.finish(found.filter { !Trash.contains($0.url) }, stats: stats, elapsed: elapsed, gen: gen)
        }
    }

    // MARK: AirDrop

    /// AirDrop in the sidebar: sends the given items (or the selection) through the AirDrop
    /// window, which lists the devices nearby.
    func airDrop(_ urls: [URL]? = nil) {
        let items = urls ?? selectedRows().map(\.url)
        guard !items.isEmpty else {
            Dialogs.inform(String(localized: "Selecione os arquivos e clique em AirDrop, ou arraste-os até o AirDrop."))
            return
        }
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: items)
    }

    // MARK: Disks

    /// Ejects a disk, as Finder does. If Acha.i is showing something on that disk it steps out
    /// first, so that Acha.i itself does not keep the disk busy.
    /// `attempts`: after closing programs, a few tries a second apart let the last of them
    /// finish leaving the disk.
    func eject(_ volume: URL, name: String, attempts: Int = 1) {
        let volumePath = volume.standardizedFileURL.path
        if let current = folder?.standardizedFileURL.path,
           current == volumePath || current.hasPrefix(volumePath + "/") {
            navigate(to: FileManager.default.homeDirectoryForCurrentUser)
        }
        busy = String(localized: "Ejetando “\(name)”…")
        if Dialogs.autoConfirm { print("ejetar pedido:", Date().timeIntervalSince1970) }
        Task.detached(priority: .userInitiated) { [weak self] in
            // A program of the user's on the disk: say who at once. Asking macOS first made the
            // window wait ~8 s on a real disk (its refusal is slow) for an answer known in 0.1 s.
            if attempts == 1 {
                let holders = DiskHolder.using(volume)
                if holders.contains(where: { !$0.isSystem }) {
                    await self?.finishEject(name: name, failure: "", volume: volume, holders: holders)
                    return
                }
            }
            var failure: String?
            var holders: [DiskHolder] = []
            let image = SearchModel.diskImageDevice(mountedAt: volume)
            for attempt in 1...max(attempts, 1) {
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
                    failure = nil
                    break
                } catch {
                    // -35 ("no such volume"): an earlier request is already taking the disk out.
                    if (error as NSError).code == -35 || !SearchModel.isMounted(volume) {
                        failure = nil
                        break
                    }
                    failure = error.localizedDescription
                    if attempt < attempts { try? await Task.sleep(for: .seconds(1)) }
                }
            }
            // macOS can finish an eject a moment after refusing it: only a disk that is still
            // there counts as a failure.
            if failure != nil {
                for _ in 0..<6 where SearchModel.isMounted(volume) {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                if !SearchModel.isMounted(volume) { failure = nil }
            }
            // A disk image (.dmg) is only unmounted by the eject; Finder also releases the image
            // itself, so it does not stay attached until the next restart.
            if failure == nil, let image {
                SearchModel.run("/usr/bin/hdiutil", ["detach", image, "-quiet"])
            }
            if failure != nil { holders = DiskHolder.using(volume) }
            await self?.finishEject(name: name, failure: failure, volume: volume, holders: holders)
        }
    }

    nonisolated static func isMounted(_ volume: URL) -> Bool {
        let path = volume.standardizedFileURL.path
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
        return mounted.contains { $0.standardizedFileURL.path == path }
    }

    /// The device of the disk image mounted at `volume` (nil when it is a real disk).
    nonisolated static func diskImageDevice(mountedAt volume: URL) -> String? {
        guard let data = run("/usr/bin/hdiutil", ["info", "-plist"]),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = info["images"] as? [[String: Any]] else { return nil }
        let path = volume.standardizedFileURL.path
        for image in images {
            let entities = image["system-entities"] as? [[String: Any]] ?? []
            if entities.contains(where: { ($0["mount-point"] as? String) == path }) {
                return entities.first?["dev-entry"] as? String
            }
        }
        return nil
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ args: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    private func finishEject(name: String, failure: String?, volume: URL? = nil, holders: [DiskHolder] = []) {
        busy = nil
        guard let failure else {
            if Dialogs.autoConfirm { print("ejetado:", name) }
            return
        }
        // In use: show who, and offer to close them and eject.
        if let volume, !holders.isEmpty {
            if Dialogs.autoConfirm { print("em uso:", Date().timeIntervalSince1970, holders.map(\.name).joined(separator: ", ")) }
            sheet = .diskBusy(volume, name, holders, refused: false)
        } else {
            Dialogs.ejectFailed(name: name, reason: failure)
        }
    }

    /// "Fechar todos e ejetar": asks each program to quit, waits for them (an app may first ask
    /// to save a document — up to two minutes), then ejects.
    func closeAllAndEject(_ volume: URL, name: String, holders: [DiskHolder], force: Bool = false) {
        sheet = nil
        let closable = holders.filter { !$0.isSystem }
        closable.forEach { force ? $0.forceClose() : $0.close() }
        busy = String(localized: "Esperando os programas fecharem para ejetar “\(name)”…")
        Task {
            // Apps may first ask to save a document: give them up to two minutes. Terminal
            // programs either stop at once or not at all.
            let patience = closable.contains(where: \.isApp) ? 240 : 10
            for _ in 0..<patience where closable.contains(where: \.isRunning) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            busy = nil
            let stubborn = closable.filter(\.isRunning)
            if !stubborn.isEmpty && !force {
                // Some did not close the normal way: say which, and offer to force them.
                sheet = .diskBusy(volume, name, stubborn, refused: true)
            } else {
                eject(volume, name: name, attempts: 4)
            }
        }
    }

    // MARK: Duplicates

    /// Groups identical files: among the search results on screen, or else in the open folder
    /// and its subfolders (with the same folders skipped as in a search).
    func findDuplicates() {
        let fromResults = isSearchResult && !isDuplicates
            ? rows.filter { !$0.isDirectory }.map { ($0.url, $0.size) } : nil
        guard let root = folder, !isTrash else { return }
        cancelRunning()
        generation += 1
        let gen = generation
        rows = []
        selection = []
        columnPath = []
        examined = 0
        unreadable = 0
        unreadablePaths = []
        unreadableByPrivacy = 0
        wasStopped = false
        searching = true
        isSearchResult = true
        isDuplicates = true
        protectedLeftOut = 0
        duplicateSearch = nil
        lastPattern = String(localized: "duplicados")
        progressText = String(localized: "Listando arquivos…")
        let options = ScanOptions(includeSystem: includeSystem)
        let start = Date()

        task = Task.detached(priority: .userInitiated) { [weak self] in
            // Fingerprints of earlier searches spare reading the files that did not change; the
            // folder walked lets the index forget files deleted from it.
            guard let search = try? DuplicateSearch(index: .standard, root: fromResults == nil ? root.path : nil) else {
                await self?.finishDuplicates([], search: nil, totals: DuplicateTotals(), stats: ScanStats(), compared: 0,
                                             elapsed: 0, gen: gen)
                return
            }
            let timing = await MainActor.run { Dialogs.autoConfirm }
            let phase = { (name: String) in
                if timing { print("fase:", name, String(format: "%.1f s", Date().timeIntervalSince(start))) }
            }
            // Each file goes straight to its partition on disk; files of projects and backups
            // are never offered as spare copies.
            var stats = ScanStats()
            var listed = 0, leftOut = 0
            let places = Duplicates.ProtectedPlaces()
            let consider = { (url: URL, size: Int64?) in
                listed += 1
                if places.root(of: url) != nil { leftOut += 1; return }
                let size = size.flatMap { $0 >= 0 ? $0 : nil }
                    ?? Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                search.add(url.path, size: size)
            }
            if let fromResults {
                fromResults.forEach { consider($0.0, $0.1) }
            } else {
                stats = Scanner.scan(root: root, pattern: AchaiCore.Pattern("*")!, options: options) {
                    if !$0.isDirectory { consider($0.url, $0.size) }
                }
            }
            phase("listagem")
            let total = search.added
            await MainActor.run {
                self?.protectedLeftOut = leftOut
                self?.progressText = String(localized: "Comparando \(total.formatted()) arquivos…")
            }
            var lastShown = Date.distantPast
            let summary = search.run { done in
                guard Date().timeIntervalSince(lastShown) > 0.25 else { return }
                lastShown = Date()
                Task { @MainActor in self?.progressText = String(localized: "Comparando \(total.formatted()) arquivos… \(done.formatted()) vistos") }
            }
            phase("comparação")
            if timing { print("índice: reaproveitou \(summary.reused), leu \(summary.read)") }
            let (totals, found) = SearchModel.duplicatePage(search)
            phase("linhas")
            stats.examined = max(stats.examined, listed)
            stats.cancelled = Task.isCancelled || summary.stopped
            let elapsed = Date().timeIntervalSince(start)
            await self?.finishDuplicates(found, search: search, totals: totals, stats: stats, compared: total,
                                         elapsed: elapsed, gen: gen)
        }
    }

    /// Totals over every group, and full rows (name, date, tags…) only for the biggest groups
    /// the list shows: building them for 400,000 files took 20 s and most of the memory.
    nonisolated static func duplicatePage(_ search: DuplicateSearch) -> (DuplicateTotals, [Row]) {
        let totals = DuplicateTotals(groups: search.summary.groups, files: search.summary.files,
                                     bytes: search.summary.bytes)
        var shown: [Row] = []
        for (index, group) in search.firstGroups(rows: shownLimit).enumerated() {
            for url in group {
                var row = Row(url: url)
                row.group = index + 1
                shown.append(row)
            }
        }
        return (totals, shown)
    }

    /// `compared`: files that went into the comparison (not folders, empty files, or files of
    /// projects and backups).
    private func finishDuplicates(_ found: [Row], search: DuplicateSearch?, totals: DuplicateTotals,
                                  stats: ScanStats, compared: Int, elapsed: TimeInterval, gen: Int) {
        guard gen == generation else { return }
        rows = found
        duplicateSearch = search
        duplicateTotals = totals
        examined = stats.examined
        unreadable = stats.unreadable
        unreadablePaths = stats.unreadablePaths
        unreadableByPrivacy = stats.privacyBlocked
        wasStopped = stats.cancelled
        self.elapsed = elapsed
        progressText = nil
        searching = false
        task = nil
        if totals.groups == 0, !stats.cancelled {
            let folder = self.folder.map { FileManager.default.displayName(atPath: $0.path) } ?? ""
            let leftOut = protectedLeftOut
            // After this pass, so the window shows the finished search behind the notice.
            Task { @MainActor in
                Dialogs.noDuplicates(compared: compared, in: folder, leftOut: leftOut)
            }
        }
    }

    /// "Remover todos os duplicados": every copy goes to the Trash, the oldest of each group
    /// stays. Each copy is compared byte by byte with the one that stays right before it goes;
    /// anything that changed since the search is left alone.
    func removeAllDuplicates() {
        guard isDuplicates, !searching, busy == nil, let search = duplicateSearch else { return }
        let totals = duplicateTotals
        let copies = totals.files - totals.groups
        guard copies > 0 else { return }
        let base = folder
        busy = String(localized: "Vendo de onde sairão as cópias…")
        Task.detached(priority: .userInitiated) { [weak self] in
            let sources = SearchModel.copySources(search.groups(), base: base)
            await MainActor.run {
                self?.busy = nil
                guard Dialogs.confirmRemoveDuplicates(copies: copies, groups: totals.groups, bytes: totals.bytes,
                                                      sources: sources) else { return }
                self?.removeCopies(search, copies: copies)
            }
        }
    }

    /// Where the copies that would go to the Trash are, folder by folder (two levels below the
    /// folder searched), most first — shown before anything moves.
    nonisolated static func copySources<Groups: Sequence>(_ groups: Groups, base: URL?) -> [(folder: String, count: Int)]
    where Groups.Element == [URL] {
        var counts: [String: Int] = [:]
        let basePath = base?.standardizedFileURL.path
        for group in groups {
            let keep = Duplicates.original(of: group)
            for copy in group where copy != keep {
                let dir = copy.deletingLastPathComponent().standardizedFileURL.path
                let label: String
                if let basePath, dir.hasPrefix(basePath + "/") {
                    label = dir.dropFirst(basePath.count + 1).split(separator: "/").prefix(2).joined(separator: "/")
                } else if let basePath, dir == basePath {
                    label = (basePath as NSString).lastPathComponent
                } else {
                    label = (dir as NSString).abbreviatingWithTildeInPath
                }
                counts[label, default: 0] += 1
            }
        }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    /// Goes group by group, saying how far it got; "Parar" stops after the current group.
    private func removeCopies(_ search: DuplicateSearch, copies: Int) {
        removing = true
        busy = String(localized: "Movendo as cópias para a Lixeira… 0 de \(copies.formatted())")
        removalTask = Task.detached(priority: .userInitiated) { [weak self] in
            // Logged in batches: at most the last 200 would lack a "Devolver" if Acha.i stopped.
            var pending: [(original: URL, trashed: URL)] = []
            var lastShown = Date.distantPast
            // What is still a duplicate afterwards goes to a new results file, not to memory.
            let next = try? DuplicateSearch()
            let out = Duplicates.removeCopies(in: search.groups(), remove: { copy, _ in
                do {
                    var inTrash: NSURL?
                    try FileManager.default.trashItem(at: copy, resultingItemURL: &inTrash)
                    pending.append((copy, (inTrash as URL?) ?? copy))
                    if pending.count >= 200 {
                        TrashLog.standard.record(pending)
                        pending = []
                    }
                    return true
                } catch {
                    return false
                }
            }, progress: { so in
                guard Date().timeIntervalSince(lastShown) > 0.25 else { return }
                lastShown = Date()
                let done = so.removed + so.skipped
                Task { @MainActor in
                    self?.busy = String(localized: "Movendo as cópias para a Lixeira… \(done.formatted()) de \(copies.formatted())")
                }
            }, left: { next?.addGroup($0) })
            TrashLog.standard.record(pending)
            next?.finish()
            let (totals, page) = next.map(SearchModel.duplicatePage) ?? (DuplicateTotals(), [])
            await self?.finishRemoval(out, remaining: next, totals: totals, page: page)
        }
    }

    private func finishRemoval(_ out: Duplicates.Removal, remaining: DuplicateSearch?, totals: DuplicateTotals, page: [Row]) {
        busy = nil
        removing = false
        removalTask = nil
        // Only groups where a copy was left alone are still duplicates.
        duplicateSearch = remaining
        duplicateTotals = totals
        rows = page
        selection = []
        Dialogs.reportDuplicateRemoval(out)
    }

    /// Selects every copy except the one to keep (the oldest) in each group, ready for ⌘⌫.
    func selectCopies() {
        var chosen = Set<URL>()
        for group in Dictionary(grouping: rows, by: \.group).values {
            let keep = Duplicates.original(of: group.map(\.url))
            chosen.formUnion(group.map(\.url).filter { $0 != keep })
        }
        selection = chosen
    }

    // MARK: Drag and drop

    /// Items dropped on `folder`: moved within the same disk, copied to another disk, always
    /// copied with ⌥ held, as in Finder. Dropping a folder on itself or where it already is
    /// does nothing. Returns whether anything was accepted.
    @discardableResult
    func drop(_ urls: [URL], into folder: URL) -> Bool {
        let target = folder.standardizedFileURL
        let items = urls.filter {
            $0.standardizedFileURL != target && $0.deletingLastPathComponent().standardizedFileURL != target
        }
        guard !items.isEmpty else { return false }
        if target == Trash.home.standardizedFileURL {
            trash(Set(items))
            return true
        }
        let copy = NSEvent.modifierFlags.contains(.option) || items.contains { !sameDisk($0, target) }
        performTransfer(copy ? .copy : .move, items, to: target)
        return true
    }

    private func sameDisk(_ a: URL, _ b: URL) -> Bool {
        let key: Set<URLResourceKey> = [.volumeIdentifierKey]
        guard let va = (try? a.resourceValues(forKeys: key))?.volumeIdentifier as? NSObject,
              let vb = (try? b.resourceValues(forKeys: key))?.volumeIdentifier as? NSObject else { return false }
        return va.isEqual(vb)
    }

    /// Where something dropped on `row` goes: into it if it is a folder, else beside it.
    func dropTarget(for row: Row) -> URL {
        row.isDirectory ? row.url : row.url.deletingLastPathComponent()
    }

    // MARK: Rename in place

    /// Enter (or Renomear): the name turns into a text field, as in Finder.
    func beginRename(_ ids: Set<URL>? = nil) {
        let chosen = selectedRows(ids)
        guard chosen.count == 1, let row = chosen.first, !isTrash, !refusesEssential([row.url]) else { return }
        editingURL = row.url
    }

    func finishRename(_ url: URL, to name: String?) {
        editingURL = nil
        guard let name, name != url.lastPathComponent else { return }
        if let error = rename(url, to: name) {
            Dialogs.reportFailures([(url, error)])
        }
    }

    // MARK: ⌘C ⌘X ⌘V

    /// ⌘C / ⌘X: puts the files on the pasteboard (other apps, like Mail, can paste them too).
    /// Cut only remembers the choice: nothing moves until ⌘V. If Acha.i closes or the power
    /// goes before that, the files are still where they were.
    func copyToPasteboard(cut isCut: Bool = false) {
        let urls = selectedRows().map(\.url)
        guard !urls.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        SearchModel.cut = isCut ? (Set(urls), board.changeCount) : nil
        Clipboard.shared.record(urls, cut: isCut)
    }

    /// A cut taken back from the clipboard history: the next ⌘V moves these files.
    static func markCut(_ urls: [URL]) {
        cut = (Set(urls), NSPasteboard.general.changeCount)
    }

    /// ⌘V: copies here, or moves here when the pasteboard holds what was cut.
    func paste() {
        guard let destination = targetFolder else { return }
        let board = NSPasteboard.general
        let urls = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        var mode = FileOps.Mode.copy
        if let cut = SearchModel.cut, cut.changeCount == board.changeCount, Set(urls) == cut.urls {
            mode = .move
            SearchModel.cut = nil
            board.clearContents()
        }
        performTransfer(mode, urls, to: destination)
    }

    func selectAll() {
        selection = Set(rows.map(\.url))
    }

    // MARK: Rename, new folder, compress, open with, info, preview

    func startRename(_ ids: Set<URL>? = nil) {
        let chosen = selectedRows(ids)
        if refusesEssential(chosen.map(\.url)) { return }
        // Not in the list (a folder of the tree): there is no row to edit in place.
        if chosen.count == 1, let only = chosen.first, !rows.contains(where: { $0.url == only.url }) {
            sheet = .rename(only.url)
            return
        }
        beginRename(ids)
    }

    /// Folders the menus never offer to rename, move or throw away: the home folder, the folders
    /// above it, its standard folders (Mesa, Documentos, Downloads…, which Finder protects too)
    /// and those at the top of the startup disk (Aplicativos, Sistema, Library…).
    static func isEssential(_ url: URL) -> Bool {
        let item = url.standardizedFileURL
        let path = item.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let standard = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Applications"]
        return path == "/" || path == home || home.hasPrefix(path + "/")
            || item.deletingLastPathComponent().path == "/"
            || (item.deletingLastPathComponent().path == home && standard.contains(item.lastPathComponent))
    }

    /// Says so, and answers true, when the items include a folder the Mac needs where it is —
    /// whether the order came from a menu or the keyboard.
    private func refusesEssential(_ urls: [URL]) -> Bool {
        guard let essential = urls.first(where: SearchModel.isEssential) else { return false }
        Dialogs.inform(String(localized: "“\(FileManager.default.displayName(atPath: essential.path))” é uma pasta essencial do Mac: não pode ser renomeada, movida nem ir para a Lixeira."))
        return true
    }

    /// After something was renamed, moved or thrown away: the open folder follows a rename, and
    /// if it is gone the nearest folder still there opens instead.
    private func followFolder(renamed old: URL? = nil, to new: URL? = nil) {
        treeVersion += 1
        guard let current = folder?.standardizedFileURL else { return }
        if let old, let new {
            let o = old.standardizedFileURL.path
            if current.path == o || current.path.hasPrefix(o + "/") {
                navigate(to: URL(fileURLWithPath: new.standardizedFileURL.path + current.path.dropFirst(o.count)))
                return
            }
        }
        var place = current
        while !FileManager.default.fileExists(atPath: place.path), place.path != "/" {
            place.deleteLastPathComponent()
        }
        if place != current { navigate(to: place) }
    }

    /// Returns an error message to show, or nil when done.
    func rename(_ url: URL, to name: String) -> String? {
        do {
            let renamed = try FileOps.rename(url, to: name)
            TagStore.shared.move(url, to: renamed)
            sheet = nil
            followFolder(renamed: url, to: renamed)
            if isSearchResult {
                if let i = rows.firstIndex(where: { $0.url == url }) { rows[i] = Row(url: renamed) }
                selection = [renamed]
            } else {
                pendingSelection = renamed
                refresh()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// "Nova pasta": asks for the name first; nothing is created if the user cancels.
    func newFolder() {
        guard let target = targetFolder else { return }
        sheet = .createFolder(target)
    }

    /// Returns an error message to show, or nil when created.
    func createFolder(in parent: URL, named name: String) -> String? {
        do {
            let created = try FileOps.newFolder(in: parent, named: name)
            sheet = nil
            treeVersion += 1
            if isSearchResult { query = "" }
            pendingSelection = created
            refresh()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func compress(_ ids: Set<URL>? = nil) {
        let urls = selectedRows(ids).map(\.url)
        guard !urls.isEmpty else { return }
        busy = String(localized: "Comprimindo…")
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try FileOps.compress(urls) }
            await self?.finishCompress(result, source: urls[0])
        }
    }

    private func finishCompress(_ result: Result<URL, Error>, source: URL) {
        busy = nil
        switch result {
        case .success(let archive):
            if !isSearchResult { pendingSelection = archive; refresh() }
        case .failure(let error):
            Dialogs.reportFailures([(source, error.localizedDescription)])
        }
    }

    func openWith(_ app: URL, _ ids: Set<URL>? = nil) {
        let urls = selectedRows(ids).map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func showInfo(_ ids: Set<URL>? = nil) {
        if let row = selectedRows(ids).first {
            sheet = .info(row.url)
        } else if let folder {
            sheet = .info(folder)
        }
    }

    func quickLook() {
        let urls = selectedRows().map(\.url)
        guard !urls.isEmpty else { return }
        QuickLook.shared.toggle(urls)
    }

    private func finishOperation(_ outcome: FileOps.Outcome, removing: Bool, select: URL? = nil) {
        busy = nil
        followFolder()
        // The tag index follows: moved items keep their tags at the new place, copies carry
        // them too, and what went to the Trash is no longer listed under its tags.
        for (source, destination) in outcome.done {
            if Trash.contains(destination) { TagStore.shared.forget(source) }
            else if removing { TagStore.shared.move(source, to: destination) }
            else { TagStore.shared.learn(destination) }
        }
        if isSearchResult {
            // Results stay; items that left their place are dropped from the list.
            if removing {
                let gone = Set(outcome.done.map(\.0))
                rows.removeAll { gone.contains($0.url) }
                selection.subtract(gone)
            }
        } else {
            pendingSelection = select
            refresh()
        }
        if !outcome.failed.isEmpty {
            Dialogs.reportFailures(outcome.failed)
        }
    }

    func stop() {
        task?.cancel()
        removalTask?.cancel()
    }

    func resort() {
        rows = sorted(rows, sortOrder)
    }

    /// Where a new window opens (Ajustes › Geral): a fixed place, or the last folder opened.
    var newWindowFolder: URL {
        NewWindowPlace.current.url ?? recentFolders.first(where: { FileManager.default.fileExists(atPath: $0.path) })
            ?? URL(fileURLWithPath: "/")
    }

    // MARK: Listing and live updates

    /// Follows changes on disk under the folder on screen (files added, removed, renamed,
    /// put back from the Trash by Finder), so the list never goes stale.
    private func watch(_ url: URL) {
        let paths = url == Trash.home ? Trash.folders().map(\.path) : [url.path]
        watcher = FolderWatcher(paths: paths) { [weak self] in self?.diskChanged() }
    }

    private func diskChanged() {
        if isSearchResult {
            // A search is a snapshot; only drop what no longer exists.
            rows.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
        } else if !searching {
            refresh()
        }
    }

    /// Re-reads the folder without blanking the list, keeping the selection.
    private func refresh() {
        refreshToken += 1
        listFolder(keepRows: true)
    }

    private func listFolder(keepRows: Bool = false) {
        cancelRunning()
        isSearchResult = false
        if !keepRows { rows = [] }
        guard let folder else { return }
        let gen = generation
        let includeSystem = self.includeSystem
        let sortOrder = self.sortOrder
        let sources = folder == Trash.home ? Trash.folders() : [folder]
        // Off the main thread: a protected folder can block on a macOS permission prompt.
        task = Task.detached(priority: .userInitiated) { [weak self] in
            var listed = sources.flatMap { Row.list($0, includeHidden: includeSystem) }
            listed = sorted(listed, sortOrder)
            await self?.show(listed, gen: gen)
        }
    }

    private func show(_ listed: [Row], gen: Int) {
        guard gen == generation else { return }
        rows = listed
        TagStore.shared.learn(listed)
        // Columns select items deeper than this list: keep whatever still exists.
        selection = selection.filter { FileManager.default.fileExists(atPath: $0.path) }
        columnPath = columnPath.prefix { FileManager.default.fileExists(atPath: $0.path) }.map { $0 }
        if let pending = pendingSelection, listed.contains(where: { $0.url == pending }) {
            selection = [pending]
            if viewMode == .columns { columnPath = [pending] }
            pendingSelection = nil
        }
        task = nil
    }

    private func search(_ pattern: AchaiCore.Pattern, text: String) {
        cancelRunning()
        guard let root = folder else { return }
        generation += 1
        let gen = generation
        rows = []
        examined = 0
        unreadable = 0
        unreadablePaths = []
        unreadableByPrivacy = 0
        elapsed = 0
        wasStopped = false
        searching = true
        isSearchResult = true
        lastPattern = text
        let options = ScanOptions(includeSystem: includeSystem)
        let start = Date()

        // The walk runs off the main thread; matches arrive in batches a few times a second so
        // the list fills in while the disk is being read.
        task = Task.detached(priority: .userInitiated) { [weak self] in
            var batch: [Row] = []
            var lastFlush = Date()
            let stats = Scanner.scan(root: root, pattern: pattern, options: options) { match in
                batch.append(Row(match))
                if Date().timeIntervalSince(lastFlush) > 0.15 {
                    let rows = batch
                    batch = []
                    lastFlush = Date()
                    Task { @MainActor in self?.append(rows, gen: gen) }
                }
            }
            let rest = batch
            await self?.finish(rest, stats: stats, elapsed: Date().timeIntervalSince(start), gen: gen)
        }
    }

    private func append(_ more: [Row], gen: Int) {
        guard gen == generation else { return }
        rows.append(contentsOf: more)
    }

    private func finish(_ more: [Row], stats: ScanStats, elapsed: TimeInterval, gen: Int) {
        guard gen == generation else { return }
        progressText = nil
        // Tag search: files already listed from the index are not added twice.
        let shown = Set(rows.map(\.url))
        rows.append(contentsOf: more.filter { !shown.contains($0.url) })
        TagStore.shared.learn(rows)
        // Sorting once at the end keeps the list stable while it is still filling.
        rows = sorted(rows, sortOrder)
        examined = stats.examined
        unreadable = stats.unreadable
        unreadablePaths = stats.unreadablePaths
        unreadableByPrivacy = stats.privacyBlocked
        wasStopped = stats.cancelled
        self.elapsed = elapsed
        searching = false
        task = nil
    }

    private func cancelRunning() {
        task?.cancel()
        task = nil
        generation += 1
        searching = false
        progressText = nil
    }
}

/// Calls back on the main thread (at most a few times a second) when anything changes under
/// the given folders, subfolders included. Uses FSEvents, the same feed Finder uses.
/// Callbacks arrive on the main queue only, so sharing it with the main actor is safe.
final class FolderWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let onChange: @MainActor () -> Void

    init(paths: [String], onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange() }
        }
        stream = FSEventStreamCreate(
            nil, callback, &context, paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}

