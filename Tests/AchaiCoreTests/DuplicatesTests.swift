import Foundation
import Testing
@testable import AchaiCore

@Suite struct DuplicatesTests {
    let fm = FileManager.default

    func tree(_ files: [String: Data]) throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("achai-dup-\(UUID().uuidString)")
        for (path, data) in files {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return root
    }

    func names(_ groups: [[URL]], _ root: URL) -> [[String]] {
        // The walker may report /private/var/… for a /var/… root; cut at the unique folder name.
        groups.map { $0.map { $0.path.components(separatedBy: root.lastPathComponent + "/").last! } }
    }

    func all(_ root: URL) -> [URL] {
        (fm.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
    }

    @Test func groupsIdenticalContentsOnly() throws {
        let report = Data("relatório anual".utf8)
        let root = try tree([
            "Documentos/Relatório.pdf": report,
            "PenDrive/Relatório.pdf": report,
            "Backup/relatorio copia.pdf": report,
            "Outra/Relatório 2025.pdf": Data("relatório antigo".utf8),   // different content
            "vazio1.txt": Data(), "vazio2.txt": Data(),              // empty files ignored
        ])
        defer { try? fm.removeItem(at: root) }
        let groups = names(Duplicates.find(in: all(root)), root)
        #expect(groups == [["Backup/relatorio copia.pdf", "Documentos/Relatório.pdf", "PenDrive/Relatório.pdf"]])
    }

    @Test func sameSizeAndSameStartButDifferentEnd() throws {
        // Equal size and equal first 64 KB: only the full read tells them apart.
        var a = Data(repeating: 7, count: 200_000), b = a
        b[199_999] = 8
        let root = try tree(["a.bin": a, "b.bin": b, "c.bin": a])
        defer { try? fm.removeItem(at: root) }
        #expect(names(Duplicates.find(in: all(root)), root) == [["a.bin", "c.bin"]])
    }

    @Test func biggestGroupsFirstAndOriginalIsOldest() throws {
        let root = try tree([
            "p1.txt": Data("pequeno".utf8), "p2.txt": Data("pequeno".utf8),
            "g1.bin": Data(repeating: 1, count: 5000), "g2.bin": Data(repeating: 1, count: 5000),
        ])
        defer { try? fm.removeItem(at: root) }
        let groups = Duplicates.find(in: all(root))
        #expect(names(groups, root) == [["g1.bin", "g2.bin"], ["p1.txt", "p2.txt"]])
        // g2 made older: it is the one to keep.
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: 946_684_800)],  // 2000
                             ofItemAtPath: root.appendingPathComponent("g2.bin").path)
        #expect(Duplicates.original(of: groups[0])?.lastPathComponent == "g2.bin")
    }
}

@Suite struct RemoveCopiesTests {
    let fm = FileManager.default

