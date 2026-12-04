import Foundation

/// Finder tags ("Vermelho", "Trabalho"…): the same ones Finder shows, stored with the file by
/// macOS. Setting a tag here shows it in Finder and the other way round.
public enum Tags {
    public static func of(_ url: URL) -> [String] {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
    }

    public static func set(_ tags: [String], on url: URL) throws {
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    /// Adds the tag to every item, or removes it from all when every one already has it — as
    /// Finder's tag buttons do with a selection.
    public static func toggle(_ tag: String, on urls: [URL]) throws {
        let all = urls.allSatisfy { has(tag, $0) }
        for url in urls {
            var tags = of(url).filter { !Pattern.sameName($0, tag) }
            if !all { tags.append(tag) }
            try set(tags, on: url)
        }
    }

    public static func has(_ tag: String, _ url: URL) -> Bool {
        of(url).contains { Pattern.sameName($0, tag) }
    }
}
