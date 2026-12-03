import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Arquivo › Imprimir. PDFs, images and text are printed by Acha.i itself, through the macOS
/// print window: it stays open even with no printer set up, and offers PDF › Save as PDF.
/// (Asking another app to print, as Finder does, made that window close when no printer was
/// configured.) Other kinds open in their own app, to print from there.
@MainActor
enum Printing {
    static func print(_ files: [URL]) {
        var elsewhere: [URL] = []
        for url in files {
            if let operation = operation(for: url) {
                operation.jobTitle = url.deletingPathExtension().lastPathComponent
                operation.showsPrintPanel = true
                operation.showsProgressPanel = true
                operation.printPanel.options.insert([.showsCopies, .showsPageRange, .showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
                operation.run()
            } else {
                elsewhere.append(url)
            }
        }
        if !elsewhere.isEmpty {
            NSWorkspace.shared.open(elsewhere, withApplicationAt: NSWorkspace.shared.urlForApplication(toOpen: elsewhere[0])
                ?? URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
            Dialogs.inform(elsewhere.count == 1
                ? String(localized: "“\(elsewhere[0].lastPathComponent)” foi aberto no app dele. Use ⌘P lá para imprimir.")
                : String(localized: "Os arquivos foram abertos nos apps deles. Use ⌘P lá para imprimir."))
        }
    }

    /// A print job for the file, or nil when Acha.i cannot draw that kind of file.
    static func operation(for url: URL) -> NSPrintOperation? {
        guard let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType else { return nil }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        if type.conforms(to: .pdf), let document = PDFDocument(url: url) {
            return document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true)
        }
        let page = info.imageablePageBounds.size
        if type.conforms(to: .image), let image = NSImage(contentsOf: url) {
            // Fit the picture in the printable area, keeping its proportions.
            let scale = min(page.width / max(image.size.width, 1), page.height / max(image.size.height, 1), 1)
            let view = NSImageView(frame: NSRect(origin: .zero, size: NSSize(width: image.size.width * scale,
                                                                              height: image.size.height * scale)))
            view.image = image
            view.imageScaling = .scaleProportionallyUpOrDown
            info.isHorizontallyCentered = true
            info.isVerticallyCentered = true
            return NSPrintOperation(view: view, printInfo: info)
        }
        if type.conforms(to: .text) || type.conforms(to: .rtf) || type.conforms(to: .rtfd),
           let text = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: page.width, height: page.height))
            view.textStorage?.setAttributedString(text)
            view.sizeToFit()
            return NSPrintOperation(view: view, printInfo: info)
        }
        return nil
    }
}
