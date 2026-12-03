import Foundation

/// A search typed the DOS way: `*.PDF`, `A*.PDF`, `jogo.*`, `relat?rio.*`, or a bare word.
///
/// Only the file name is compared, never the contents. Case and accents are ignored, so `*.PDF`
/// finds `nota.pdf` and `HABILITACAO*.*` finds `Habilitação.pdf`.
public struct Pattern: Sendable, Equatable {
    /// Glob alternatives, already folded; a name matches if any of them does.
    let globs: [[Character]]

    /// Parses what the user typed. Several patterns are separated by `;` because file names
    /// contain spaces. Returns nil when there is nothing to search for.
    public init?(_ text: String) {
        var globs: [[Character]] = []
        for part in text.split(separator: ";") {
            let raw = part.trimmingCharacters(in: .whitespaces)
            guard !raw.isEmpty else { continue }
            // A bare word means "names containing it, any extension".
            let glob = raw.contains(where: { $0 == "*" || $0 == "?" }) ? raw : "*\(raw)*"
            let folded = Array(Pattern.fold(glob))
            globs.append(folded)
            // As in DOS, `jogo.*` also finds `jogo` with no extension at all.
            if folded.count >= 2, folded.suffix(2) == [".", "*"] {
                globs.append(Array(folded.dropLast(2)))
            }
        }
        guard !globs.isEmpty else { return nil }
        self.globs = globs
    }

    /// The same name for a person: case and accents ignored ("documentos" = "Documentos",
    /// "musica" = "Música").
    public static func sameName(_ a: String, _ b: String) -> Bool {
        fold(a.trimmingCharacters(in: .whitespaces)) == fold(b.trimmingCharacters(in: .whitespaces))
    }

    public func matches(_ name: String) -> Bool {
        let folded = Array(Pattern.fold(name))
        return globs.contains { Pattern.glob($0, folded) }
    }

    /// Case- and accent-insensitive form. Composing first makes the decomposed names macOS
    /// writes to disk (NFD) compare equal to what is typed (NFC).
    static func fold(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// `*` = any run of characters (dots and spaces included), `?` = exactly one character.
    /// Linear-time two-pointer matching with backtracking to the last `*`.
    static func glob(_ p: [Character], _ s: [Character]) -> Bool {
        var pi = 0, si = 0
        var star = -1, mark = 0
        while si < s.count {
            if pi < p.count, p[pi] == "?" || (p[pi] != "*" && p[pi] == s[si]) {
                pi += 1; si += 1
            } else if pi < p.count, p[pi] == "*" {
                star = pi; mark = si; pi += 1
            } else if star >= 0 {
                pi = star + 1; mark += 1; si = mark
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}
