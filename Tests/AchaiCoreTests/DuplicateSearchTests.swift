import Foundation
import Testing
@testable import AchaiCore

@Suite struct DuplicateSearchTests {
    let fm = FileManager.default

    /// A tree with every hard case: pairs, a trio, same size but different contents, same first
    /// block but different end (bigger than the block), many files of one size, empty files.
    func tree() throws -> (URL, [URL]) {
        let root = fm.temporaryDirectory.appendingPathComponent("achai-ds-\(UUID().uuidString)")
        var files: [String: Data] = [
            "a/foto.jpg": Data(repeating: 1, count: 5_000), "b/foto.jpg": Data(repeating: 1, count: 5_000),
            "c/trio.txt": Data("trio".utf8), "d/trio.txt": Data("trio".utf8), "e/trio.txt": Data("trio".utf8),
            "f/mesmo-tamanho.txt": Data("abcd".utf8),
            "vazio1": Data(), "vazio2": Data(),
        ]
        var bigA = Data(repeating: 7, count: 200_000), bigB = bigA
        bigB[199_999] = 8
        files["g/grande1"] = bigA; files["h/grande2"] = bigB; files["i/grande3"] = bigA
        bigA[0] = 9
        files["j/outro-inicio"] = bigA
        // 300 files of one size, in 100 groups of three (the pathological case).
        for i in 0..<300 { files["muitos/m\(i)"] = Data(String(format: "%05d", i / 3).utf8) }
        for (path, data) in files {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let all = (fm.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        return (root, all)
    }

    func normalized(_ groups: [[URL]], _ root: URL) -> Set<[String]> {
        Set(groups.map { $0.map { $0.path.components(separatedBy: root.lastPathComponent + "/").last! }.sorted() })
    }

    func search(_ files: [URL], budget: Int) throws -> DuplicateSearch {
        let s = try DuplicateSearch(budget: budget, partitions: 8)
        for url in files {
            s.add(url.path, size: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0))
        }
        s.run()
        return s
    }

    @Test func findsTheSameGroupsAsTheInMemorySearch() throws {
        let (root, files) = try tree(); defer { try? fm.removeItem(at: root) }
        let expected = normalized(Duplicates.find(in: files), root)
        #expect(expected.count == 103)   // foto, trio, grande1+3, and 100 of "muitos"
        let s = try search(files, budget: 32 << 20)
        #expect(normalized(Array(s.groups()), root) == expected)
        #expect(s.summary.groups == 103)
    }

    /// A ceiling so small that every partition is split again, down to the whole contents:
    /// nothing may be lost or invented on the way.
    @Test func aTinyCeilingSplitsOnDiskAndStillFindsEverything() throws {
        let (root, files) = try tree(); defer { try? fm.removeItem(at: root) }
        let expected = normalized(Duplicates.find(in: files), root)
        let s = try search(files, budget: 64)
        #expect(normalized(Array(s.groups()), root) == expected)
    }

    /// The partition fits the ceiling on disk, but its 300 files of one size are more than may
    /// be compared in memory at once (64 here): they are split again on disk by first block.
    @Test func aCrowdOfOneSizeIsSplitBeforeComparing() throws {
        let (root, files) = try tree(); defer { try? fm.removeItem(at: root) }
        let expected = normalized(Duplicates.find(in: files), root)
        let s = try search(files, budget: 64 * 1024)
        #expect(normalized(Array(s.groups()), root) == expected)
    }

    @Test func firstGroupsAreTheBiggestAndStopNearTheLimit() throws {
        let (root, files) = try tree(); defer { try? fm.removeItem(at: root) }
        let s = try search(files, budget: 32 << 20)
        let first = s.firstGroups(rows: 4)
        // grande1+grande3 (200 KB) then foto (5 KB): 4 files.
        #expect(first.map { $0.map(\.lastPathComponent).sorted() } == [["grande1", "grande3"], ["foto.jpg", "foto.jpg"]])
    }

    @Test func groupsAddedByHandAreReadBack() throws {
        let (root, files) = try tree(); defer { try? fm.removeItem(at: root) }
        let s = try DuplicateSearch()
        let trio = files.filter { $0.lastPathComponent == "trio.txt" }
        s.addGroup(trio)
        s.addGroup([trio[0]])   // a single file is not a group
        s.finish()
        #expect(Array(s.groups()).count == 1)
        #expect(s.summary.files == 3 && s.summary.bytes == 8)
    }

    @Test func theTemporaryFolderGoesAwayWithTheSearch() throws {
        var s: DuplicateSearch? = try DuplicateSearch()
        let folder = s!.folder
        #expect(fm.fileExists(atPath: folder.path))
        s = nil
        #expect(!fm.fileExists(atPath: folder.path))
    }

    /// A force-quit Acha.i leaves its folder behind; the next search clears it, but never the
    /// folder of an Acha.i still running.
    @Test func leftoversOfEndedRunsAreCleared() throws {
        let temp = fm.temporaryDirectory
        let dead = temp.appendingPathComponent("achai-duplicados-999999-\(UUID().uuidString)")
        let alive = temp.appendingPathComponent("achai-duplicados-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)")
        try fm.createDirectory(at: dead, withIntermediateDirectories: true)
        try fm.createDirectory(at: alive, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: alive) }
        DuplicateSearch.removeLeftovers()
        #expect(!fm.fileExists(atPath: dead.path))
        #expect(fm.fileExists(atPath: alive.path))
    }

