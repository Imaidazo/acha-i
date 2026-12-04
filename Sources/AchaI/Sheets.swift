import AchaiCore
import AppKit
import Network
import SwiftUI
import UniformTypeIdentifiers

// MARK: Path

/// "Externo › Documentos › Contas › Fatura.pdf". Folders in the trail are clickable.
struct PathBar: View {
    let url: URL
    var onOpen: ((URL) -> Void)?

    var body: some View {
        let steps = PathBar.steps(to: url)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 {
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    Button {
                        onOpen?(step.url)
                    } label: {
                        Label {
                            Text(verbatim: step.name).lineLimit(1)
                        } icon: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: step.url.path))
                                .resizable().frame(width: 14, height: 14)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(onOpen == nil || index == steps.count - 1 && !PathBar.isFolder(step.url))
                    .help(step.url.path)
                }
            }
        }
    }

    struct Step { let name: String; let url: URL }

    /// From the disk down to the item.
    static func steps(to url: URL) -> [Step] {
        let volume = (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume ?? URL(fileURLWithPath: "/")
        let volumeName = (try? volume.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
            ?? volume.lastPathComponent
        var steps = [Step(name: volumeName, url: volume)]
        let inner = url.standardizedFileURL.pathComponents.dropFirst(volume.standardizedFileURL.pathComponents.count)
        var current = volume
        for part in inner {
            current.appendPathComponent(part)
            steps.append(Step(name: FileManager.default.displayName(atPath: current.path), url: current))
        }
        return steps
    }

    static func isFolder(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }
}

// MARK: Folder picker

/// Destination for "Copiar para…" / "Mover para…", chosen inside Acha.i.
struct FolderPickerSheet: View {
    let mode: FileOps.Mode
    let items: [URL]
    let start: URL?
    let onDone: (URL?) -> Void

    @State private var volumes = FolderNode.volumes()
    @State private var selection: FolderNode?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(mode == .copy ? String(localized: "Copiar para…") : String(localized: "Mover para…")).font(.headline)
            Text(items.count == 1 ? "“\(items[0].lastPathComponent)”" : String(localized: "\(items.count.formatted()) itens"))
                .foregroundStyle(.secondary)
            List(selection: $selection) {
                ForEach(volumes) { FolderTreeRow(node: $0) }
            }
            .frame(minHeight: 280)
            if let selection {
                PathBar(url: selection.url)
            } else {
                Text("Escolha a pasta de destino na árvore.").foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Nova pasta", systemImage: "folder.badge.plus") { createFolder() }
                    .disabled(selection == nil)
                Spacer()
                Button("Cancelar", role: .cancel) { onDone(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .copy ? String(localized: "Copiar") : String(localized: "Mover")) { onDone(selection?.url) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func createFolder() {
        guard let parent = selection else { return }
        do {
            _ = try FileOps.newFolder(in: parent.url)
            Task { await parent.reloadChildren() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Name (rename / create folder)

/// Asks for a name: "Renomear" an item, or "Criar" a folder (nothing exists until "Criar").
struct NameSheet: View {
    let title: String
    let action: String
    let placeholder: String
    let onSubmit: (String) -> String?
    let onCancel: () -> Void

    @State private var name: String
    @State private var error: String?

    init(title: String, action: String, initial: String, placeholder: String = String(localized: "Nome"),
         onSubmit: @escaping (String) -> String?, onCancel: @escaping () -> Void) {
        self.title = title
        self.action = action
        self.placeholder = placeholder
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _name = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            TextField(placeholder, text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button(action, action: submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private func submit() {
        error = onSubmit(name)
    }
}

// MARK: Info

/// Finder's "Obter Informações", with the full path on top.
struct InfoSheet: View {
    let url: URL
    let onOpen: (URL) -> Void
    let onClose: () -> Void

    @State private var lines: [(String, String)] = []
    @State private var folderSize = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Thumbnail(url: url, size: 48)
                Text(verbatim: url.lastPathComponent).font(.title3.bold()).textSelection(.enabled)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Caminho").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    PathBar(url: url) { onOpen($0) }
                }
                Divider()
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    GridRow {
                        Text(line.0).foregroundStyle(.secondary)
                        Text(verbatim: line.1 == "…" ? folderSize : line.1).textSelection(.enabled)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Fechar", action: onClose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .task {
            lines = InfoSheet.describe(url)
            if PathBar.isFolder(url) {
                folderSize = String(localized: "calculando…")
                let target = url
                folderSize = await Task.detached(priority: .userInitiated) { InfoSheet.folderTotals(target) }.value
            }
        }
    }

    nonisolated static func describe(_ url: URL) -> [(String, String)] {
        let keys: Set<URLResourceKey> = [
            .contentTypeKey, .fileSizeKey, .totalFileAllocatedSizeKey, .creationDateKey,
            .contentModificationDateKey, .contentAccessDateKey, .isUserImmutableKey, .isHiddenKey,
            .hasHiddenExtensionKey,
        ]
        let v = try? url.resourceValues(forKeys: keys)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let date: (Date?) -> String = { $0?.formatted(date: .long, time: .shortened) ?? "—" }
        let bytes: (Int) -> String = {
            let short = ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
            return $0 < 1000 ? short : "\(short) (\($0.formatted()) bytes)"
        }

        var out: [(String, String)] = []
        out.append((String(localized: "Tipo"), v?.contentType?.localizedDescription ?? "—"))
        if PathBar.isFolder(url) {
            out.append((String(localized: "Tamanho"), "…"))
        } else {
            out.append((String(localized: "Tamanho"), v?.fileSize.map(bytes) ?? "—"))
            if let onDisk = v?.totalFileAllocatedSize {
                out.append((String(localized: "Em disco"), ByteCountFormatter.string(fromByteCount: Int64(onDisk), countStyle: .file)))
            }
        }
        out.append((String(localized: "Onde"), url.deletingLastPathComponent().path))
        out.append((String(localized: "Criado"), date(v?.creationDate)))
        out.append((String(localized: "Modificado"), date(v?.contentModificationDate)))
        out.append((String(localized: "Último acesso"), date(v?.contentAccessDate)))
        if let extra = details(url, type: v?.contentType) { out.append(extra) }
        if let version = Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String {
            out.append((String(localized: "Versão"), version))
        }
        if let owner = attrs?[.ownerAccountName] as? String { out.append((String(localized: "Proprietário"), owner)) }
        if let mode = attrs?[.posixPermissions] as? Int { out.append((String(localized: "Permissões"), permissions(mode))) }
        let tags = Tags.of(url)
        if !tags.isEmpty { out.append((String(localized: "Etiquetas"), tags.map(TagCatalog.title(of:)).joined(separator: ", "))) }
        out.append((String(localized: "Bloqueado"), v?.isUserImmutable == true ? String(localized: "Sim") : String(localized: "Não")))
        if v?.isHidden == true { out.append((String(localized: "Oculto"), String(localized: "Sim"))) }
        if v?.hasHiddenExtension == true { out.append((String(localized: "Extensão"), String(localized: "oculta"))) }
        return out
    }

    /// Image dimensions or PDF page count, as Finder's "Mais Informações".
    nonisolated static func details(_ url: URL, type: UTType?) -> (String, String)? {
        guard let type else { return nil }
        if type.conforms(to: .pdf), let doc = CGPDFDocument(url as CFURL) {
            return (String(localized: "Páginas"), "\(doc.numberOfPages)")
        }
        if type.conforms(to: .image),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int {
            return (String(localized: "Dimensões"), "\(w) × \(h)")
        }
        return nil
    }

    nonisolated static func permissions(_ mode: Int) -> String {
        let who = [(String(localized: "Você"), 6), (String(localized: "Grupo"), 3), (String(localized: "Todos"), 0)]
        return who.map { name, shift in
            let r = mode >> shift & 4 != 0, w = mode >> shift & 2 != 0
            return "\(name): " + (r && w ? String(localized: "leitura e gravação") : r ? String(localized: "só leitura") : w ? String(localized: "só gravação") : String(localized: "sem acesso"))
        }.joined(separator: " · ")
    }

    nonisolated static func folderTotals(_ url: URL) -> String {
        var total: Int64 = 0, count = 0
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        while let item = walker?.nextObject() as? URL {
            count += 1
            total += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return String(localized: "\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)) em disco · \(count.formatted()) itens")
    }
}

// MARK: Network (Ir › Rede)

/// Computers on the local network that share folders (SMB or AFP), found the way Finder finds
/// them (Bonjour). Picking one connects to it.
struct NetworkSheet: View {
    let onDone: (String?) -> Void
    @State private var computers: [String] = []
    @State private var browsers: [NWBrowser] = []
    @State private var searching = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rede").font(.headline)
            if computers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if searching {
                        HStack { ProgressView().controlSize(.small); Text("Procurando computadores na rede…") }
                    } else {
                        Text("Nenhum computador compartilhando pastas foi encontrado.")
                        Text("Nos outros Macs, ligue Ajustes do Sistema › Geral › Compartilhamento › Compartilhamento de Arquivos. Para um servidor com endereço conhecido, use Ir › Conectar ao servidor (⌘K).")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
            } else {
                List(computers, id: \.self) { name in
                    Button {
                        onDone("smb://" + (name.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? name) + "._smb._tcp.local")
                    } label: {
                        Label(name, systemImage: "desktopcomputer")
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 200)
            }
            HStack {
                Spacer()
                Button("Fechar") { onDone(nil) }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear(perform: browse)
        .onDisappear { browsers.forEach { $0.cancel() } }
    }

    private func browse() {
        for type in ["_smb._tcp", "_afpovertcp._tcp"] {
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { results, _ in
                let names = results.compactMap { result -> String? in
                    if case let .service(name, _, _, _) = result.endpoint { return name }
                    return nil
                }
                DispatchQueue.main.async {
                    computers = Array(Set(computers + names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { searching = false }
    }
}
