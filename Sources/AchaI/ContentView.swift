import AchaiCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var model: SearchModel
    /// Where this window opens (nil: the first window of a launch).
    var start: URL?
    /// The test script runs once, in the first window only.
    @MainActor private static var scriptStarted = false
    @State private var volumes = FolderNode.volumes()
    @State private var favorites = FolderNode.favorites()
    @Environment(\.openWindow) private var openWindow
    // Ajustes › Barra lateral.
    @AppStorage(Pref.sidebar("externos")) private var showExternal = true
    @AppStorage(Pref.sidebar("icloud")) private var showICloud = true
    @AppStorage(Pref.sidebar("airdrop")) private var showAirDrop = true
    @AppStorage(Pref.sidebar("lixeira")) private var showTrash = true
    @AppStorage(Pref.sidebar("etiquetas")) private var showTags = true
    @State private var selection: FolderNode?
    private let trashNode = FolderNode(url: Trash.home, name: String(localized: "Lixeira"))

    var body: some View {
        NavigationSplitView {
            ScrollViewReader { treeScroll in
            List(selection: $selection) {
                // The folders everyone is used to from Finder's sidebar.
                Section("Favoritos") {
                    ForEach(favorites) { node in
                        Label(node.name, systemImage: node.symbol ?? "folder")
                            .contentShape(.rect)
                            .simultaneousGesture(TapGesture().onEnded { clickedInTree(node) })
                            .dropDestination(for: URL.self) { urls, _ in model.drop(urls, into: node.url) }
                            .tag(node)
                    }
                }
                Section("Discos") {
                    ForEach(volumes.filter { !$0.isEjectable || showExternal }) {
                        FolderTreeRow(node: $0, onClick: clickedInTree, onDrop: model.drop,
                                      onEject: { model.eject($0, name: $1) }, expandedSet: $model.treeExpanded,
                                      menuModel: model, version: model.treeVersion)
                    }
                    if showICloud, let iCloud = FolderNode.iCloudDrive() {
                        FolderTreeRow(node: iCloud, onClick: clickedInTree, onDrop: model.drop,
                                      expandedSet: $model.treeExpanded, menuModel: model, version: model.treeVersion)
                    }
                    // AirDrop is not a folder: it sends what is selected (or dropped on it).
                    if showAirDrop {
                    Label("AirDrop", systemImage: "dot.radiowaves.left.and.right")
                        .contentShape(.rect)
                        .simultaneousGesture(TapGesture().onEnded { model.airDrop() })
                        .dropDestination(for: URL.self) { urls, _ in model.airDrop(urls); return true }
                    }
                }
                if showTags { tagsSection }
                if showTrash { trashSection }
            }
            .onChange(of: model.folder) { _, folder in
                guard let folder else { return }
                revealInTree(folder)
                // The rows of freshly opened folders arrive a moment later.
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    withAnimation { treeScroll.scrollTo(folder, anchor: .center) }
                }
            }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            // A disk plugged in or ejected (here or anywhere else) updates the tree at once.
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                let fresh = FolderNode.favorites()
                if fresh.map(\.url) != favorites.map(\.url) { favorites = fresh }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
                volumes = FolderNode.volumes()
                TagWatcher.shared.start()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
                volumes = FolderNode.volumes()
                if let folder = model.folder, !FileManager.default.fileExists(atPath: folder.path) {
                    model.navigate(to: FileManager.default.homeDirectoryForCurrentUser)
                }
            }
        } detail: {
            VStack(spacing: 0) {
                if model.unreadable > 0 {
                    FullDiskAccessBanner(count: model.unreadable,
                                         needsAccess: model.unreadableByPrivacy > 0 && !FullDiskAccessBanner.hasAccess)
                }
                switch model.viewMode {
                case .icons: IconGridView(model: model)
                case .list: ListModeView(model: model)
                case .columns:
                    if model.isSearchResult { SearchColumnsView(model: model) } else { ColumnBrowser(model: model) }
                }
                if model.showPathBar, let focus = model.focusURL {
                    Divider()
                    PathBar(url: focus) { model.navigate(to: $0) }
                        .padding(.horizontal, 16)
                        .frame(height: 28)
                }
                if model.showStatusBar {
                    Divider()
                    StatusBar(model: model)
                }
            }
        }
        .searchable(text: $model.query, placement: .toolbar, prompt: Text(verbatim: String(localized: "*.PDF, A*.PDF, jogo.*")))
        .onSubmit(of: .search) { model.run() }
        .onChange(of: model.query) { _, text in
            // Clearing the field goes back to the folder's contents.
            if text.isEmpty { model.run() }
        }
        .onChange(of: selection) { _, node in
            if let node, node.url != model.folder { model.navigate(to: node.url) }
        }

        .onChange(of: model.includeSystem) { model.run() }
        .toolbar { toolbar }
        .navigationTitle(model.isTrash ? String(localized: "Lixeira") : model.folder.map(displayName) ?? "Acha.i")
        .navigationSubtitle(model.folder?.path ?? String(localized: "Escolha um disco ou pasta à esquerda"))
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .pickFolder(let mode, let urls):
                FolderPickerSheet(mode: mode, items: urls, start: model.folder) { destination in
                    if let destination { model.performTransfer(mode, urls, to: destination) } else { model.sheet = nil }
                }
            case .createFolder(let parent):
                NameSheet(title: String(localized: "Criar pasta em “\(parent.lastPathComponent)”"), action: String(localized: "Criar"), initial: "",
                          placeholder: FileOps.untitledFolder) {
                    model.createFolder(in: parent, named: $0)
                } onCancel: { model.sheet = nil }
            case .info(let url):
                InfoSheet(url: url) { model.sheet = nil; model.navigate(to: $0) } onClose: { model.sheet = nil }
            case .rename(let url):
                NameSheet(title: String(localized: "Renomear “\(url.lastPathComponent)”"), action: String(localized: "Renomear"),
                          initial: url.lastPathComponent) {
                    model.rename(url, to: $0)
                } onCancel: { model.sheet = nil }
            case .goToFolder:
                NameSheet(title: String(localized: "Ir para a pasta"), action: String(localized: "Ir"), initial: "",
                          placeholder: String(localized: "Nome da pasta, por exemplo Documentos")) {
                    model.goTo(path: $0)
                } onCancel: { model.sheet = nil }
            case .diskBusy(let volume, let name, let holders, let refused):
                BusyDiskSheet(volumeName: name, holders: holders, refused: refused) {
                    model.sheet = nil
                } onCloseAll: {
                    model.closeAllAndEject(volume, name: name, holders: holders, force: refused)
                }
            case .network:
                NetworkSheet { address in
                    model.sheet = nil
                    if let address { _ = model.connect(to: address) }
                }
            case .connectToServer:
                NameSheet(title: String(localized: "Conectar ao servidor"), action: String(localized: "Conectar"),
                          initial: "smb://", placeholder: "smb://servidor/pasta") {
                    model.connect(to: $0)
                } onCancel: { model.sheet = nil }
            }
        }
        .onAppear(perform: applyLaunchArguments)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Voltar", systemImage: "chevron.left", action: model.goBack)
                .disabled(!model.canGoBack)
                .help("Voltar à pasta anterior (⌘[)")
            Button("Avançar", systemImage: "chevron.right", action: model.goForward)
                .disabled(!model.canGoForward)
                .help("Avançar para onde você estava antes de voltar (⌘])")
            Button("Pasta acima", systemImage: "arrow.up", action: model.goUp)
                .disabled(!model.canGoUp)
                .help("Ir para a pasta que contém esta (⌘↑)")
        }
        ToolbarItemGroup(placement: .automatic) {
            Button("Nova pasta", systemImage: "folder.badge.plus", action: model.newFolder)
                .disabled(model.folder == nil)
                .help("Criar uma pasta aqui (⇧⌘N)")
            ShareButton(urls: model.selectedRows().map(\.url))
            Button("Duplicados", systemImage: "doc.on.doc", action: model.findDuplicates)
                .disabled(model.folder == nil || model.isTrash)
                .help("Achar arquivos idênticos na pasta aberta (ou entre os resultados da busca) (⌥⇧⌘D)")
            Picker("Visualização", selection: $model.viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .help("Ícones (⌘1), Lista (⌘2) ou Colunas com pré-visualização (⌘3)")
        }
    }

    // The sidebar is split in parts: in one piece it grew too big for the compiler to check.

    private var tagsSection: some View {
        Section {
            if !TagWatcher.shared.building.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Preparando o índice…").font(.caption).foregroundStyle(.secondary)
                }
                .help("Na primeira vez o Acha.i lê os discos para anotar onde estão os arquivos com etiqueta. Depois, a busca por etiqueta é instantânea.")
            }
            ForEach(TagCatalog.sidebar) { tag in
                HStack(spacing: 8) {
                    TagDots(tags: [tag.name])
                    Text(verbatim: tag.title)
                }
                .contentShape(.rect)
                .simultaneousGesture(TapGesture().onEnded { model.findTagged(tag.name) })
                // Files dropped on a tag get it, as in Finder.
                .dropDestination(for: URL.self) { urls, _ in model.addTag(tag.name, to: urls); return true }
            }
        } header: {
            Text("Etiquetas")
        }
    }

    private var trashSection: some View {
        Section("Locais") {
            HStack {
                Label("Lixeira", systemImage: "trash")
                    .contentShape(.rect)
                    .simultaneousGesture(TapGesture().onEnded { clickedInTree(trashNode) })
                Spacer()
                Button("Limpar", action: model.emptyTrash)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Apagar de vez tudo o que está na Lixeira (pede confirmação)")
            }
            .tag(trashNode)
            // Dropping on the Trash sends there.
            .dropDestination(for: URL.self) { urls, _ in model.drop(urls, into: Trash.home) }
        }
    }

    /// The tree follows the folder on screen: a favorite or a disk is simply highlighted;
    /// anything else has the folders above it opened in its disk's tree, and is selected there.
    private func revealInTree(_ folder: URL) {
        if let root = (favorites + volumes + [trashNode]).first(where: { $0.url == folder }) {
            if selection != root { selection = root }
            return
        }
        let volume = (try? folder.resourceValues(forKeys: [.volumeURLKey]))?.volume ?? URL(fileURLWithPath: "/")
        let iCloud = FolderNode.iCloudDrive()?.url
        let base = iCloud.map { folder.path.hasPrefix($0.path + "/") } == true ? iCloud! : volume
        var step = base
        model.treeExpanded.insert(base)
        for part in folder.standardizedFileURL.pathComponents.dropFirst(base.standardizedFileURL.pathComponents.count).dropLast() {
            step.appendPathComponent(part)
            model.treeExpanded.insert(step)
        }
        let node = FolderNode(url: folder)
        if selection != node { selection = node }
    }

    /// Every click in the tree lands here. The tap detector that catches a click on the folder
    /// already selected also keeps the list from selecting on its own, so this does both: the
    /// clicked folder is shown and becomes the focus for paste and new folder.
    private func clickedInTree(_ node: FolderNode) {
        if node.url == model.folder {
            model.refocusRoot()
        } else {
            model.navigate(to: node.url)
        }
        selection = node
    }

    private func displayName(_ url: URL) -> String {
        // The name Finder shows: "Aplicativos", "Mesa"… in the Mac's language, not the folder's
        // name on disk ("Applications", "Desktop").
        volumes.first { $0.url == url }?.name ?? FileManager.default.displayName(atPath: url.path)
    }

    /// For checking the window from the command line:
    /// `--pasta <caminho> [--busca <padrão>] [--modo icones|lista|colunas] [--roteiro "a,b,…"]`.
    /// Script steps, one per second: `sel:<nome>`, `col:<nome>` (pick in the next column),
    /// `ir:<caminho>`, `info`, `renomear`, `copiar-para`, `previa`, `criar`, `copiar`,
    /// `recortar`, `colar`, `duplicar`, `lixeira`, `lixeira-ver`, `devolver`.
    private func applyLaunchArguments() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        }
        if let start {
            model.navigate(to: start, remember: false)
            return
        }
        guard !ContentView.scriptStarted else {
            model.navigate(to: model.newWindowFolder, remember: false)
            return
        }
        ContentView.scriptStarted = true
        switch value("--modo") {
        case "icones": model.viewMode = .icons
        case "colunas": model.viewMode = .columns
        default: break
        }
        guard let path = value("--pasta") else {
            model.navigate(to: model.newWindowFolder, remember: false)
            return
        }
        model.navigate(to: URL(fileURLWithPath: path, isDirectory: true), remember: false)
        if let pattern = value("--busca") {
            model.query = pattern
            model.run()
        }
        guard let script = value("--roteiro") else { return }
        Task {
            for step in script.split(separator: ",").map(String.init) {
                try? await Task.sleep(for: .seconds(1.5))
                let arg = step.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
                @MainActor func find(_ name: String) -> URL? {
                    if name.hasPrefix("/") { return URL(fileURLWithPath: name) }
                    if let row = model.rows.first(where: { $0.name == name }) { return row.url }
                    let base = model.columnPath.last.map { isFolder($0) ? $0 : $0.deletingLastPathComponent() } ?? model.folder
                    return base?.appendingPathComponent(name)
                }
                switch step.split(separator: ":").first.map(String.init) ?? "" {
                case "sel": model.selection = find(arg).map { [$0] } ?? []
                case "col": model.pickInColumn(model.columnPath.count, find(arg))
                case "clique-col0": model.pickInColumn(0, model.folder?.appendingPathComponent(arg))
                case "clique-arvore": clickedInTree(volumes.first { $0.url == model.folder } ?? FolderNode(url: model.folder!))
                case "arvore": selection = arg == "lixeira" ? trashNode : (volumes + favorites).first { $0.name == arg }
                case "favorito": if let node = favorites.first(where: { $0.name == arg }) { clickedInTree(node) }
                case "ir": model.navigate(to: URL(fileURLWithPath: arg))
                case "info": model.showInfo()
                case "renomear": model.startRename()
                case "copiar-para": model.transfer(.copy)
                case "previa": model.quickLook()
                case "criar": model.newFolder()
                case "copiar": model.copyToPasteboard()
                case "recortar": model.copyToPasteboard(cut: true)
                case "colar": model.paste()
                case "duplicados": model.findDuplicates()
                case "ajuda": openWindow(id: "ajuda")
                case "etiqueta": // etiqueta:<nome> — toggles the tag on the selection
                    model.toggleTag(arg, on: model.selectedRows().map(\.url))
                case "buscar-etiqueta": model.findTagged(arg)
                case "estado": print("seleção:", model.selection.map(\.lastPathComponent), "· janelinha:", model.sheet.map { "\($0.id)" } ?? "nenhuma")
                case "pontos": // pontos:<png> — the menu's tag dots, unchecked and checked, drawn side by side
                    let dots = TagCatalog.all.flatMap { [tagDotImage($0.color, checked: false), tagDotImage($0.color, checked: true)] }
                    print("ícones coloridos (não de uma cor só):", dots.allSatisfy { !$0.isTemplate })
                    let sheet = NSImage(size: NSSize(width: 20 * dots.count, height: 20), flipped: false) { _ in
                        NSColor.white.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 20 * dots.count, height: 20)).fill()
                        for (i, dot) in dots.enumerated() { dot.draw(in: NSRect(x: 20 * i + 3, y: 3, width: 14, height: 14)) }
                        return true
                    }
                    if let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                        rep.size = NSSize(width: 20 * dots.count, height: 20)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
                    }
                case "cronometrar-etiqueta": // how long a click on a tag takes to answer
                    let t0 = Date()
                    model.findTagged(arg)
                    print("busca pela etiqueta \(arg): \(Int(Date().timeIntervalSince(t0) * 1000)) ms · índice pronto: \(TagWatcher.shared.ready)")
                case "indice": print("índice pronto:", TagWatcher.shared.ready, "· lendo:", TagWatcher.shared.building.map { URL(fileURLWithPath: $0).lastPathComponent })
                case "linhas": print("linhas:", model.rows.map { $0.name + ($0.tags.isEmpty ? "" : " " + $0.tags.description) })
                case "area": openWindow(id: "area")
                case "historico": // prints the clipboard history (newest first)
                    print("histórico:", Clipboard.shared.entries.map { ($0.cut ? "✂︎ " : "") + $0.paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "+") + " [" + ($0.source ?? "?") + "]" })
                case "colar-historico": // colar-historico:<n> pastes entry n (1 = newest) into the window in front
                    if let n = Int(arg), Clipboard.shared.entries.indices.contains(n - 1), let front = Windows.current {
                        Clipboard.shared.paste(Clipboard.shared.entries[n - 1], into: front)
                    }
                case "ajustes": NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                case "ajustes-imagem": // draws each settings tab to <arg>/<tab>.png
                    let tabs: [(String, AnyView)] = [("geral", AnyView(GeneralSettings())), ("barra", AnyView(SidebarSettings())),
                                                     ("avancado", AnyView(AdvancedSettings()))]
                    for (name, view) in tabs {
                        let renderer = ImageRenderer(content: view.frame(width: 520).background(Color.white))
                        if let tiff = renderer.nsImage?.tiffRepresentation,
                           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: arg + "/" + name + ".png"))
                        }
                    }
                case "ir-na-frente": Windows.current?.navigate(to: URL(fileURLWithPath: arg))
                case "colar-na-frente": Windows.current?.paste()
                case "dock": // dock:<item> — runs an item of the Dock menu, as a right-click on the icon would
                    let menu = NSApp.delegate?.applicationDockMenu?(NSApp)
                    print("menu do Dock:", menu?.items.map(\.title) ?? [])
                    if let item = menu?.items.first(where: { $0.title == arg }), let action = item.action {
                        NSApp.sendAction(action, to: item.target, from: item)
                    }
                case "foco": // prints what has the keyboard focus
                    let responder = NSApp.keyWindow?.firstResponder
                    var view = responder as? NSView
                    while let v = view, !(v is NSSearchField) { view = v.superview }
                    print("foco no campo de busca:", view is NSSearchField, "· janela com folha aberta:", NSApp.keyWindow?.attachedSheet != nil || NSApp.mainWindow?.attachedSheet != nil)
                case "nova-janela": openWindow(id: "principal", value: WindowStart(folder: model.folder!))
                case "nova-aba": Windows.requestTab(from: NSApp.mainWindow); openWindow(id: "principal", value: WindowStart(folder: model.folder!))
                case "imprimir": model.printSelection()
                case "ajuda-imagem": // draws the help text to <arg>.png, outside any window
                    let renderer = ImageRenderer(content: HelpContent().frame(width: 640))
                    renderer.scale = 1
                    if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: arg))
                    }
                case "ir-para": model.sheet = .goToFolder; if let e = model.goTo(path: arg) { print("ir-para:", e) }
                case "barras": model.showPathBar.toggle(); model.showStatusBar.toggle()
                case "sem-acesso": print("sem acesso:", model.unreadable, "· privacidade:", model.unreadableByPrivacy, "· tem acesso total:", FullDiskAccessBanner.hasAccess, "· buscando:", model.searching, "· achados:", model.rows.count); model.unreadablePaths.forEach { print("  ", $0) }
                case "arvore-estado":
                    for v in volumes where model.treeExpanded.contains(v.url) {
                        print("árvore:", v.name, v.children.map { "\($0.count) pastas" } ?? "carregando")
                    }
                case "ejetar": if let v = volumes.first(where: { $0.name == arg }) { model.eject(v.url, name: v.name) }
                case "ocupantes": // ocupantes:<disco> — prints who uses that disk
                    if let v = volumes.first(where: { $0.name == arg }) {
                        print("ocupantes:", DiskHolder.using(v.url).map { "\($0.name) [\($0.isApp ? "app" : $0.isSystem ? "sistema" : "terminal")\($0.hostApp.map { " em " + $0 } ?? "")]" })
                    }
                case "fechar-e-ejetar": // answers the in-use window with "Fechar todos e ejetar"
                    if case .diskBusy(let v, let n, let h, let r) = model.sheet { model.closeAllAndEject(v, name: n, holders: h, force: r) }
                case "clicar": TestClicks.click(rowNamed: arg, in: model)  // a real mouse click on that row
                case "clique-duplo": TestClicks.click(rowNamed: arg, in: model, double: true)
                case "esperar": try? await Task.sleep(for: .seconds(Double(arg) ?? 5))
                case "copias": model.selectCopies()
                case "remover-duplicados": model.removeAllDuplicates()
                case "parar": print("parar durante:", model.busy ?? "-"); model.stop()
                case "soltar": // soltar:<nome de pasta na lista ou 'lixeira'> — what is selected
                    let urls = Array(model.selection)
                    _ = model.drop(urls, into: arg == "lixeira" ? Trash.home : find(arg)!)
                case "nome": // nome:<novo nome> — types in the in-place field and confirms
                    if let url = model.editingURL { model.finishRename(url, to: arg) }
                case "duplicar": model.duplicate()
                case "lixeira": model.trash()
                case "arvore-renomear": model.startRename([URL(fileURLWithPath: arg)]); print("janelinha:", model.sheet.map { "\($0.id)" } ?? "nenhuma")
                case "renomear-para": // renomear-para:<caminho>|<novo nome>
                    let parts = arg.split(separator: "|").map(String.init)
                    print("renomear:", model.rename(URL(fileURLWithPath: parts[0]), to: parts[1]) ?? "ok")
                case "arvore-lixeira": model.trash([URL(fileURLWithPath: arg)])
                case "essencial": print("essencial:", arg, SearchModel.isEssential(URL(fileURLWithPath: arg)))
                case "pasta": print("pasta aberta:", model.folder?.path ?? "-", "· versão da árvore:", model.treeVersion)
                case "sel-tudo": model.selection = Set(model.rows.map(\.url))
                case "ocupado": print("ocupado:", Date().timeIntervalSince1970, model.busy ?? "-")
                case "lixeira-ver": model.navigate(to: Trash.home)
                case "devolver": model.putBack()
                default: break
                }
            }
        }
    }
}

