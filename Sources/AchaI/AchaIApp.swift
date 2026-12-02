import AppKit
import Quartz
import SwiftUI

@main
struct AchaIApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = SearchModel()

    var body: some Scene {
        Window("Acha.i", id: "principal") {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 480)
                .onAppear { KeyHandler.install(model) }
        }
        .commands { MenuCommands(model: model) }
    }
}

/// The menu bar, with Finder's shortcuts. Menu shortcuts work wherever the focus is in the
/// window (keys handled by the list itself did not: ⌘⌫ never reached it).
struct MenuCommands: Commands {
    let model: SearchModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nova pasta", action: model.newFolder)
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Abrir") { model.open() }
                .keyboardShortcut("o")
            Button("Informações") { model.showInfo() }
                .keyboardShortcut("i")
            Button("Renomear") { model.startRename() }
            Button("Duplicar") { model.duplicate() }
                .keyboardShortcut("d")
            Button("Comprimir") { model.compress() }
            Divider()
            Button("Mover para a Lixeira") {
                // In the search field ⌘⌫ deletes text; files go only when the list has focus.
                if !KeyHandler.isEditingText { model.trash() }
            }
            .keyboardShortcut(.delete)
        }
        // ⌘X ⌘C ⌘V ⌘A act on files, or on text while typing in a field.
        CommandGroup(replacing: .pasteboard) {
            Button("Recortar") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.cut(_:))) : model.copyToPasteboard(cut: true)
            }
            .keyboardShortcut("x")
            Button("Copiar") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.copy(_:))) : model.copyToPasteboard()
            }
            .keyboardShortcut("c")
            Button("Colar") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.paste(_:))) : model.paste()
            }
            .keyboardShortcut("v")
            Button("Selecionar tudo") {
                KeyHandler.isEditingText ? KeyHandler.text(#selector(NSText.selectAll(_:))) : model.selectAll()
            }
            .keyboardShortcut("a")
        }
        CommandGroup(after: .newItem) {
            Button("Procurar duplicados", action: model.findDuplicates)
                .keyboardShortcut("d", modifiers: [.command, .shift])
        }
        CommandMenu("Ir") {
            Button("Voltar", action: model.goBack).keyboardShortcut("[")
            Button("Avançar", action: model.goForward).keyboardShortcut("]")
            Button("Pasta acima", action: model.goUp).keyboardShortcut(.upArrow)
        }
        CommandGroup(before: .toolbar) {
            Button("Ícones") { model.viewMode = .icons }.keyboardShortcut("1")
            Button("Lista") { model.viewMode = .list }.keyboardShortcut("2")
            Button("Colunas") { model.viewMode = .columns }.keyboardShortcut("3")
            Divider()
            Button("Pré-visualizar (espaço)") { model.quickLook() }
            Divider()
        }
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

    static func install(_ model: SearchModel) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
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
        installClickToRename(model)
    }

    /// Finder's slow second click: a single click on the item that was already selected edits
    /// its name, once the double-click time passes without a second click or a drag.
    ///
    /// Decided on mouse down: a list tracks the rest of the click (drag, mouse up) itself, so
    /// those events never reach a window-level monitor. Click detectors on list rows are not an
    /// option either, they stop the rows from being selected.
    private static func installClickToRename(_ model: SearchModel) {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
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
        scheduleSnapshotIfAsked()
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

