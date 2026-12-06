import Foundation
import Testing
@testable import AchaiCore

@Suite struct FileOpsTests {
    let fm = FileManager.default

    func sandbox() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("achai-ops-\(UUID().uuidString)")
        try fm.createDirectory(at: root.appendingPathComponent("origem"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("destino"), withIntermediateDirectories: true)
        return root
    }

    func write(_ text: String, _ url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func copyKeepsOriginalAndMoveRemovesIt() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("origem/a.txt"), b = root.appendingPathComponent("origem/b.txt")
        try write("A", a); try write("B", b)
        let dest = root.appendingPathComponent("destino")

        let c = FileOps.transfer([a], to: dest, mode: .copy) { _ in .skip }
        #expect(c.done.count == 1)
        #expect(read(a) == "A")
        #expect(read(dest.appendingPathComponent("a.txt")) == "A")

        let m = FileOps.transfer([b], to: dest, mode: .move) { _ in .skip }
        #expect(m.done.count == 1)
        #expect(!fm.fileExists(atPath: b.path))
        #expect(read(dest.appendingPathComponent("b.txt")) == "B")
    }

    @Test func conflictSkipLeavesBothUntouched() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let src = root.appendingPathComponent("origem/n.txt")
        let old = root.appendingPathComponent("destino/n.txt")
        try write("novo", src); try write("velho", old)
        var asked: [URL] = []
        let out = FileOps.transfer([src], to: old.deletingLastPathComponent(), mode: .move) {
            asked.append($0); return .skip
        }
        #expect(asked.map(\.lastPathComponent) == ["n.txt"])
        #expect(out.skipped.count == 1)
        #expect(read(src) == "novo")
        #expect(read(old) == "velho")
    }

    @Test func conflictKeepBothNamesLikeFinder() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let src = root.appendingPathComponent("origem/nota.pdf")
        let dest = root.appendingPathComponent("destino")
        try write("1", src)
        try write("0", dest.appendingPathComponent("nota.pdf"))
        try write("0", dest.appendingPathComponent("nota 2.pdf"))
        let out = FileOps.transfer([src], to: dest, mode: .copy) { _ in .keepBoth }
        #expect(out.done.first?.1.lastPathComponent == "nota 3.pdf")
        #expect(read(dest.appendingPathComponent("nota 3.pdf")) == "1")
        #expect(read(dest.appendingPathComponent("nota.pdf")) == "0")
    }

    @Test func conflictReplaceSendsOldToTrashNotOblivion() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let src = root.appendingPathComponent("origem/r.txt")
        let old = root.appendingPathComponent("destino/r.txt")
        try write("novo", src); try write("velho", old)
        let out = FileOps.transfer([src], to: old.deletingLastPathComponent(), mode: .copy) { _ in .replace }
        #expect(out.done.count == 1)
        #expect(read(old) == "novo")
        #expect(read(src) == "novo")
        let trashed = try #require(out.replaced.first)
        #expect(read(trashed) == "velho")
        try? fm.removeItem(at: trashed)
    }

    @Test func refusesFolderIntoItself() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("origem")
        let sub = folder.appendingPathComponent("sub")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let out = FileOps.transfer([folder], to: sub, mode: .move) { _ in .replace }
        #expect(out.failed.count == 1)
        #expect(fm.fileExists(atPath: sub.path))
    }

    @Test func movingToSameFolderIsANoOp() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let f = root.appendingPathComponent("origem/x.txt")
        try write("x", f)
        var asked = false
        let out = FileOps.transfer([f], to: f.deletingLastPathComponent(), mode: .move) { _ in
            asked = true; return .replace
        }
        #expect(!asked)
        #expect(out.skipped.count == 1)
        #expect(read(f) == "x")
    }

    @Test func copyOntoItselfWithReplaceDoesNotLoseTheFile() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let f = root.appendingPathComponent("origem/y.txt")
        try write("y", f)
        let out = FileOps.transfer([f], to: f.deletingLastPathComponent(), mode: .copy) { _ in .replace }
        #expect(out.skipped.count == 1)
        #expect(read(f) == "y")
    }

    @Test func trashIsRecoverable() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let f = root.appendingPathComponent("origem/lixo.txt")
        try write("l", f)
        let out = FileOps.trash([f])
        #expect(out.done.count == 1)
        #expect(!fm.fileExists(atPath: f.path))
        let inTrash = try #require(out.done.first?.1)
        #expect(read(inTrash) == "l")
        try? fm.removeItem(at: inTrash)
    }
}

@Suite struct RenameFolderZipTests {
    let fm = FileManager.default

    func sandbox() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("achai-rn-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func renameRulesAndCaseOnlyChange() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("nota.txt")
        try Data("a".utf8).write(to: a)
        try Data("b".utf8).write(to: root.appendingPathComponent("outra.txt"))
        #expect(throws: FileOps.RenameError.empty) { try FileOps.rename(a, to: "  ") }
        #expect(throws: FileOps.RenameError.hasSlash) { try FileOps.rename(a, to: "a/b") }
        #expect(throws: FileOps.RenameError.exists) { try FileOps.rename(a, to: "outra.txt") }
        let renamed = try FileOps.rename(a, to: "Nota.txt")
        #expect(try fm.contentsOfDirectory(atPath: root.path).contains("Nota.txt"))
        let moved = try FileOps.rename(renamed, to: "relatório final.txt")
        #expect(fm.fileExists(atPath: moved.path))
        #expect(!fm.fileExists(atPath: renamed.path))
    }