/// One folder in the tree. Every folder shows a disclosure arrow (as in Finder); its subfolders
/// are read when it is opened.
struct FolderTreeRow: View {
    let node: FolderNode
    var onClick: ((FolderNode) -> Void)?
    var onDrop: (([URL], URL) -> Bool)?
    var onEject: ((URL, String) -> Void)?
    /// When given, which folders are open is kept outside (the main tree follows the folder on
    /// screen); otherwise each row remembers it by itself (the "Copiar para" picker).
    var expandedSet: Binding<Set<URL>>?
    /// The main tree: its folders get the list's right-click menu. (Not in the "Copiar para"
    /// picker.)
    var menuModel: SearchModel?
    /// SearchModel.treeVersion: when it changes, open folders read their subfolders again.
    var version = 0
    @State private var localExpanded = false

    private var isExpanded: Binding<Bool> {
        guard let set = expandedSet else { return $localExpanded }
        let url = node.url
        return Binding(
            get: { set.wrappedValue.contains(url) },
            set: { open in if open { set.wrappedValue.insert(url) } else { set.wrappedValue.remove(url) } })
    }

    var body: some View {
        DisclosureGroup(isExpanded: isExpanded) {
            if let children = node.children {
                ForEach(children) {
                    FolderTreeRow(node: $0, onClick: onClick, onDrop: onDrop, expandedSet: expandedSet,
                                  menuModel: menuModel, version: version)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        } label: {
            HStack {
                Label(node.name, systemImage: node.symbol
                      ?? (node.isVolume ? (node.isEjectable ? "externaldrive" : "internaldrive") : "folder"))
                    .contentShape(.rect)
                    .simultaneousGesture(TapGesture().onEnded { onClick?(node) })
                    .dropDestination(for: URL.self) { urls, _ in onDrop?(urls, node.url) ?? false }
                if node.isEjectable, let onEject {
                    Spacer()
                    Button("Ejetar “\(node.name)”", systemImage: "eject.fill") { onEject(node.url, node.name) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Ejetar “\(node.name)”")
                }
            }
            .contextMenu {
                if node.isEjectable, let onEject {
                    Button("Ejetar “\(node.name)”") { onEject(node.url, node.name) }
                }
                // Folders get the same menu as in the list; disks and iCloud Drive itself do not
                // (no renaming or throwing them away).
                if let menuModel, !node.isVolume, node.symbol == nil {
                    RowMenu(model: menuModel, ids: [node.url], inTree: true)
                }
            }
            .tag(node)
        }
        // Keyed by the node too: when a disk comes or goes the tree gets fresh nodes, and an
        // open one must read its folders again (otherwise it showed the spinner forever).
        .task(id: [AnyHashable(ObjectIdentifier(node)), AnyHashable(isExpanded.wrappedValue), AnyHashable(version)]) {
            guard isExpanded.wrappedValue else { return }
            if node.readAt != version, node.children != nil {
                await node.reloadChildren()
            } else {
                await node.loadChildren()
            }
            node.readAt = version
        }
    }
}

// MARK: View modes

struct ListModeView: View {
    @Bindable var model: SearchModel

    var body: some View {
        Table(of: Row.self, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Nome", value: \.name, comparator: .localizedStandard) { row in
                Label {
                    NameText(model: model, row: row)
                } icon: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: row.url.path))
                        .resizable()
                        .frame(width: 16, height: 16)
                }
            }
            .width(min: 180, ideal: 300)
            if model.isDuplicates {
                TableColumn("Grupo", value: \.group) { row in
                    Text(verbatim: "\(row.group)").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 44, ideal: 52)
            }
            if model.isSearchResult {
                TableColumn("Pasta", value: \.folder, comparator: .localizedStandard) { row in
                    Text(verbatim: row.folder)
                        .foregroundStyle(.secondary)
                        .truncationMode(.head)
                        .help(row.folder)
                }
                .width(min: 120, ideal: 320)
            }
            TableColumn("Tamanho", value: \.size) { row in
                Text(row.isDirectory || row.size < 0 ? "—"
                     : ByteCountFormatter.string(fromByteCount: row.size, countStyle: .file))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 90)
            TableColumn("Modificado", value: \.modified) { row in
                Text(row.modified == .distantPast ? "—"
                     : row.modified.formatted(date: .numeric, time: .shortened))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 140)
        } rows: {
            ForEach(model.shownRows) { row in
                TableRow(row)
                    // Drag out to Mail, WhatsApp, the Desktop… or onto another folder here.
                    .itemProvider { NSItemProvider(object: row.url as NSURL) }
                    .dropDestination(for: URL.self) { urls in model.drop(urls, into: model.dropTarget(for: row)) }
            }
        }
        .onChange(of: model.sortOrder) { model.resort() }
        .contextMenu(forSelectionType: URL.self) { ids in
            RowMenu(model: model, ids: ids)
        } primaryAction: { ids in
            model.open(ids)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let target = model.targetFolder else { return false }
            return model.drop(urls, into: target)
        }
    }
}

