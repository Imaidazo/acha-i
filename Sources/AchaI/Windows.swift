import AppKit
import SwiftUI

/// What a new window is opened with. Each request is unique (`id`), so two windows or tabs can
/// show the same folder: with the folder alone, SwiftUI would bring the existing window forward.
struct WindowStart: Codable, Hashable {
    var folder: URL
    var id = UUID()
}

/// One Acha.i window (or tab): its own folder, selection, search and history.
struct BrowserWindow: View {
    /// Where the window opens; nil for the first window of a launch.
    let start: URL?
    @State private var model = SearchModel()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView(model: model, start: start)
            .frame(minWidth: 900, minHeight: 480)
            .focusedSceneValue(\.searchModel, model)
            .background(WindowAccessor { window in
                Windows.register(window, model)
                Windows.joinPendingTab(window)
            })
            .onAppear {
                KeyHandler.install()
                // The Dock menu lives in AppKit, which cannot open SwiftUI windows by itself.
                Windows.openNew = { folder in openWindow(id: "principal", value: WindowStart(folder: folder)) }
            }
    }
}

/// Which model belongs to which window, so keys and clicks act on the window in front, and
/// "Nova aba" can attach the new window to the one it was asked from.
@MainActor
enum Windows {
    private struct Entry {
        weak var window: NSWindow?
        weak var model: SearchModel?
    }
    private static var entries: [Entry] = []
    /// Opens a new window at a folder (set by the first window; used by the Dock menu).
    static var openNew: ((URL) -> Void)?

    /// The window in front, or a new one if none is open.
    static func frontWindow(_ then: @escaping @MainActor (NSWindow?, SearchModel?) -> Void) {
        NSApp.activate()
        if let model = current, let window = entries.first(where: { $0.model === model })?.window {
            window.makeKeyAndOrderFront(nil)
            then(window, model)
        } else {
            openNew?(FileManager.default.homeDirectoryForCurrentUser)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                then(entries.last?.window, entries.last?.model)
            }
        }
    }

    /// Buscar (Dock menu, ⌘F): the window comes forward with the cursor in its search field.
    static func focusSearch() {
        frontWindow { window, _ in
            let field = window?.toolbar?.items.compactMap { $0 as? NSSearchToolbarItem }.first
            field?.beginSearchInteraction()
        }
    }

    /// Ir para a pasta… from the Dock menu.
    static func goToFolder() {
        frontWindow { _, model in model?.sheet = .goToFolder }
    }

    /// Set by "Nova aba": the window the next new window joins as a tab.
    private static var tabParent: NSWindow?

    static func register(_ window: NSWindow, _ model: SearchModel) {
        entries.removeAll { $0.window == nil || $0.model == nil || $0.window === window }
        entries.append(Entry(window: window, model: model))
    }

    /// The model of the window in front (a sheet or the Quick Look panel count as their window).
    static var current: SearchModel? {
        let window = NSApp.keyWindow?.sheetParent ?? NSApp.mainWindow ?? NSApp.keyWindow
        return entries.first { $0.window === window }?.model ?? entries.last?.model
    }

    static func requestTab(from window: NSWindow?) {
        tabParent = window
    }

    static func joinPendingTab(_ window: NSWindow) {
        guard let parent = tabParent, parent !== window else { return }
        tabParent = nil
        parent.addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Hands the NSWindow hosting a SwiftUI view to `found`, once it is in a window.
struct WindowAccessor: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        Probe(found: found)
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        let found: @MainActor (NSWindow) -> Void

        init(found: @escaping @MainActor (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}
