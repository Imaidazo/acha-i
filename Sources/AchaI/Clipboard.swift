import AchaiCore
import AppKit
import Observation
import SwiftUI

/// Editar › Mostrar Área de Transferência: the files copied or cut lately, in Acha.i or in any
/// other app, kept between launches (only their paths). The Mac's own clipboard keeps just the
/// last thing; this keeps up to the number set in Ajustes › Avançado.
@MainActor
@Observable
final class Clipboard {
    static let shared = Clipboard()

    private(set) var history: ClipHistory
    private var lastChange = NSPasteboard.general.changeCount
    private var timer: Timer?
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Acha.i/area-de-transferencia.json")

    private init() {
        history = ClipHistory.load(from: file)
    }

    /// The entries to show: at most the number set in Ajustes.
    var entries: [ClipHistory.Entry] { Array(history.entries.prefix(Pref.historyLimit)) }

    /// Watches the clipboard while Acha.i is open (macOS has no notification for it: polling
    /// its change counter twice a second costs nothing).
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { Clipboard.shared.check() }
        }
    }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        let urls = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        add(urls, cut: false, source: NSWorkspace.shared.frontmostApplication?.localizedName)
    }

    /// ⌘C / ⌘X in Acha.i (knows whether it was a cut, which the clipboard itself does not say).
    func record(_ urls: [URL], cut: Bool) {
        lastChange = NSPasteboard.general.changeCount
        add(urls, cut: cut, source: "Acha.i")
    }

    private func add(_ urls: [URL], cut: Bool, source: String?) {
        guard Pref.bool(Pref.historyOn, default: true) else { return }
        history.add(ClipHistory.Entry(paths: urls.map(\.path), cut: cut, source: source), limit: Pref.historyLimit)
        history.save(to: file)
    }

    /// Colar aqui: into the folder of the window in front. A cut entry moves its files the
    /// first time (and is then a copy at the new place); otherwise the files are copied.
    func paste(_ entry: ClipHistory.Entry, into model: SearchModel) {
        guard let destination = model.targetFolder else { return }
        let present = entry.urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !present.isEmpty else { return }
        if entry.cut {
            model.performTransfer(.move, present, to: destination)
            history.moved(entry.id, to: present.map { destination.appendingPathComponent($0.lastPathComponent).path })
            history.save(to: file)
        } else {
            model.performTransfer(.copy, present, to: destination)
        }
    }

    /// Puts the entry back on the Mac's clipboard, for ⌘V here or in any other app.
    func putOnClipboard(_ entry: ClipHistory.Entry) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(entry.urls as [NSURL])
        lastChange = board.changeCount
        if entry.cut { SearchModel.markCut(entry.urls) }
    }

    func remove(_ entry: ClipHistory.Entry) {
        history.remove(entry.id)
        history.save(to: file)
    }

    func clear() {
        history.clear()
        history.save(to: file)
    }
}

/// The history window.
struct ClipboardView: View {
    @State private var clipboard = Clipboard.shared
    @State private var selection: UUID?
    @AppStorage(Pref.historyOn) private var historyOn = true

    var body: some View {
        VStack(spacing: 0) {
            if !historyOn {
                Text("O histórico está desligado em Ajustes › Avançado.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if clipboard.entries.isEmpty {
                Text("Nada copiado ainda. Os arquivos que você copiar ou recortar, aqui ou em outros apps, aparecem nesta lista.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(clipboard.entries, selection: $selection) { entry in
                    ClipRow(entry: entry)
                        .tag(entry.id)
                        .contextMenu {
                            Button("Colar aqui") { paste(entry) }
                            Button("Pôr na área de transferência") { clipboard.putOnClipboard(entry) }
                            Divider()
                            Button("Remover do histórico") { clipboard.remove(entry) }
                        }
                }
                .contextMenu(forSelectionType: UUID.self) { _ in } primaryAction: { ids in
                    if let entry = clipboard.entries.first(where: { ids.contains($0.id) }) { paste(entry) }
                }
            }
            Divider()
            HStack {
                Button("Limpar histórico", role: .destructive) { clipboard.clear(); selection = nil }
                    .disabled(clipboard.entries.isEmpty)
                Spacer()
                Button("Pôr na área de transferência") { if let entry = selected { clipboard.putOnClipboard(entry) } }
                    .disabled(selected == nil)
                Button("Colar aqui") { if let entry = selected { paste(entry) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected == nil || Windows.current?.targetFolder == nil)
                    .help("Cola na pasta da janela do Acha.i que está na frente")
            }
            .padding(12)
        }
        .frame(minWidth: 460, minHeight: 360)
    }

    private var selected: ClipHistory.Entry? {
        clipboard.entries.first { $0.id == selection }
    }

    private func paste(_ entry: ClipHistory.Entry) {
        guard let model = Windows.current else { return }
        clipboard.paste(entry, into: model)
    }
}

private struct ClipRow: View {
    let entry: ClipHistory.Entry

    var body: some View {
        let urls = entry.urls
        let present = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: urls[0].path))
                .resizable().frame(width: 32, height: 32)
                .opacity(present.isEmpty ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: urls.count == 1 ? urls[0].lastPathComponent
                     : String(localized: "\(urls[0].lastPathComponent) e mais \((urls.count - 1).formatted())"))
                    .lineLimit(1)
                Text(verbatim: details(present: present.count))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private func details(present: Int) -> String {
        var parts = [entry.date.formatted(date: .abbreviated, time: .shortened)]
        if let source = entry.source { parts.append(source) }
        if entry.cut { parts.append(String(localized: "recortado")) }
        if present == 0 { parts.append(String(localized: "não existe mais")) }
        else if present < entry.paths.count { parts.append(String(localized: "alguns não existem mais")) }
        parts.append(entry.urls[0].deletingLastPathComponent().path)
        return parts.joined(separator: " · ")
    }
}