/// An item's name, or the field that edits it in place (Enter, as in Finder).
struct NameText: View {
    let model: SearchModel
    let row: Row
    var lines = 1

    var body: some View {
        if model.editingURL == row.url {
            InlineNameField(name: row.name) { model.finishRename(row.url, to: $0) }
        } else {
            HStack(spacing: 6) {
                Text(verbatim: shownName(row.url)).lineLimit(lines)
                TagDots(tags: row.tags)
            }
        }
    }
}

/// Gallery of thumbnails.
struct IconGridView: View {
    let model: SearchModel

    var body: some View {
        ScrollView {
            let cell = model.iconSize + 48
            LazyVGrid(columns: [GridItem(.adaptive(minimum: cell), spacing: 16)], spacing: 16) {
                ForEach(model.shownRows) { row in
                    let selected = model.selection.contains(row.url)
                    VStack(spacing: 4) {
                        Thumbnail(url: row.url, size: model.iconSize)
                        NameText(model: model, row: row, lines: 2)
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 4)
                            .background(selected ? Color.accentColor : .clear, in: .rect(cornerRadius: 4))
                            .foregroundStyle(selected ? .white : .primary)
                    }
                    .frame(width: cell, height: cell)
                    .padding(4)
                    .background(selected ? Color.secondary.opacity(0.15) : .clear, in: .rect(cornerRadius: 8))
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { model.open([row.url]) }
                    .onTapGesture { select(row.url) }
                    .onDrag { NSItemProvider(object: row.url as NSURL) }
                    .dropDestination(for: URL.self) { urls, _ in model.drop(urls, into: model.dropTarget(for: row)) }
                    .contextMenu {
                        RowMenu(model: model, ids: selected ? model.selection : [row.url])
                    }
                    .help(row.url.path)
                }
            }
            .padding(16)
        }
        .contentShape(.rect)
        .onTapGesture { model.selection = [] }
        .dropDestination(for: URL.self) { urls, _ in
            guard let target = model.targetFolder else { return false }
            return model.drop(urls, into: target)
        }
    }

    private func select(_ url: URL) {
        // A click on the icon already selected edits its name, as in Finder (this single tap
        // only fires once the double-click time has passed).
        if model.selection == [url], !NSEvent.modifierFlags.contains(.command) {
            model.beginRename([url])
            return
        }
        if NSEvent.modifierFlags.contains(.command) {
            if model.selection.contains(url) { model.selection.remove(url) } else { model.selection.insert(url) }
        } else {
            model.selection = [url]
        }
    }
}

