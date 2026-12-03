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

    var body: some View {
        ContentView(model: model, start: start)
            .frame(minWidth: 900, minHeight: 480)
            .focusedSceneValue(\.searchModel, model)
            .background(WindowAccessor { window in
                Windows.register(window, model)
                Windows.joinPendingTab(window)
            })
            .onAppear { KeyHandler.install() }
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
