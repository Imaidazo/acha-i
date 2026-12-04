import Foundation
import Testing
@testable import AchaiCore

@Suite struct TagsTests {
    let fm = FileManager.default

    func folder(_ names: [String]) throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("achai-tag-\(UUID().uuidString)")
        for n in names {
            let url = root.appendingPathComponent(n)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        return root
    }

    @Test func setReadAndToggleLikeFinder() throws {
        let root = try folder(["a.pdf", "b.pdf"]); defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a.pdf"), b = root.appendingPathComponent("b.pdf")
        try Tags.set(["Trabalho"], on: a)
        #expect(Tags.of(a) == ["Trabalho"])
        // Not every item has it: the tag is added to all.
        try Tags.toggle("Vermelho", on: [a, b])
        #expect(Tags.has("vermelho", a) && Tags.has("Vermelho", b))
        #expect(Tags.has("Trabalho", a))
        // Every item has it: removed from all, other tags kept.
        try Tags.toggle("Vermelho", on: [a, b])
        #expect(!Tags.has("Vermelho", a) && !Tags.has("Vermelho", b))
        #expect(Tags.of(a) == ["Trabalho"])
    }

    @Test func searchFiltersByTag() throws {
        let root = try folder(["docs/contrato.pdf", "docs/nota.pdf", "fotos/praia.jpg"]); defer { try? fm.removeItem(at: root) }
        try Tags.set(["Importante"], on: root.appendingPathComponent("docs/contrato.pdf"))
        try Tags.set(["importante", "Férias"], on: root.appendingPathComponent("fotos/praia.jpg"))
        var found: [String] = []
        Scanner.scan(root: root, pattern: Pattern("*")!, options: ScanOptions(tag: "IMPORTANTE")) {
            found.append($0.url.lastPathComponent)
        }
        #expect(found.sorted() == ["contrato.pdf", "praia.jpg"])
        found = []
        Scanner.scan(root: root, pattern: Pattern("*.pdf")!, options: ScanOptions(tag: "importante")) {
            found.append($0.url.lastPathComponent)
        }
        #expect(found == ["contrato.pdf"])
    }

    @Test func scanCanReadEveryTagAtOnce() throws {
        let root = try folder(["a.txt", "sub/b.txt", "c.txt"]); defer { try? fm.removeItem(at: root) }
        try Tags.set(["Red", "Trabalho"], on: root.appendingPathComponent("a.txt"))
        try Tags.set(["Blue"], on: root.appendingPathComponent("sub/b.txt"))
        var tagged: [String: [String]] = [:]
        Scanner.scan(root: root, pattern: Pattern("*")!, options: ScanOptions(readTags: true)) {
            if !$0.tags.isEmpty { tagged[$0.url.lastPathComponent] = $0.tags }
        }
        #expect(tagged == ["a.txt": ["Red", "Trabalho"], "b.txt": ["Blue"]])
    }
}