/// Columns while showing search results: the results on the left, a live preview on the right.
struct SearchColumnsView: View {
    @Bindable var model: SearchModel

    var body: some View {
        HSplitView {
            List(model.rows, selection: $model.selection) { row in
                Label {
                    NameText(model: model, row: row)
                } icon: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: row.url.path))
                        .resizable().frame(width: 16, height: 16)
                }
                .help(row.url.path)
                .onDrag { NSItemProvider(object: row.url as NSURL) }
            }
            .contextMenu(forSelectionType: URL.self) { ids in
                RowMenu(model: model, ids: ids)
            } primaryAction: { ids in
                model.open(ids)
            }
            .frame(minWidth: 220, idealWidth: 300)

            Group {
                if model.selection.count == 1, let url = model.selection.first {
                    PreviewColumn(url: url)
                } else {
                    Text(model.selection.isEmpty ? String(localized: "Selecione um item para ver a prévia")
                                                 : String(localized: "\(model.selection.count.formatted()) itens selecionados"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 260, idealWidth: 360)
        }
    }
}

/// Finder's column view: each folder picked opens its contents in a new column to the right;
/// a file picked opens its preview there. As deep as the folders go.
struct ColumnBrowser: View {
    @Bindable var model: SearchModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    if let root = model.folder {
                        FolderColumn(model: model, folder: root, index: 0)
                    }
                    ForEach(Array(model.columnPath.enumerated()), id: \.element) { index, url in
                        if isFolder(url) {
                            FolderColumn(model: model, folder: url, index: index + 1)
                        } else {
                            PreviewColumn(url: url).frame(width: 380)
                        }
                    }
                    Color.clear.frame(width: 1).id("fim")
                }
            }
            .onChange(of: model.columnPath) {
                withAnimation { proxy.scrollTo("fim", anchor: .trailing) }
            }
        }
    }
}

