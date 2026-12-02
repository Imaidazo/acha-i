import AppKit

/// Test hook: posts a real mouse click (down + up) on a row of the main list, through the
/// normal event queue — the list and the click monitors see it exactly like a user's click.
/// Needs no Accessibility permission, because the events never leave the app.
@MainActor
enum TestClicks {
    static func click(rowNamed name: String, in model: SearchModel, double: Bool = false) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) && $0.sheetParent == nil }),
              let index = model.rows.firstIndex(where: { $0.name == name }),
              let table = contentTable(in: window) else { return }
        let rect = table.rect(ofRow: index)
        let point = table.convert(NSPoint(x: rect.minX + 60, y: rect.midY), to: nil)
        for count in double ? [1, 2] : [1] {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
    }

    /// The biggest table in the window that is not in the sidebar.
    private static func contentTable(in window: NSWindow) -> NSTableView? {
        var tables: [NSTableView] = []
        var stack: [NSView] = window.contentView.map { [$0] } ?? []
        while let view = stack.popLast() {
            if let table = view as? NSTableView { tables.append(table) }
            stack.append(contentsOf: view.subviews)
        }
        return tables.max { a, b in a.convert(a.bounds, to: nil).minX < b.convert(b.bounds, to: nil).minX }
    }
}
