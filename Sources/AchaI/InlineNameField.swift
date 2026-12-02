import AppKit
import SwiftUI

/// The name turned into a text field, as in Finder: the part before the extension comes
/// selected; Enter confirms, Esc cancels, clicking elsewhere confirms.
struct InlineNameField: NSViewRepresentable {
    let name: String
    let onDone: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: name)
        field.delegate = context.coordinator
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.focusRingType = .exterior
        // Opaque, as in Finder: on a selected (blue) row a transparent field is hard to read.
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.textColor = .textColor
        field.lineBreakMode = .byTruncatingMiddle
        field.cell?.usesSingleLineMode = true
        DispatchQueue.main.async {
            guard let window = field.window else { return }
            window.makeFirstResponder(field)
            let ext = (name as NSString).pathExtension
            let base = ext.isEmpty || name.hasPrefix(".") ? name.utf16.count : name.utf16.count - ext.utf16.count - 1
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: base)
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        private let onDone: (String?) -> Void
        private var finished = false

        init(onDone: @escaping (String?) -> Void) {
            self.onDone = onDone
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                finish(control.stringValue)
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                finish(nil)
                return true
            }
            return false
        }

        /// Focus left the field (a click elsewhere): keep what was typed.
        func controlTextDidEndEditing(_ notification: Notification) {
            finish((notification.object as? NSTextField)?.stringValue)
        }

        private func finish(_ value: String?) {
            guard !finished else { return }
            finished = true
            onDone(value)
        }
    }
}