struct FolderColumn: View {
    let model: SearchModel
    let folder: URL
    let index: Int
    @State private var rows: [Row] = []

    var body: some View {
        let picked = Binding<URL?>(
            get: { model.columnPath.indices.contains(index) ? model.columnPath[index] : nil },
            set: { model.pickInColumn(index, $0) })
        List(rows, selection: picked) { row in
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: row.url.path))
                    .resizable().frame(width: 16, height: 16)
                NameText(model: model, row: row)
                Spacer(minLength: 0)
                if row.isDirectory {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            .help(row.url.path)
            .contentShape(.rect)
            // Also when the row was already selected: the last click decides where ⌘V goes.
            // These detectors keep the list from handling clicks itself, so they also select
            // and, on a double click, open a file (a folder is already open in the next column).
            .simultaneousGesture(TapGesture().onEnded { model.pickInColumn(index, row.url) })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                if !row.isDirectory { model.open([row.url]) }
            })
            .onDrag { NSItemProvider(object: row.url as NSURL) }
            .dropDestination(for: URL.self) { urls, _ in model.drop(urls, into: model.dropTarget(for: row)) }
        }
        .contextMenu(forSelectionType: URL.self) { ids in
            RowMenu(model: model, ids: ids)
        }
        .dropDestination(for: URL.self) { urls, _ in model.drop(urls, into: folder) }
        .frame(width: 240)
        .overlay(alignment: .trailing) { Divider() }
        .task(id: "\(folder.path)|\(model.refreshToken)|\(model.includeSystem)|\(index == 0 ? model.rows.count : 0)") {
            if index == 0 {
                rows = model.rows
            } else {
                let target = folder, hidden = model.includeSystem
                rows = await Task.detached(priority: .userInitiated) {
                    Row.list(target, includeHidden: hidden)
                        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                }.value
            }
        }
    }
}

