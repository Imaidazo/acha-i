import Foundation

/// Copy, move and trash, with the safety rules of the spec: nothing is ever deleted for good.
/// Replacing an existing item sends the old one to the Trash first.
public enum FileOps {
    public enum Mode: Sendable { case copy, move }

    /// What to do when the destination already has an item with the same name.
    public enum Conflict: Sendable { case replace, keepBoth, skip }

    public struct Outcome: Sendable {
        /// source → where it ended up.
        public var done: [(URL, URL)] = []
        public var skipped: [URL] = []
        public var failed: [(URL, String)] = []
        /// Where replaced items went in the Trash.
        public var replaced: [URL] = []
    }

    /// Copies or moves `items` into `folder`. `onConflict` is asked once per name clash.
    public static func transfer(
        _ items: [URL],
        to folder: URL,
        mode: Mode,
        onConflict: (URL) -> Conflict
    ) -> Outcome {
        let fm = FileManager.default
        var outcome = Outcome()
        let folderPath = folder.standardizedFileURL.path

        for source in items {
            let src = source.standardizedFileURL
            // Into itself or one of its own subfolders: impossible, and Finder refuses too.
            if folderPath == src.path || folderPath.hasPrefix(src.path + "/") {
                outcome.failed.append((source, String(localized: "não dá para colocar uma pasta dentro dela mesma")))
                continue
            }
            var target = folder.appendingPathComponent(src.lastPathComponent)
            // Moving to the folder it is already in changes nothing.
            if mode == .move, target.standardizedFileURL.path == src.path {
                outcome.skipped.append(source)
                continue
            }
            if fm.fileExists(atPath: target.path) {
                switch onConflict(target) {
                case .skip:
                    outcome.skipped.append(source)
                    continue
                case .keepBoth:
                    target = freeName(for: target)
                case .replace:
                    // A copy onto itself would trash the original before copying it.
                    if target.standardizedFileURL.path == src.path {
                        outcome.skipped.append(source)
                        continue
                    }
                    do {
                        var inTrash: NSURL?
                        try fm.trashItem(at: target, resultingItemURL: &inTrash)
                        if let inTrash { outcome.replaced.append(inTrash as URL) }
                    } catch {
                        outcome.failed.append((source, error.localizedDescription))
                        continue
                    }
                }
            }
            do {
                switch mode {
                case .copy: try fm.copyItem(at: src, to: target)
                case .move: try fm.moveItem(at: src, to: target)
                }
                outcome.done.append((source, target))
            } catch {
                outcome.failed.append((source, error.localizedDescription))
            }
        }
        return outcome
    }