    /// Physical order, parallel reads or the listed order: the same answer for every file.
    @Test func everyReadOrderGivesTheSameAnswers() throws {
        let (root, files) = try tree(); defer { try? fm.removeItem(at: root) }
        let paths = files.map(\.path) + [root.appendingPathComponent("nao-existe").path]
        let listed = ReadOrder.keys(of: paths, order: .asListed, DuplicateSearch.fullHash)
        #expect(ReadOrder.keys(of: paths, order: .physical, DuplicateSearch.fullHash) == listed)
        #expect(ReadOrder.keys(of: paths, order: .parallel, DuplicateSearch.fullHash) == listed)
        #expect(listed.last! == nil)
        // An empty file has no place on the disk; a 200 KB one does.
        let big = try #require(files.first { $0.lastPathComponent == "grande1" })
        #expect(ReadOrder.physicalOffset(big.path) != .max)
    }

    @Test func theInternalDiskIsSolidState() {
        #expect(ReadOrder.isSolidState(NSHomeDirectory()))
    }

    // MARK: Content index

    func indexed(_ root: URL, _ index: ContentIndex) throws -> DuplicateSearch {
        let s = try DuplicateSearch(index: index, root: root.path)
        let files = (fm.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        for url in files {
            s.add(url.path, size: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0))
        }
        s.run()
        return s
    }

    func newIndex() -> ContentIndex {
        ContentIndex(folder: fm.temporaryDirectory.appendingPathComponent("achai-indice-\(UUID().uuidString)"))
    }

    /// The second search reads nothing and finds the same groups — also with a new
    /// ContentIndex over the same folder (another launch of Acha.i).
    @Test func secondSearchReadsNothing() throws {
        let (root, files) = try tree(); defer { try? fm.removeItem(at: root) }
        let index = newIndex(); defer { try? fm.removeItem(at: index.folder) }
        let expected = normalized(Duplicates.find(in: files), root)
        let first = try indexed(root, index)
        #expect(normalized(Array(first.groups()), root) == expected)
        #expect(first.summary.read > 0 && first.summary.reused == 0)
        let second = try indexed(root, ContentIndex(folder: index.folder))
        #expect(normalized(Array(second.groups()), root) == expected)
        #expect(second.summary.read == 0)
        #expect(second.summary.reused == first.summary.read)
    }

    /// A file rewritten with other contents of the same size is read again, and leaves its group.
    @Test func aChangedFileIsReadAgain() throws {
        let (root, _) = try tree(); defer { try? fm.removeItem(at: root) }
        let index = newIndex(); defer { try? fm.removeItem(at: index.folder) }
        _ = try indexed(root, index)
        let foto = root.appendingPathComponent("b/foto.jpg")
        try Data(repeating: 2, count: 5_000).write(to: foto)
        let again = try indexed(root, index)
        #expect(again.summary.read >= 1)
        #expect(!Array(again.groups()).contains { $0.contains { $0.path.hasSuffix("b/foto.jpg") } })
    }

    /// A file deleted since leaves the index after the next search of its folder.
    @Test func aDeletedFileLeavesTheIndex() throws {
        let (root, _) = try tree(); defer { try? fm.removeItem(at: root) }
        let index = newIndex(); defer { try? fm.removeItem(at: index.folder) }
        _ = try indexed(root, index)
        let gone = DuplicateSearch.realPath(root.path) + "/e/trio.txt"
        let size = Int64(4)
        #expect(index.entry(gone, size: size, now: Fingerprint.of(gone)!) != nil)
        index.flush(prune: nil)
        try fm.removeItem(atPath: gone)
        _ = try indexed(root, index)
        // Nobody asked about it this time: it is no longer in the file on disk.
        let reopened = ContentIndex(folder: index.folder)
        let fake = Fingerprint(size: size, modified: 0, changed: 0, inode: 0)
        reopened.store("/nada", print: fake)   // loads the partition
        #expect(reopened.entry(gone, size: size, now: fake) == nil)
        #expect(!reopened.knows(gone, size: size))
    }
}