/// Live preview of a file, with its main details below.
struct PreviewColumn: View {
    let url: URL

    var body: some View {
        VStack(spacing: 0) {
            PreviewPane(url: url)
            Divider()
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    Text("Nome").foregroundStyle(.secondary)
                    Text(verbatim: url.lastPathComponent).lineLimit(2)
                }
                ForEach(Array(InfoSheet.describe(url).prefix(5).enumerated()), id: \.offset) { _, line in
                    GridRow {
                        Text(line.0).foregroundStyle(.secondary)
                        Text(verbatim: line.1 == "…" ? String(localized: "pasta") : line.1).lineLimit(1)
                    }
                }
            }
            .font(.callout)
            .padding(12)
        }
    }
}

// MARK: Menus and bars

/// Right-click menu for the clicked or selected items.
struct RowMenu: View {
    let model: SearchModel
    let ids: Set<URL>
    /// A folder of the sidebar tree: no list-only items (copies, show in folder, put back).
    var inTree = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let rows = model.selectedRows(ids)
        if !rows.isEmpty {
            if rows.count == 1, let folder = rows.first, folder.isDirectory {
                Button("Abrir em nova janela") { openWindow(id: "principal", value: WindowStart(folder: folder.url)) }
                Button("Abrir em nova aba") {
                    Windows.requestTab(from: NSApp.keyWindow)
                    openWindow(id: "principal", value: WindowStart(folder: folder.url))
                }
                Divider()
            }
            if model.isDuplicates, !inTree {
                Button("Selecionar as cópias (manter a mais antiga de cada grupo)") { model.selectCopies() }
                Divider()
            }
            Button("Abrir") { model.open(ids) }
            if rows.allSatisfy({ !$0.isDirectory }), let first = rows.first {
                OpenWithMenu(file: first.url) { model.openWith($0, ids) }
            }
            if model.isSearchResult, !inTree, rows.count == 1, let row = rows.first {
                Button("Mostrar na pasta") { model.revealInFolder(row.url) }
            }
            if model.isTrash, !inTree {
                Button("Devolver") { model.putBack(ids) }
            }
            Divider()
            Button("Informações") { model.showInfo(ids) }
            let essential = rows.contains { SearchModel.isEssential($0.url) }
            if rows.count == 1, !essential {
                Button("Renomear") { model.startRename(ids) }
            }
            Button("Duplicar") { model.duplicate(ids) }
            Button(rows.count == 1 ? String(localized: "Comprimir “\(rows[0].name)”") : String(localized: "Comprimir \(rows.count.formatted()) itens")) {
                model.compress(ids)
            }
            ShareLink(items: rows.map(\.url)) { Text("Compartilhar…") }
            TagMenu(model: model, urls: rows.map(\.url))
            if let whatsapp = WhatsApp.app, rows.allSatisfy({ WhatsApp.accepts($0.url) }) {
                Button("Enviar pelo WhatsApp") { model.openWith(whatsapp, ids) }
            }
            Divider()
            Button("Copiar para…") { model.transfer(.copy, ids) }
            if !essential {
                Button("Mover para…") { model.transfer(.move, ids) }
            }
            if !model.isTrash || inTree, !essential {
                Divider()
                Button("Mover para a Lixeira") { model.trash(ids) }
            }
        }
    }
}

