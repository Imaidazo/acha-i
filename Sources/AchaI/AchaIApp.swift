import AppKit
import Quartz
import SwiftUI

@main
struct AchaIApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // Any number of windows and tabs, each with its own folder (the value: where it opens).
        WindowGroup("Acha.i", id: "principal", for: WindowStart.self) { $start in
            BrowserWindow(start: start?.folder)
        }
        .commands {
            MenuCommands()
            SidebarCommands()   // Visualizar › Ocultar/Mostrar barra lateral (⌃⌘S)
            ToolbarCommands()   // Visualizar › Ocultar barra de ferramentas
        }

        Settings {
            SettingsView()
        }

        Window(String(localized: "Área de Transferência"), id: "area") {
            ClipboardView()
        }
        .defaultSize(width: 520, height: 440)

        Window(String(localized: "Ajuda do Acha.i"), id: "ajuda") {
            HelpView()
        }
        .defaultSize(width: 640, height: 720)
    }
}

/// The window the menus act on (the one in front).
struct SearchModelKey: FocusedValueKey {
    typealias Value = SearchModel
}

extension FocusedValues {
    var searchModel: SearchModel? {
        get { self[SearchModelKey.self] }
        set { self[SearchModelKey.self] = newValue }
    }
}

/// The menu bar, with Finder's menus and shortcuts. Menu shortcuts work wherever the focus is
/// in the window (keys handled by the list itself did not: ⌘⌫ never reached it).
struct MenuCommands: Commands {
    @FocusedValue(\.searchModel) private var model: SearchModel?
    @Environment(\.openWindow) private var openWindow