    func folder() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent("achai-rm-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Stand-in for the Trash: moves the copy into a "lixo" folder.
    func mover(_ root: URL) -> (URL, URL) -> Bool {
        let trash = root.appendingPathComponent("lixo")
        try? fm.createDirectory(at: trash, withIntermediateDirectories: true)
        return { copy, _ in (try? FileManager.default.moveItem(at: copy, to: trash.appendingPathComponent(UUID().uuidString))) != nil }
    }

    @Test func keepsTheOldestAndRemovesVerifiedCopies() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        let data = Data(repeating: 3, count: 300_000)
        let a = root.appendingPathComponent("a.pdf"), b = root.appendingPathComponent("b.pdf"), c = root.appendingPathComponent("c.pdf")
        for u in [a, b, c] { try data.write(to: u) }
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: 946_684_800)], ofItemAtPath: b.path)
        var gone: [String] = []
        let move = mover(root)
        let out = Duplicates.removeCopies(in: [[a, b, c]]) { copy, keep in
            gone.append(copy.lastPathComponent); return move(copy, keep)
        }
        #expect(Set(gone) == ["a.pdf", "c.pdf"])
        #expect(out.removed == 2)
        #expect(out.remaining.isEmpty)
        #expect(fm.fileExists(atPath: b.path))
        #expect(out.freed == 600_000)
        #expect(out.skipped == 0)
    }

    @Test func aCopyChangedAfterTheSearchStays() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try Data("igual".utf8).write(to: a); try Data("igual".utf8).write(to: b)
        let groups = Duplicates.find(in: [a, b])
        #expect(groups.count == 1)
        // Same size, one byte different: edited between the search and the removal.
        try Data("iguaL".utf8).write(to: b)
        let out = Duplicates.removeCopies(in: groups, remove: mover(root))
        #expect(out.removed == 0)
        #expect(out.skippedExamples.first?.1 == .changed)
        // Both are still there, so the group stays on the list.
        #expect(out.remaining.count == 1)
        #expect(fm.fileExists(atPath: a.path) && fm.fileExists(atPath: b.path))
    }

    @Test func aHardLinkIsNotACopy() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), link = root.appendingPathComponent("link.txt")
        try Data("dados".utf8).write(to: a)
        try fm.linkItem(at: a, to: link)
        let out = Duplicates.removeCopies(in: [[a, link]], remove: mover(root))
        #expect(out.removed == 0)
        #expect(out.skippedExamples.first?.1 == .sameFile)
    }

    @Test func identicalIsByteExact() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        let big = Data(repeating: 9, count: 3_000_000)
        var other = big
        other[2_999_999] = 1
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b"), c = root.appendingPathComponent("c")
        try big.write(to: a); try big.write(to: c); try other.write(to: b)
        #expect(Duplicates.identical(a, c) == true)
        #expect(Duplicates.identical(a, b) == false)
        #expect(Duplicates.identical(a, root.appendingPathComponent("nada")) == nil)
    }

    /// 05/12/2026: identical files inside projects and backups went to the Trash as "copies".
    @Test func filesOfProjectsAndBackupsAreNeverRemoved() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        let data = Data(repeating: 7, count: 100_000)
        let paths = ["fotos/praia.jpg", "app/.git/HEAD", "app/assets/praia.jpg",
                     "unity/ProjectSettings/x.asset", "unity/Library/praia.jpg",
                     "Backups.backupdb/mac/praia.jpg", "repo.git/HEAD", "repo.git/objects/praia.jpg",
                     "repo.git/refs/heads/main"]
        for path in paths {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (path.hasSuffix("praia.jpg") ? data : Data(path.utf8)).write(to: url)
        }
        let photo = root.appendingPathComponent("fotos/praia.jpg")
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: 2_000_000_000)], ofItemAtPath: photo.path)
        let inProjects = ["app/assets/praia.jpg", "unity/Library/praia.jpg", "Backups.backupdb/mac/praia.jpg",
                          "repo.git/objects/praia.jpg"].map { root.appendingPathComponent($0) }
        let places = Duplicates.ProtectedPlaces()
        #expect(inProjects.allSatisfy { places.root(of: $0) != nil })
        #expect(places.root(of: photo) == nil)
        // Handed a group with all of them, the oldest (one in a project) stays, the photo
        // outside goes, and the three other project files are left alone.
        let out = Duplicates.removeCopies(in: [[photo] + inProjects], remove: mover(root))
        #expect(out.removed == 1)
        #expect(!fm.fileExists(atPath: photo.path))
        #expect(inProjects.allSatisfy { fm.fileExists(atPath: $0.path) })
        #expect(out.skippedCount[.protected] == 3)
    }

    /// A folder merely called "backup" holds a person's files: a file downloaded twice there is
    /// a real copy, found and removable like anywhere else (José, 06/12/2026).
    @Test func aFolderCalledBackupIsNotProtected() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("backup/Download/CNH 2.pdf")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: file)
        #expect(Duplicates.ProtectedPlaces().root(of: file) == nil)
        #expect(Duplicates.ProtectedPlaces().root(of: root.appendingPathComponent("backups/x")) == nil)
    }

    @Test func homeFolderIsNeverAProject() {
        #expect(!Duplicates.ProtectedPlaces.isProtected(FileManager.default.homeDirectoryForCurrentUser.path))
        #expect(!Duplicates.ProtectedPlaces.isProtected("/Volumes/Sys B"))
    }

    /// Memory must not grow with the number of copies: only counts and the first examples.
    @Test func removalKeepsOnlyCountsAndAFewExamples() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        var groups: [[URL]] = []
        for i in 0..<150 {
            let a = root.appendingPathComponent("a\(i)"), b = root.appendingPathComponent("b\(i)")
            try Data("x\(i)".utf8).write(to: a); try Data("x\(i)".utf8).write(to: b)
            groups.append([a, b])
        }
        var calls = 0
        let out = Duplicates.removeCopies(in: groups, remove: { _, _ in false }, progress: { _ in calls += 1 })
        #expect(out.skipped == 150)
        #expect(out.skippedExamples.count == 100)
        #expect(out.remaining.count == 150)
        #expect(calls == 150 && out.groupsDone == 150)
    }

    /// 05/12/2026: after "Parar", the groups not reached vanished from the list.
    @Test func stoppedRemovalKeepsTheGroupsNotReached() async throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        var groups: [[URL]] = []
        for i in 0..<10 {
            let a = root.appendingPathComponent("a\(i)"), b = root.appendingPathComponent("b\(i)")
            try Data("y\(i)".utf8).write(to: a); try Data("y\(i)".utf8).write(to: b)
            groups.append([a, b])
        }
        let task = Task.detached { [groups, root] in
            let trash = root.appendingPathComponent("lixo")
            try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            return Duplicates.removeCopies(in: groups, remove: { copy, _ in
                // Stop asked while the fourth group is being removed.
                if copy.lastPathComponent.hasSuffix("3") { withUnsafeCurrentTask { $0?.cancel() } }
                return (try? FileManager.default.moveItem(at: copy, to: trash.appendingPathComponent(UUID().uuidString))) != nil
            })
        }
        let out = await task.value
        #expect(out.stopped)
        #expect(out.removed == 4)
        #expect(out.remaining.count == 6)
    }

    /// One file against many copies at once (more than one batch of 32): each answer is its own.
    @Test func oneFileAgainstManyCopies() throws {
        let root = try folder(); defer { try? fm.removeItem(at: root) }
        let data = Data((0..<2_500_000).map { UInt8($0 % 251) })
        let keep = root.appendingPathComponent("keep")
        try data.write(to: keep)
        var copies: [URL] = []
        for i in 0..<40 {
            var d = data
            if i == 5 { d[2_400_000] ^= 1 }        // differs late, past the first megabyte
            if i == 37 { d = d.prefix(100) }       // other size
            let url = root.appendingPathComponent("c\(i)")
            try d.write(to: url)
            copies.append(url)
        }
        copies.append(root.appendingPathComponent("nada"))   // does not exist
        let answers = Duplicates.identical(keep, to: copies)
        #expect(answers.count == 41)
        for i in 0..<40 where i != 5 && i != 37 { #expect(answers[i] == true) }
        #expect(answers[5] == false && answers[37] == false)
        #expect(answers[40] == nil)
    }
}