/// "Abrir com" submenu: the apps macOS says can open this kind of file, default first.
struct OpenWithMenu: View {
    let file: URL
    let open: (URL) -> Void

    var body: some View {
        let standard = NSWorkspace.shared.urlForApplication(toOpen: file)
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: file)
            .sorted { a, b in a == standard || (b != standard && name(a) < name(b)) }
        Menu("Abrir com") {
            ForEach(apps, id: \.self) { app in
                Button {
                    open(app)
                } label: {
                    Label {
                        Text(verbatim: name(app) + (app == standard ? " " + String(localized: "(padrão)") : ""))
                    } icon: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    }
                }
            }
        }
    }

    private func name(_ app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// The WhatsApp Mac app has no share extension, so it never appears under "Compartilhar".
/// It does open images, audio and video handed to it, then asks for the chat.
enum WhatsApp {
    static var app: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp")
    }

    static func accepts(_ url: URL) -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return [UTType.image, .audio, .movie].contains { type.conforms(to: $0) }
    }
}

/// Toolbar share button (disabled with nothing selected).
struct ShareButton: View {
    let urls: [URL]

    var body: some View {
        if urls.isEmpty {
            Button("Compartilhar", systemImage: "square.and.arrow.up") {}
                .disabled(true)
                .help("Selecione um ou mais itens para compartilhar")
        } else {
            ShareLink(items: urls) {
                Label("Compartilhar", systemImage: "square.and.arrow.up")
            }
            .help("Compartilhar por e-mail, AirDrop, Mensagens e outros apps instalados")
        }
    }
}

