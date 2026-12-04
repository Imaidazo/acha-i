import AchaiCore
import AppKit
import SwiftUI

/// The tags Acha.i offers: Finder's seven colors plus the ones created in Ajustes › Etiquetas.
/// Finder stores the color tags under fixed English names ("Red", "Orange"…) and only shows
/// them translated: Acha.i stores those same names and shows the translation.
@MainActor
enum TagCatalog {
    struct Tag: Identifiable, Hashable {
        /// As stored with the file (what Finder reads).
        let name: String
        let color: Color?
        /// As shown to people.
        var title: String { TagCatalog.title(of: name) }
        var id: String { name }
    }

    /// Finder's color tags: stored name, translated name, color.
    nonisolated private static let colors: [(String, String, Color)] = [
        ("Red", String(localized: "Vermelho"), .red), ("Orange", String(localized: "Laranja"), .orange),
        ("Yellow", String(localized: "Amarelo"), .yellow), ("Green", String(localized: "Verde"), .green),
        ("Blue", String(localized: "Azul"), .blue), ("Purple", String(localized: "Roxo"), .purple),
        ("Gray", String(localized: "Cinza"), .gray),
    ]

    /// The name to show: color tags translated, others as they are.
    nonisolated static func title(of name: String) -> String {
        colors.first { Pattern.sameName($0.0, name) || Pattern.sameName($0.1, name) }?.1 ?? name
    }

    static let extrasKey = "etiquetasExtras"
    static func visibleKey(_ name: String) -> String { "etiqueta.\(name)" }

    /// Finder's color tags, in Finder's order.
    static var standard: [Tag] {
        colors.map { Tag(name: $0.0, color: $0.2) }
    }

    static var extras: [Tag] {
        (Pref.defaults.stringArray(forKey: extrasKey) ?? []).map { Tag(name: $0, color: nil) }
    }

    static var all: [Tag] { standard + extras }

    /// The tags shown in the sidebar (Ajustes › Etiquetas).
    static var sidebar: [Tag] {
        all.filter { Pref.bool(visibleKey($0.name), default: true) }
    }

    /// Also for files tagged by an older Finder with the translated name ("Vermelho").
    nonisolated static func color(of name: String) -> Color? {
        colors.first { Pattern.sameName($0.0, name) || Pattern.sameName($0.1, name) }?.2
    }

    static func addExtra(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, !all.contains(where: { Pattern.sameName($0.name, clean) }) else { return }
        Pref.defaults.set((Pref.defaults.stringArray(forKey: extrasKey) ?? []) + [clean], forKey: extrasKey)
    }

    static func removeExtra(_ name: String) {
        Pref.defaults.set((Pref.defaults.stringArray(forKey: extrasKey) ?? []).filter { $0 != name }, forKey: extrasKey)
    }
}

/// The colored dots after a name.
struct TagDots: View {
    let tags: [String]

    var body: some View {
        if !tags.isEmpty {
            HStack(spacing: -3) {
                ForEach(tags.prefix(3), id: \.self) { tag in
                    let color = TagCatalog.color(of: tag)
                    Circle()
                        .fill(color ?? .clear)
                        .overlay(Circle().strokeBorder(color == nil ? Color.secondary : Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                        .frame(width: 9, height: 9)
                }
            }
            .help(tags.map(TagCatalog.title(of:)).joined(separator: ", "))
        }
    }
}

/// Right-click › Etiquetas: each tag with a check when every selected item has it.
struct TagMenu: View {
    let model: SearchModel
    let urls: [URL]

    var body: some View {
        Menu("Etiquetas") {
            ForEach(TagCatalog.all) { tag in
                let all = !urls.isEmpty && urls.allSatisfy { Tags.has(tag.name, $0) }
                Button {
                    model.toggleTag(tag.name, on: urls)
                } label: {
                    Label {
                        Text(verbatim: tag.title)
                    } icon: {
                        Image(systemName: all ? "checkmark.circle.fill" : "circle.fill")
                            .foregroundStyle(tag.color ?? .secondary)
                    }
                }
            }
        }
    }
}

/// Ajustes › Etiquetas.
struct TagSettings: View {
    @State private var tags = TagCatalog.all
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mostrar na barra lateral:").font(.headline)
            List {
                ForEach(tags) { tag in
                    HStack {
                        SidebarTagToggle(tag: tag)
                        Spacer()
                        if tag.color == nil {
                            Button("Remover", systemImage: "minus.circle") {
                                TagCatalog.removeExtra(tag.name)
                                tags = TagCatalog.all
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Remover esta etiqueta da lista (os arquivos que a têm continuam com ela)")
                        }
                    }
                }
            }
            .frame(height: 260)
            HStack {
                TextField("Nova etiqueta", text: $newName)
                    .onSubmit(add)
                Button("Adicionar", action: add)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("As etiquetas são as mesmas do Finder: o que você marca aqui aparece lá, e o contrário também.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
    }

    private func add() {
        TagCatalog.addExtra(newName)
        newName = ""
        tags = TagCatalog.all
    }
}

private struct SidebarTagToggle: View {
    let tag: TagCatalog.Tag
    @AppStorage private var shown: Bool

    init(tag: TagCatalog.Tag) {
        self.tag = tag
        _shown = AppStorage(wrappedValue: true, TagCatalog.visibleKey(tag.name))
    }

    var body: some View {
        Toggle(isOn: $shown) {
            HStack(spacing: 6) {
                TagDots(tags: [tag.name])
                Text(verbatim: tag.title)
            }
        }
    }
}