    @Test func newFolderNamesLikeFinder() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        #expect(try FileOps.newFolder(in: root).lastPathComponent == "pasta sem título")
        #expect(try FileOps.newFolder(in: root).lastPathComponent == "pasta sem título 2")
    }

    @Test func compressOneAndSeveral() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a); try Data("b".utf8).write(to: b)
        let one = try FileOps.compress([a])
        #expect(one.lastPathComponent == "a.txt.zip")
        let several = try FileOps.compress([a, b])
        #expect(several.lastPathComponent == "Arquivo.zip")
        // The archive really holds both files.
        let list = Process()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        list.arguments = ["-1", several.path]
        let pipe = Pipe(); list.standardOutput = pipe
        try list.run(); list.waitUntilExit()
        let names = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(names.contains("a.txt") && names.contains("b.txt"))
        #expect(fm.fileExists(atPath: a.path))
    }
}

@Suite struct CreateDuplicatePutBackTests {
    let fm = FileManager.default

    func sandbox() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("achai-cd-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func newFolderWithChosenName() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        #expect(try FileOps.newFolder(in: root, named: "Fotos 2026").lastPathComponent == "Fotos 2026")
        #expect(throws: FileOps.RenameError.exists) { try FileOps.newFolder(in: root, named: "Fotos 2026") }
        #expect(throws: FileOps.RenameError.hasSlash) { try FileOps.newFolder(in: root, named: "a/b") }
        #expect(try FileOps.newFolder(in: root, named: "  ").lastPathComponent == "pasta sem título")
    }

    @Test func duplicateNumbersFromOne() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let f = root.appendingPathComponent("nota.txt")
        try Data("n".utf8).write(to: f)
        #expect(try FileOps.duplicate(f).lastPathComponent == "nota 1.txt")
        #expect(try FileOps.duplicate(f).lastPathComponent == "nota 2.txt")
        // Duplicating a copy continues the numbering instead of making "nota 1 1.txt".
        let copy = root.appendingPathComponent("nota 1.txt")
        #expect(try FileOps.duplicate(copy).lastPathComponent == "nota 3.txt")
        // A name that merely ends in a number is its own original.
        let photo = root.appendingPathComponent("Foto 2026.jpg")
        try Data("f".utf8).write(to: photo)
        #expect(try FileOps.duplicate(photo).lastPathComponent == "Foto 2026 1.jpg")
        let folder = root.appendingPathComponent("Pasta")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        #expect(try FileOps.duplicate(folder).lastPathComponent == "Pasta 1")
    }

    @Test func trashLogAndPutBack() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let log = TrashLog(file: root.appendingPathComponent("log.json"))
        let original = root.appendingPathComponent("docs/relatório.txt")
        try fm.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("r".utf8).write(to: original)

        // Simulates the Trash renaming the item.
        let fakeTrash = root.appendingPathComponent("lixo")
        try fm.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        let trashed = fakeTrash.appendingPathComponent("relatório 10.23.45.txt")
        try fm.moveItem(at: original, to: trashed)
        log.record(original: original, trashed: trashed)
        #expect(log.original(of: trashed)?.path == original.standardizedFileURL.path)

        // The folder it came from was deleted meanwhile: it is recreated.
        try fm.removeItem(at: original.deletingLastPathComponent())
        let back = try FileOps.putBack(trashed, to: log.original(of: trashed)!)
        #expect(back.lastPathComponent == "relatório.txt")
        #expect(fm.fileExists(atPath: back.path))
        log.forget(trashed)
        #expect(log.original(of: trashed) == nil)
    }

    /// Many items in one go: same answers as one by one, with a single read and write.
    @Test func trashLogInBatches() throws {
        let root = try sandbox(); defer { try? fm.removeItem(at: root) }
        let log = TrashLog(file: root.appendingPathComponent("log.json"))
        let items = (0..<500).map { (original: root.appendingPathComponent("o\($0)"), trashed: root.appendingPathComponent("t\($0)")) }
        log.record(items)
        let unknown = root.appendingPathComponent("nunca")
        let found = log.originals(of: items.map(\.trashed) + [unknown])
        #expect(found.prefix(500).map { $0?.lastPathComponent } == (0..<500).map { "o\($0)" })
        #expect(found.last! == nil)
        log.forget(items.prefix(499).map(\.trashed))
        #expect(log.originals(of: items.map(\.trashed)).compactMap { $0 }.map(\.lastPathComponent) == ["o499"])
    }
}

@Suite struct EmptyTrashTests {
    @Test func emptiesOnlyTheGivenFolders() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("achai-et-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let trashA = root.appendingPathComponent("lixeiraA"), trashB = root.appendingPathComponent("lixeiraB")
        let keep = root.appendingPathComponent("fora/fica.txt")
        for dir in [trashA.appendingPathComponent("pasta"), trashB, keep.deletingLastPathComponent()] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("a".utf8).write(to: trashA.appendingPathComponent("a.txt"))
        try Data("p".utf8).write(to: trashA.appendingPathComponent("pasta/dentro.txt"))
        try Data("b".utf8).write(to: trashB.appendingPathComponent("b.txt"))
        try Data("k".utf8).write(to: keep)

        let out = FileOps.emptyTrash([trashA, trashB])
        #expect(out.done.count == 3)
        #expect(try fm.contentsOfDirectory(atPath: trashA.path).isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: trashB.path).isEmpty)
        // The Trash folders themselves and everything outside them stay.
        #expect(fm.fileExists(atPath: trashA.path))
        #expect(fm.fileExists(atPath: keep.path))
    }
}