struct StatusBar: View {
    @Bindable var model: SearchModel

    var body: some View {
        HStack(spacing: 8) {
            if let busy = model.busy {
                ProgressView().controlSize(.small)
                Text(busy)
                Spacer()
                if model.removing {
                    Button("Parar", systemImage: "stop.fill", action: model.stop)
                        .controlSize(.small)
                        .help("Para depois do grupo atual; o que já foi para a Lixeira pode voltar por Devolver")
                }
            } else if model.searching {
                ProgressView().controlSize(.small)
                if let progress = model.progressText {
                    Text(verbatim: progress)
                } else {
                    Text("Procurando \(model.lastPattern)… \(model.rows.count) encontrados")
                }
                Spacer()
                Button("Parar", systemImage: "stop.fill", action: model.stop)
                    .controlSize(.small)
            } else {
                Text(verbatim: summary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(summary)
                Spacer()
                if model.isDuplicates, !model.rows.isEmpty {
                    Button("Remover todos os duplicados", systemImage: "trash", action: model.removeAllDuplicates)
                        .controlSize(.small)
                        .help("Manda para a Lixeira todas as cópias, mantendo o arquivo mais antigo de cada grupo")
                }
            }
            // Lives here, not in the toolbar: with the view buttons the toolbar overflowed and
            // hid it behind ».
            Toggle("Incluir arquivos do sistema", isOn: $model.includeSystem)
                .toggleStyle(.checkbox)
                .help("Procura também em pastas ocultas, do sistema, dentro de apps e de programação")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 32)
    }

    private var summary: String {
        let count = model.rows.count
        let size = ByteCountFormatter.string(fromByteCount: model.totalSize, countStyle: .file)
        var text = (count == 1 ? String(localized: "1 item") : String(localized: "\(count.formatted()) itens")) + " · \(size)"
        if !model.selection.isEmpty { text += " · " + String(localized: "\(model.selection.count.formatted()) selecionado(s)") }
        if model.isDuplicates {
            let (groups, bytes) = model.duplicateSavings
            let count = model.duplicateTotals.files
            let seconds = model.elapsed.formatted(.number.precision(.fractionLength(1)))
            text = groups == 0
                ? String(localized: "Nenhum arquivo duplicado · comparou \(model.examined.formatted()) arquivos em \(seconds) s")
                : String(localized: "\(groups.formatted()) grupos iguais · \(count.formatted()) arquivos · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) a liberar · \(seconds) s")
            if !model.selection.isEmpty { text += " · " + String(localized: "\(model.selection.count.formatted()) selecionado(s)") }
            if model.protectedLeftOut > 0 {
                text += " · " + String(localized: "\(model.protectedLeftOut.formatted()) de projetos e repositórios ficaram de fora")
            }
            if model.wasStopped { text += " · " + String(localized: "interrompida") }
            if count > model.rows.count { text += " · " + String(localized: "mostrando os primeiros \(model.rows.count.formatted())") }
            return text
        }
        if model.isSearchResult {
            let seconds = model.elapsed.formatted(.number.precision(.fractionLength(1)))
            text += " · \(model.lastPattern) · " + String(localized: "examinou \(model.examined.formatted()) em \(seconds) s")
            if model.wasStopped { text += " · " + String(localized: "interrompida") }
        }
        if count > SearchModel.shownLimit { text += " · " + String(localized: "mostrando os primeiros \(SearchModel.shownLimit.formatted())") }
        return text
    }
}

/// Folders a search could not read. It asks for Full Disk Access only when that is what is
/// missing; folders that belong to someone else stay closed to every app, and saying otherwise
/// sent people to turn on a switch that was already on.
struct FullDiskAccessBanner: View {
    let count: Int
    let needsAccess: Bool

    /// The system's privacy database opens only for an app that has Full Disk Access — as it
    /// stands now: a switch turned on while Acha.i was open counts only after it reopens.
    static var hasAccess: Bool {
        guard let file = FileHandle(forReadingAtPath: "/Library/Application Support/com.apple.TCC/TCC.db") else { return false }
        try? file.close()
        return true
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
            if needsAccess {
                Text(count == 1
                     ? String(localized: "1 pasta não pôde ser lida porque o Acha.i ainda não tem Acesso Total ao Disco. Ligue a chave dele e depois feche (⌘Q) e abra o Acha.i.")
                     : String(localized: "\(count.formatted()) pastas não puderam ser lidas porque o Acha.i ainda não tem Acesso Total ao Disco. Ligue a chave dele e depois feche (⌘Q) e abra o Acha.i."))
            } else {
                Text(count == 1
                     ? String(localized: "1 pasta não pôde ser lida: o macOS não deixa nenhum app abri-la.")
                     : String(localized: "\(count.formatted()) pastas não puderam ser lidas: o macOS não deixa nenhum app abri-las."))
            }
            Spacer()
            if needsAccess {
                Button("Abrir Ajustes") {
                    let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
                    if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.yellow.opacity(0.15))
    }
}
