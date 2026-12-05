import Foundation
import Testing
@testable import AchaiCore

@Suite struct ScannerTests {
    /// Builds a throwaway tree and returns its root.
    func tree(_ paths: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("achai-\(UUID().uuidString)", isDirectory: true)
        for p in paths {
            let url = root.appendingPathComponent(p)
            if p.hasSuffix("/") {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("x".utf8).write(to: url)
            }
        }
        return root
    }

    func names(_ root: URL, _ pattern: String, system: Bool = false) -> [String] {
        var found: [String] = []
        Scanner.scan(root: root, pattern: Pattern(pattern)!, options: ScanOptions(includeSystem: system)) {
            // The walker may report /private/var/… for a /var/… root; cut at the unique folder name.
            found.append($0.url.path.components(separatedBy: root.lastPathComponent + "/").last!)
        }
        return found.sorted()
    }

    @Test func findsInSubfoldersAndReportsMatchingFolders() throws {
        let root = try tree(["a.pdf", "docs/b.PDF", "docs/c.txt", "docs/pdf/d.pdf", "PDFs/"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(names(root, "*.pdf") == ["a.pdf", "docs/b.PDF", "docs/pdf/d.pdf"])
        #expect(names(root, "pdf") == ["PDFs", "a.pdf", "docs/b.PDF", "docs/pdf", "docs/pdf/d.pdf"])
    }

    @Test func skipsHiddenDeveloperAndPackageContentsByDefault() throws {
        let root = try tree([
            "fatura.pdf",
            ".oculto/fatura.pdf",
            "app/node_modules/fatura.js",
            "app/build/fatura.o",
            "Programa.app/Contents/fatura.plist",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(names(root, "fatura") == ["fatura.pdf"])
        #expect(names(root, "*.app") == ["Programa.app"])
        #expect(names(root, "fatura", system: true) == [
            ".oculto/fatura.pdf", "Programa.app/Contents/fatura.plist", "app/build/fatura.o",
            "app/node_modules/fatura.js", "fatura.pdf",
        ])
    }

    @Test func packageIsReportedAsAFileNotAFolder() throws {
        let root = try tree(["Programa.app/Contents/Info.plist"])
        defer { try? FileManager.default.removeItem(at: root) }
        var found: [Match] = []
        Scanner.scan(root: root, pattern: Pattern("*.app")!) { found.append($0) }
        #expect(found.count == 1)
        #expect(found.first?.isDirectory == false)
    }

    @Test func reportsSizeAndDate() throws {
        let root = try tree(["nota.txt"])
        defer { try? FileManager.default.removeItem(at: root) }
        var found: [Match] = []
        Scanner.scan(root: root, pattern: Pattern("nota.*")!) { found.append($0) }
        #expect(found.first?.size == 1)
        #expect(found.first?.modified != nil)
    }

    @Test func stopsWhenCancelled() async throws {
        let root = try tree((0..<3000).map { "d\($0 / 100)/f\($0).txt" })
        defer { try? FileManager.default.removeItem(at: root) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return Scanner.scan(root: root, pattern: Pattern("*")!) { _ in }
        }
        let stats = await task.value
        #expect(stats.cancelled)
        #expect(stats.examined < 3100)
    }

    @Test func skippedPathsMatchWhatSearchSkips() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(Scanner.isSkippedByDefault(home + "/Library/Caches/x"))
        #expect(Scanner.isSkippedByDefault("/Volumes/Ext/proj/node_modules/a.js"))
        #expect(Scanner.isSkippedByDefault("/Volumes/Ext/proj/.git/HEAD"))
        #expect(Scanner.isSkippedByDefault(home + "/fala_i_rebuild/android/.gradle/x.bin"))
        #expect(Scanner.isSkippedByDefault("/Applications/Xcode.app/Contents/Info.plist"))
        #expect(!Scanner.isSkippedByDefault(home + "/Documents/contrato.pdf"))
        #expect(!Scanner.isSkippedByDefault("/Volumes/Ext/Fotos/praia.jpg"))
    }

    @Test func otherAccountsArePrivateExceptTheirPublicFolder() {
        let home = "/Users/sandra"
        #expect(Scanner.isOtherAccountPrivate("/Users/gabriel/Desktop", home: home))
        #expect(Scanner.isOtherAccountPrivate("/Users/gabriel/Library", home: home))
        #expect(!Scanner.isOtherAccountPrivate("/Users/sandra/Desktop", home: home))
        #expect(!Scanner.isOtherAccountPrivate("/Users/Shared/Fotos", home: home))
        #expect(!Scanner.isOtherAccountPrivate("/Applications/Utilities", home: home))
        // The Public folder is open to all; /Users/Shared/… and /Users itself are never "private".
        #expect(!Scanner.isOtherAccountPrivate("/Users", home: home))
        #expect(!Scanner.isOtherAccountPrivate("/Users/Shared", home: home))
    }

    /// A folder closed by its owner's permissions is counted, by path, and not as something
    /// Full Disk Access would open.
    @Test func lockedFolderIsReportedButNotAsPrivacy() throws {
        let root = try tree(["a.pdf", "trancada/b.pdf"])
        let locked = root.appendingPathComponent("trancada")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let stats = Scanner.scan(root: root, pattern: Pattern("*.pdf")!) { _ in }
        #expect(stats.unreadable == 1)
        #expect(stats.unreadablePaths.first?.hasSuffix("/trancada") == true)
        #expect(stats.privacyBlocked == 0)
    }

    @Test func privacyBlockIsEPERMOnly() {
        let eperm = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])
        let eacces = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                             userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])
        #expect(Scanner.isPrivacyBlock(eperm))
        #expect(!Scanner.isPrivacyBlock(eacces))
        #expect(Scanner.isPrivacyBlock(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
    }
}