    private var here: URL {
        model?.targetFolder ?? model?.folder ?? FileManager.default.homeDirectoryForCurrentUser
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // New windows and tabs open where the window in front is, as in Finder.
            Button("Nova janela") { openWindow(id: "principal", value: WindowStart(folder: here)) }
                .keyboardShortcut("n")
            Button("Nova aba") {
                Windows.requestTab(from: NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow)
                openWindow(id: "principal", value: WindowStart(folder: here))
            }
            .keyboardShortcut("t")
            Button("Nova pasta") { model?.newFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Buscar") { Windows.focusSearch() }
                .keyboardShortcut("f")
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Abrir") { model?.open() }
                .keyboardShortcut("o")
            Button("Informações") { model?.showInfo() }
                .keyboardShortcut("i")
            Button("Renomear") { model?.startRename() }
            Button("Duplicar") { model?.duplicate() }
                .keyboardShortcut("d")
            Button("Comprimir") { model?.compress() }
            Divider()
            ShareMenu(urls: model?.selectedRows().map(\.url) ?? [])
            if let model {
                TagMenu(model: model, urls: model.selectedRows().map(\.url))
                    .disabled(model.selection.isEmpty)
            }
            Divider()
            Button("Procurar duplicados") { model?.findDuplicates() }
                .keyboardShortcut("d", modifiers: [.command, .shift, .option])
            Divider()
            Button("Mover para a Lixeira") {
                // In the search field ⌘⌫ deletes text; files go only when the list has focus.
                if !KeyHandler.isEditingText { model?.trash() }
            }
            .keyboardShortcut(.delete)
        }
        CommandGroup(replacing: .printItem) {
            Button("Imprimir…") { model?.printSelection() }
                .keyboardShortcut("p")
                .disabled(model?.selectedRows().contains { !$0.isDirectory } != true)
        }
        // ⌘X ⌘C ⌘V ⌘A act on files, or on text while typing in a field.
        CommandGroup(replacing: .pasteboard) {
            Button("Recortar") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.cut(_:))) : model?.copyToPasteboard(cut: true)
            }
            .keyboardShortcut("x")
            Button("Copiar") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.copy(_:))) : model?.copyToPasteboard()
            }
            .keyboardShortcut("c")
            Button("Colar") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.paste(_:))) : model?.paste()
            }
            .keyboardShortcut("v")
            Button("Selecionar tudo") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.selectAll(_:))) : model?.selectAll()
            }
            .keyboardShortcut("a")
            Divider()
            Button("Mostrar Área de Transferência") { openWindow(id: "area") }
        }
        CommandMenu("Ir") {
            Button("Voltar") { model?.goBack() }.keyboardShortcut("[")
            Button("Avançar") { model?.goForward() }.keyboardShortcut("]")
            Button("Pasta acima") { model?.goUp() }.keyboardShortcut(.upArrow)
            Divider()
            // Finder's places, with Finder's shortcuts.
            ForEach(GoPlace.all) { place in
                Button(place.name) { model?.navigate(to: place.url) }
                    .keyboardShortcut(place.key, modifiers: place.modifiers)
                    .disabled(!FileManager.default.fileExists(atPath: place.url.path))
            }
            Button("AirDrop…") {
                if let urls = model?.selectedRows().map(\.url), !urls.isEmpty {
                    NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(model?.selection.isEmpty != false)
            Divider()
            Menu("Pastas recentes") {
                ForEach(model?.recentFolders ?? [], id: \.self) { url in
                    Button(FileManager.default.displayName(atPath: url.path)) { model?.navigate(to: url) }
                }
            }
            Divider()
            Button("Ir para a pasta…") { model?.sheet = .goToFolder }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Button("Conectar ao servidor…") { model?.sheet = .connectToServer }
                .keyboardShortcut("k")
            Button("Rede…") { model?.sheet = .network }
                .keyboardShortcut("k", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            Button("Ícones") { model?.viewMode = .icons }.keyboardShortcut("1")
            Button("Lista") { model?.viewMode = .list }.keyboardShortcut("2")
            Button("Colunas") { model?.viewMode = .columns }.keyboardShortcut("3")
            Divider()
            Menu("Ordenar por") {
                Button("Nome") { model?.sort(by: KeyPathComparator(\Row.name, comparator: .localizedStandard)) }
                Button("Tipo") { model?.sort(by: KeyPathComparator(\Row.kind, comparator: .localizedStandard)) }
                Button("Data de modificação") { model?.sort(by: KeyPathComparator(\Row.modified, order: .reverse)) }
                Button("Tamanho") { model?.sort(by: KeyPathComparator(\Row.size, order: .reverse)) }
            }
            Divider()
            Button(model?.showPathBar == false ? "Mostrar barra de caminho" : "Ocultar barra de caminho") {
                model?.showPathBar.toggle()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            Button(model?.showStatusBar == false ? "Mostrar barra de estado" : "Ocultar barra de estado") {
                model?.showStatusBar.toggle()
            }
            .keyboardShortcut("/")
            Divider()
            Button("Aumentar ícones") { if let m = model { m.iconSize = min(m.iconSize + 16, 160) } }
                .keyboardShortcut("+")
            Button("Diminuir ícones") { if let m = model { m.iconSize = max(m.iconSize - 16, 32) } }
                .keyboardShortcut("-")
            Divider()
            Button("Pré-visualizar (espaço)") { model?.quickLook() }
            Divider()
            Button("Mostrar ou ocultar barra de abas") { NSApp.sendAction(#selector(NSWindow.toggleTabBar(_:)), to: nil, from: nil) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Mostrar todas as abas") { NSApp.sendAction(#selector(NSWindow.toggleTabOverview(_:)), to: nil, from: nil) }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
            Divider()
        }
        CommandGroup(after: .windowArrangement) {
            Divider()
            Button("Juntar todas as janelas") { NSApp.sendAction(#selector(NSWindow.mergeAllWindows(_:)), to: nil, from: nil) }
            Button("Mover aba para nova janela") { NSApp.sendAction(#selector(NSWindow.moveTabToNewWindow(_:)), to: nil, from: nil) }
        }
        CommandGroup(replacing: .help) {
            Button("Ajuda do Acha.i") { openWindow(id: "ajuda") }
                .keyboardShortcut("?")
        }
    }
}

/// A menu item that runs a closure (for the Dock menu, built in AppKit).
@MainActor
final class DockItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(runAction), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func runAction() {
        run()
    }
}

/// Arquivo › Compartilhar: the share services macOS offers for the selection (Mail, Messages,
/// AirDrop, Notes…), listed straight in the menu.
struct ShareMenu: View {
    let urls: [URL]

    var body: some View {
        Menu("Compartilhar") {
            ForEach(NSSharingService.sharingServices(forItems: urls), id: \.title) { service in
                Button(service.title) { service.perform(withItems: urls) }
            }
        }
        .disabled(urls.isEmpty)
    }
}

/// Places in Finder's Go menu, with its shortcuts.
struct GoPlace: Identifiable {
    let url: URL
    let key: KeyEquivalent
    let modifiers: EventModifiers
    /// Finder's own name where it differs from the folder's ("Computador", "Pasta pessoal").
    var title: String?
    var id: URL { url }
    var name: String { title ?? FileManager.default.displayName(atPath: url.path) }

    static var all: [GoPlace] {
        let fm = FileManager.default
        let dir = { (d: FileManager.SearchPathDirectory) in fm.urls(for: d, in: .userDomainMask)[0] }
        return [
            GoPlace(url: dir(.documentDirectory), key: "o", modifiers: [.command, .shift]),
            GoPlace(url: dir(.desktopDirectory), key: "d", modifiers: [.command, .shift]),
            GoPlace(url: dir(.downloadsDirectory), key: "l", modifiers: [.command, .option]),
            GoPlace(url: fm.homeDirectoryForCurrentUser, key: "h", modifiers: [.command, .shift],
                    title: String(localized: "Pasta pessoal")),
            GoPlace(url: URL(fileURLWithPath: "/Volumes"), key: "c", modifiers: [.command, .shift],
                    title: String(localized: "Computador")),
            GoPlace(url: fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"),
                    key: "i", modifiers: [.command, .shift]),
            GoPlace(url: URL(fileURLWithPath: "/Applications"), key: "a", modifiers: [.command, .shift]),
            GoPlace(url: URL(fileURLWithPath: "/Applications/Utilities"), key: "u", modifiers: [.command, .shift]),
        ]
    }
}

/// The space bar previews the selection, as in Finder, unless text is being typed.
@MainActor
enum KeyHandler {
    private static var monitor: Any?
    private static var clickMonitor: Any?
    /// Click-to-rename: the rename waiting for the double-click time to pass.
    private static var pendingRename: DispatchWorkItem?

    static var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSTextView
    }

    /// Sends a text command (cut, copy, paste, select all) to the field being edited.
    static func text(_ action: Selector) {
        NSApp.sendAction(action, to: nil, from: nil)
    }

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let model = Windows.current else { return event }
            let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            guard plain, model.sheet == nil, model.editingURL == nil else { return event }
            // Enter on one selected item edits its name in place, as in Finder.
            if (event.keyCode == 36 || event.keyCode == 76), !isEditingText, model.selection.count == 1 {
                model.beginRename()
                return nil
            }
            guard event.keyCode == 49 else { return event }
            // The Quick Look panel itself is key while open: space there closes it.
            if !isEditingText || NSApp.keyWindow is QLPreviewPanel {
                model.quickLook()
                return nil
            }
            return event
        }
        installClickToRename()
    }

    /// Finder's slow second click: a single click on the item that was already selected edits
    /// its name, once the double-click time passes without a second click or a drag.
    ///
    /// Decided on mouse down: a list tracks the rest of the click (drag, mouse up) itself, so
    /// those events never reach a window-level monitor. Click detectors on list rows are not an
    /// option either, they stop the rows from being selected.
    private static func installClickToRename() {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard let model = Windows.current else { return event }
            pendingRename?.cancel()
            pendingRename = nil
            // A double click on the item whose name is being edited opens it: the unused rename
            // is dropped (otherwise the click lands in the text field and nothing opens).
            if event.clickCount == 2, let editing = model.editingURL, model.selection == [editing],
               isInContentList(event) {
                model.editingURL = nil
                model.open([editing])
                return nil
            }
            let before = model.selection
            guard event.clickCount == 1, before.count == 1, model.sheet == nil, model.editingURL == nil,
                  event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
                  isInContentList(event) else { return event }
            let start = NSEvent.mouseLocation
            // Once the list has handled the click: an unchanged selection means the click hit
            // the item that was already selected (another row would have been selected instead).
            DispatchQueue.main.async {
                guard model.selection == before else { return }
                let work = DispatchWorkItem {
                    let still = hypot(NSEvent.mouseLocation.x - start.x, NSEvent.mouseLocation.y - start.y) < 4
                    if NSEvent.pressedMouseButtons == 0, still, model.selection == before,
                       model.editingURL == nil, model.sheet == nil {
                        model.beginRename()
                    }
                }
                pendingRename = work
                DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
            }
            return event
        }
    }

    /// The click landed on a list of the main area (list, columns, search results), not on the
    /// sidebar tree, the toolbar or a sheet.
    private static func isInContentList(_ event: NSEvent) -> Bool {
        // hitTest takes a point in the coordinates of the view's superview: for the window's
        // frame view that is the window's own. (Converting to the SwiftUI content view, which
        // counts from the top, sent the test to the wrong place and nothing ever matched.)
        guard let window = event.window, window.sheetParent == nil, !(window is NSPanel),
              let frame = window.contentView?.superview,
              let hit = frame.hitTest(event.locationInWindow) else { return false }
        var inTable = false
        var outermostSplit: NSSplitView?
        var view: NSView? = hit
        while let current = view {
            if current is NSTableView { inTable = true }
            if let split = current as? NSSplitView { outermostSplit = split }
            view = current.superview
        }
        // The window's outer split view holds the sidebar in its first pane.
        if let split = outermostSplit, let sidebar = split.arrangedSubviews.first, hit.isDescendant(of: sidebar) {
            return false
        }
        return inTable
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run straight from `swift run` (no .app bundle) it would start as a background process.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        // Test scripts: each line out at once, so nothing is lost if the app is stopped.
        if CommandLine.arguments.contains("--roteiro") { setvbuf(stdout, nil, _IOLBF, 0) }
        hideHelpSearch()
        Clipboard.shared.start()
        // Test switch to measure the app without the tag watcher.
        if !(CommandLine.arguments.contains("--sem-vigia") && CommandLine.arguments.contains("--roteiro")) {
            TagWatcher.shared.start()
        }
        scheduleSnapshotIfAsked()
    }

    /// macOS puts a search field in the app's help menu; with no Apple Help book it finds
    /// nothing. Pointing the help menu at an unused, empty menu removes the field. SwiftUI
    /// rebuilds the menu bar now and then, so it is redone whenever menus change.
    private let noHelp = NSMenu(title: "")
    private func hideHelpSearch() {
        NSApp.helpMenu = noHelp
        NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, NSApp.helpMenu !== self.noHelp else { return }
                NSApp.helpMenu = self.noHelp
            }
        }
    }

    /// `--foto <arquivo.png> [--espera <segundos>]`: saves a picture of the app's own window and
    /// quits. Drawing its own window needs no Screen Recording permission, so the window can be
    /// checked from the command line.
    private func scheduleSnapshotIfAsked() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--foto"), args.indices.contains(i + 1) else { return }
        let path = args[i + 1]
        let wait = args.firstIndex(of: "--espera").flatMap { Double(args[$0 + 1]) } ?? 15
        Task {
            try? await Task.sleep(for: .seconds(wait))
            snapshot(to: path)
            NSApp.terminate(nil)
        }
    }

    private func snapshot(to path: String) {
        // Sheets and the Quick Look panel are windows of their own: one picture each,
        // "<path>-2.png", "<path>-3.png"…
        let windows = NSApp.windows.filter(\.isVisible)
        let main = windows.first { !($0 is NSPanel) && $0.sheetParent == nil }
        for (index, window) in windows.filter({ $0 !== main }).enumerated() {
            guard let frame = window.contentView?.superview else { continue }
            try? Self.render(frame)?.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-\(index + 2).png")))
        }
        guard let view = main?.contentView?.superview else { return }
        try? Self.render(view)?.write(to: URL(fileURLWithPath: path))
        // The translucent sidebar does not always draw into the picture; list every table's rows too.
        var report = ""
        var stack = [view]
        while let v = stack.popLast() {
            if let table = v as? NSTableView {
                report += "\(type(of: table)) linhas=\(table.numberOfRows)\n"
                for r in 0..<min(table.numberOfRows, 12) {
                    let cell = table.view(atColumn: 0, row: r, makeIfNecessary: true)
                    report += "  " + (cell.map(Self.texts(in:)) ?? []).joined(separator: " | ") + "\n"
                }
            }
            stack.append(contentsOf: v.subviews)
        }
        // The menu bar, written out (menus never show up in a picture of the window).
        func menuLines(_ menu: NSMenu, _ depth: Int) {
            for item in menu.items where !item.isSeparatorItem {
                let key = item.keyEquivalent.isEmpty ? "" : "  [\(item.keyEquivalentModifierMask.rawValue)+\(item.keyEquivalent)]"
                let picture = item.image.map { $0.isTemplate ? "  (ícone de uma cor)" : "  (ícone colorido)" } ?? ""
                report += String(repeating: "  ", count: depth) + item.title + key + (item.isEnabled ? "" : "  (desativado)") + picture + "\n"
                if let sub = item.submenu, depth < 2 { menuLines(sub, depth + 1) }
            }
        }
        report += "== janelas\n"
        for window in NSApp.windows where window.isVisible && !(window is NSPanel) {
            report += "\(window.title) · abas no grupo: \(window.tabbedWindows?.count ?? 1)\n"
        }
        if let main = NSApp.mainMenu { report += "== menus\n"; menuLines(main, 0) }
        report += "== menu de ajuda do sistema (com o campo de busca): \(NSApp.helpMenu?.title.isEmpty == false ? NSApp.helpMenu!.title : "nenhum visível")\n"
        try? report.write(toFile: path + ".txt", atomically: true, encoding: .utf8)
    }

    /// Draws the view's layer tree (SwiftUI content lives in layers that `cacheDisplay` skips),
    /// on a white background, as PNG data.
    private static func render(_ view: NSView) -> Data? {
        let scale = view.window?.backingScaleFactor ?? 2
        let size = view.bounds.size
        guard let layer = view.layer,
              let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
        ctx.scaleBy(x: scale, y: scale)
        layer.render(in: ctx)
        guard let image = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private static func texts(in view: NSView) -> [String] {
        var out: [String] = []
        if let field = view as? NSTextField, !field.stringValue.isEmpty { out.append(field.stringValue) }
        if let value = view.accessibilityValue() as? String, !value.isEmpty { out.append(value) }
        if let label = view.accessibilityLabel(), !label.isEmpty { out.append(label) }
        return out + view.subviews.flatMap(texts(in:))
    }

    /// Right-click on Acha.i's icon in the Dock.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(DockItem(String(localized: "Nova janela")) {
            NSApp.activate()
            Windows.openNew?(Windows.current?.folder ?? FileManager.default.homeDirectoryForCurrentUser)
        })
        menu.addItem(DockItem(String(localized: "Buscar"), Windows.focusSearch))
        menu.addItem(DockItem(String(localized: "Ir para a pasta…"), Windows.goToFolder))
        return menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        TagWatcher.shared.saveNow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

