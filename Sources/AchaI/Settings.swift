import AchaiCore
import SwiftUI

/// Preferences, kept in UserDefaults. The keys are read wherever the app needs them, so a
/// change in Ajustes takes effect at once in every window.
enum Pref {
    static let newWindowsOpen = "novaJanelaEm"          // NewWindowPlace.rawValue
    static let defaultView = "modoPadrao"               // ViewMode.rawValue
    static let showAllExtensions = "mostrarExtensoes"
    static let foldersFirst = "pastasPrimeiro"
    static let includeSystemByDefault = "incluirSistemaPadrao"
    static let historyOn = "historicoLigado"
    static let historySize = "historicoTamanho"
    /// Sidebar items: "barra.<id>" → shown (true when absent).
    static func sidebar(_ id: String) -> String { "barra.\(id)" }

    static var defaults: UserDefaults { .standard }

    static func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? value
    }

    /// Clipboard history size, kept within a sensible range: enough to be useful, small
    /// enough that the history window stays quick to scan.
    static let historyRange = 5...50
    static var historyLimit: Int {
        let n = defaults.object(forKey: historySize) as? Int ?? 10
        return min(max(n, historyRange.lowerBound), historyRange.upperBound)
    }
}

/// Where new windows open (Ajustes › Geral).
enum NewWindowPlace: String, CaseIterable, Identifiable {
    case startupDisk, home, desktop, documents, downloads, last
    var id: Self { self }

    var title: String {
        switch self {
        case .startupDisk: String(localized: "Disco de inicialização")
        case .home: String(localized: "Pasta pessoal")
        case .desktop: FileManager.default.displayName(atPath: url?.path ?? "")
        case .documents: FileManager.default.displayName(atPath: url?.path ?? "")
        case .downloads: FileManager.default.displayName(atPath: url?.path ?? "")
        case .last: String(localized: "Última pasta aberta")
        }
    }

    /// nil for "last": the caller uses the most recent folder.
    var url: URL? {
        let fm = FileManager.default
        switch self {
        case .startupDisk: return URL(fileURLWithPath: "/")
        case .home: return fm.homeDirectoryForCurrentUser
        case .desktop: return fm.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        case .documents: return fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        case .downloads: return fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        case .last: return nil
        }
    }

    static var current: NewWindowPlace {
        NewWindowPlace(rawValue: Pref.defaults.string(forKey: Pref.newWindowsOpen) ?? "") ?? .last
    }
}

/// Acha.i › Ajustes… (⌘,), with the tabs of Finder's settings.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("Geral", systemImage: "gearshape") }
            TagSettings()
                .tabItem { Label("Etiquetas", systemImage: "tag") }
            SidebarSettings()
                .tabItem { Label("Barra lateral", systemImage: "sidebar.left") }
            AdvancedSettings()
                .tabItem { Label("Avançado", systemImage: "gearshape.2") }
        }
        .frame(width: 520)
        .scenePadding()
    }
}

struct GeneralSettings: View {
    @AppStorage(Pref.newWindowsOpen) private var place = NewWindowPlace.last.rawValue
    @AppStorage(Pref.defaultView) private var view = ViewMode.list.rawValue

    var body: some View {
        Form {
            Picker("Novas janelas abrem em:", selection: $place) {
                ForEach(NewWindowPlace.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Picker("Visualização padrão:", selection: $view) {
                ForEach(ViewMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0.rawValue) }
            }
            Text("Vale para as janelas que forem abertas daqui em diante.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
    }
}

struct SidebarSettings: View {
    var body: some View {
        Form {
            Section("Favoritos") {
                ForEach(FolderNode.favorites(ignoringSettings: true)) { node in
                    SidebarToggle(id: FolderNode.sidebarID(node.url), title: node.name, symbol: node.symbol ?? "folder")
                }
            }
            Section("Discos e locais") {
                SidebarToggle(id: "externos", title: String(localized: "Discos externos"), symbol: "externaldrive")
                SidebarToggle(id: "icloud", title: "iCloud Drive", symbol: "icloud")
                SidebarToggle(id: "airdrop", title: "AirDrop", symbol: "dot.radiowaves.left.and.right")
                SidebarToggle(id: "lixeira", title: String(localized: "Lixeira"), symbol: "trash")
                SidebarToggle(id: "etiquetas", title: String(localized: "Etiquetas"), symbol: "tag")
            }
        }
        .formStyle(.grouped)
        .frame(height: 440)
    }
}

/// One "show in sidebar" checkbox.
struct SidebarToggle: View {
    let id: String
    let title: String
    let symbol: String
    @AppStorage private var shown: Bool

    init(id: String, title: String, symbol: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
        _shown = AppStorage(wrappedValue: true, Pref.sidebar(id))
    }

    var body: some View {
        Toggle(isOn: $shown) { Label(title, systemImage: symbol) }
    }
}

struct AdvancedSettings: View {
    @AppStorage(Pref.showAllExtensions) private var extensions = true
    @AppStorage(Pref.foldersFirst) private var foldersFirst = false
    @AppStorage(Pref.includeSystemByDefault) private var includeSystem = false
    @AppStorage(Pref.historyOn) private var historyOn = true
    @AppStorage(Pref.historySize) private var historySize = 10
    @State private var indexSize = ContentIndex.standard.bytesOnDisk

    var body: some View {
        Form {
            Toggle("Mostrar todas as extensões de arquivo", isOn: $extensions)
            Toggle("Manter as pastas no topo ao ordenar por nome", isOn: $foldersFirst)
            Toggle("Incluir arquivos do sistema nas buscas", isOn: $includeSystem)
            Divider()
            Toggle("Guardar o histórico da área de transferência", isOn: $historyOn)
            Stepper(value: $historySize, in: Pref.historyRange) {
                Text("Itens no histórico: \(historySize)")
            }
            .disabled(!historyOn)
            Text("Guarda os arquivos copiados ou recortados, no Acha.i ou em outros apps, para colar de novo depois. Guarda só o caminho dos arquivos, nunca o conteúdo.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("Índice de duplicados: \(ByteCountFormatter.string(fromByteCount: indexSize, countStyle: .file))")
                Spacer()
                Button("Apagar") {
                    ContentIndex.standard.clear()
                    indexSize = ContentIndex.standard.bytesOnDisk
                }
                .disabled(indexSize == 0)
            }
            Text("Guarda a impressão digital dos arquivos já comparados, para a próxima busca de duplicados ler só os novos ou modificados. Guarda só o caminho e a impressão digital, nunca o conteúdo. Apagar não remove nenhum arquivo seu.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
    }
}
