import Foundation
import Testing
@testable import AchaiCore

@Suite struct TagIndexTests {
    @Test func learnAddsAndRemoves() {
        var i = TagIndex()
        i.learn("/a.pdf", tags: ["Red", "Trabalho"])
        i.learn("/b.pdf", tags: ["red"])
        #expect(i.paths(for: "RED") == ["/a.pdf", "/b.pdf"])
        #expect(i.paths(for: "trabalho") == ["/a.pdf"])
        i.learn("/a.pdf", tags: ["Trabalho"])          // red taken off
        #expect(i.paths(for: "Red") == ["/b.pdf"])
        i.learn("/b.pdf", tags: [])
        #expect(i.paths(for: "Red").isEmpty)
        #expect(i.paths["Red"] == nil)
    }

    @Test func movesFollowFilesAndFolders() {
        var i = TagIndex()
        i.learn("/docs/a.pdf", tags: ["Red"])
        i.learn("/docs/sub/b.pdf", tags: ["Red"])
        i.learn("/docsX/c.pdf", tags: ["Red"])          // only looks like a child
        i.move("/docs", to: "/Arquivo/docs")
        #expect(i.paths(for: "Red") == ["/Arquivo/docs/a.pdf", "/Arquivo/docs/sub/b.pdf", "/docsX/c.pdf"])
        i.move("/Arquivo/docs/a.pdf", to: "/Arquivo/docs/contrato.pdf")
        #expect(i.paths(for: "Red").contains("/Arquivo/docs/contrato.pdf"))
        i.forget("/Arquivo/docs")
        #expect(i.paths(for: "Red") == ["/docsX/c.pdf"])
    }

    @Test func survivesSaveAndLoad() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("achai-tags-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var i = TagIndex()
        i.learn("/a.pdf", tags: ["Red"])
        i.save(to: file)
        #expect(TagIndex.load(from: file) == i)
    }
}