    /// Sends items to the macOS Trash (recoverable, "Put Back" works).
    public static func trash(_ items: [URL]) -> Outcome {
        var outcome = Outcome()
        for url in items {
            do {
                var inTrash: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &inTrash)
                outcome.done.append((url, (inTrash as URL?) ?? url))
            } catch {
                outcome.failed.append((url, error.localizedDescription))
            }
        }
        return outcome
    }

    public enum RenameError: Error, Equatable, LocalizedError {
        case empty, hasSlash, exists

        public var errorDescription: String? {
            switch self {
            case .empty: String(localized: "O nome não pode ficar vazio.")
            case .hasSlash: String(localized: "O nome não pode ter “/”.")
            case .exists: String(localized: "Já existe um item com esse nome aqui.")
            }
        }
    }

    /// Renames in place. A change of capitals only (nota → Nota) is allowed.
    public static func rename(_ url: URL, to newName: String) throws -> URL {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != ".", name != ".." else { throw RenameError.empty }
        guard !name.contains("/") else { throw RenameError.hasSlash }
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        if target.lastPathComponent == url.lastPathComponent { return url }
        let onlyCase = target.lastPathComponent.lowercased() == url.lastPathComponent.lowercased()
        if FileManager.default.fileExists(atPath: target.path), !onlyCase { throw RenameError.exists }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Finder's name for a new folder, in the language of the Mac.
    public static var untitledFolder: String { String(localized: "pasta sem título") }

    /// Creates a folder named `name` inside `folder`. Without a name it is "pasta sem título"
    /// (then "pasta sem título 2"…), as Finder does. A name already in use is refused.
    public static func newFolder(in folder: URL, named name: String = "") throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var target: URL
        if trimmed.isEmpty {
            target = folder.appendingPathComponent(untitledFolder)
            if FileManager.default.fileExists(atPath: target.path) { target = freeName(for: target) }
        } else {
            guard trimmed != ".", trimmed != ".." else { throw RenameError.empty }
            guard !trimmed.contains("/") else { throw RenameError.hasSlash }
            target = folder.appendingPathComponent(trimmed)
            if FileManager.default.fileExists(atPath: target.path) { throw RenameError.exists }
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return target
    }

    /// "nota.txt" → "nota 1.txt", then "nota 2.txt"…, next to the original. Duplicating a
    /// copy ("nota 1.txt") continues the original's numbering ("nota 2.txt"), but only when the
    /// original is there: "Foto 2026.jpg" stays a name of its own and becomes "Foto 2026 1.jpg".
    public static func duplicate(_ url: URL) throws -> URL {
        var original = url
        let base = url.deletingPathExtension().lastPathComponent
        if let range = base.range(of: #" \d+$"#, options: .regularExpression) {
            let ext = url.pathExtension
            let stem = String(base[..<range.lowerBound])
            let candidate = url.deletingLastPathComponent()
                .appendingPathComponent(ext.isEmpty ? stem : "\(stem).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) { original = candidate }
        }
        let target = freeName(for: original, from: 1)
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }

    /// Moves an item out of the Trash back to where it came from, under its original name
    /// ("nota 2.txt" if that name was taken meanwhile). Recreates the folder if it is gone.
    public static func putBack(_ trashed: URL, to original: URL) throws -> URL {
        let folder = original.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var target = original
        if FileManager.default.fileExists(atPath: target.path) { target = freeName(for: target) }
        try FileManager.default.moveItem(at: trashed, to: target)
        return target
    }

    /// Zips like Finder's Compress: one item → "nome.zip" beside it; several → "Arquivo.zip".
    /// Uses `ditto`, the same tool Finder uses, so macOS metadata survives.
    public static func compress(_ items: [URL]) throws -> URL {
        guard let first = items.first else { throw CocoaError(.fileNoSuchFile) }
        let folder = first.deletingLastPathComponent()
        var archive = folder.appendingPathComponent(
            items.count == 1 ? first.lastPathComponent + ".zip" : "Arquivo.zip")
        if FileManager.default.fileExists(atPath: archive.path) { archive = freeName(for: archive) }

        var source = first
        var keepParent = ["--keepParent"]
        if items.count > 1 {
            // ditto zips one source: gather copies of the items in a temporary folder first.
            source = FileManager.default.temporaryDirectory.appendingPathComponent("achai-zip-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            for item in items {
                try FileManager.default.copyItem(at: item, to: source.appendingPathComponent(item.lastPathComponent))
            }
            keepParent = []
        }
        defer { if source != first { try? FileManager.default.removeItem(at: source) } }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc"] + keepParent + [source.path, archive.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return archive
    }

    /// Empties the given Trash folders: their contents are deleted for good. The only
    /// permanent deletion in Acha.i, and only after the user confirms it.
    public static func emptyTrash(_ folders: [URL]) -> Outcome {
        var outcome = Outcome()
        for folder in folders {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
            for item in items where item.lastPathComponent != ".DS_Store" {
                do {
                    try FileManager.default.removeItem(at: item)
                    outcome.done.append((item, item))
                } catch {
                    outcome.failed.append((item, error.localizedDescription))
                }
            }
        }
        return outcome
    }

    /// "nota.pdf" → "nota 2.pdf", "nota 3.pdf"…, as Finder names a kept duplicate.
    static func freeName(for url: URL, from first: Int = 2) -> URL {
        let folder = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = first
        while true {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let candidate = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
