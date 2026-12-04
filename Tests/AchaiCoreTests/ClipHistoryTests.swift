import Foundation
import Testing
@testable import AchaiCore

@Suite struct ClipHistoryTests {
    func entry(_ paths: String..., cut: Bool = false) -> ClipHistory.Entry {
        ClipHistory.Entry(paths: paths, cut: cut)
    }

    @Test func newestFirstAndLimit() {
        var h = ClipHistory()
        for i in 1...12 { h.add(entry("/f\(i).txt"), limit: 10) }
        #expect(h.entries.count == 10)
        #expect(h.entries.first?.paths == ["/f12.txt"])
        #expect(h.entries.last?.paths == ["/f3.txt"])
    }

    @Test func copyingTheSameFilesAgainMovesThemUp() {
        var h = ClipHistory()
        h.add(entry("/a", "/b"), limit: 10)
        h.add(entry("/c"), limit: 10)
        h.add(entry("/b", "/a"), limit: 10)   // same files, other order
        #expect(h.entries.count == 2)
        #expect(Set(h.entries[0].paths) == ["/a", "/b"])
    }

    @Test func smallerLimitTrims() {
        var h = ClipHistory()
        for i in 1...10 { h.add(entry("/f\(i)"), limit: 10) }
        h.trim(to: 5)
        #expect(h.entries.map(\.paths) == (6...10).reversed().map { ["/f\($0)"] })
    }

    @Test func pastedCutBecomesACopyAtTheNewPlace() {
        var h = ClipHistory()
        h.add(entry("/old/x.pdf", cut: true), limit: 10)
        let id = h.entries[0].id
        h.moved(id, to: ["/new/x.pdf"])
        #expect(h.entries[0].paths == ["/new/x.pdf"])
        #expect(h.entries[0].cut == false)
    }

    @Test func survivesSaveAndLoad() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("achai-clip-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var h = ClipHistory()
        h.add(ClipHistory.Entry(paths: ["/a"], cut: true, source: "Finder"), limit: 10)
        h.save(to: file)
        #expect(ClipHistory.load(from: file) == h)
        #expect(ClipHistory.load(from: file.appendingPathExtension("nada")).entries.isEmpty)
    }
}
