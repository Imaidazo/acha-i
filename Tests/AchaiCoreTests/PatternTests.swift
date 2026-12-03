import Testing
@testable import AchaiCore

@Suite struct PatternTests {
    func m(_ pattern: String, _ name: String) -> Bool {
        Pattern(pattern)!.matches(name)
    }

    @Test func extensionWildcard() {
        #expect(m("*.PDF", "Artigo.pdf"))
        #expect(m("*.PDF", "nota.Pdf"))
        #expect(!m("*.PDF", "Artigo.pdf.zip"))
        #expect(!m("*.PDF", "pdf"))
    }

    @Test func prefixAndExtension() {
        #expect(m("A*.PDF", "Ata.pdf"))
        #expect(m("A*.PDF", "a.pdf"))
        #expect(!m("A*.PDF", "Bata.pdf"))
    }

    @Test func anyExtensionIncludesNone() {
        #expect(m("jogo.*", "jogo.exe"))
        #expect(m("jogo.*", "JOGO.tar.gz"))
        #expect(m("jogo.*", "jogo"))
        #expect(!m("jogo.*", "jogos.txt"))
    }

    @Test func questionMarkIsOneCharacter() {
        #expect(m("relat?rio.*", "relatorio.doc"))
        #expect(m("relat?rio.*", "Relatório.doc"))
        #expect(!m("relat?rio.*", "relatrio.doc"))
        #expect(!m("relat?rio.*", "relatoorio.doc"))
    }

    @Test func bareWordMeansContains() {
        #expect(m("fatura", "Fatura Março.pdf"))
        #expect(m("fatura", "minha fatura.jpg"))
        #expect(m("fatura", "fatura"))
        #expect(!m("fatura", "recibo.pdf"))
    }

    @Test func accentsAndCaseIgnored() {
        #expect(m("HABILITACAO*.*", "Habilitação.pdf"))
        #expect(m("habilitação*", "HABILITACAO 2026.pdf"))
        // macOS stores names decomposed (NFD): "c" + U+0327, "a" + U+0303.
        let decomposed = "Habilitac\u{0327}a\u{0303}o.pdf"
        #expect(m("habilitação.pdf", decomposed))
        #expect(m("*ção*", decomposed))
    }

    @Test func starIsNotLimitedToEightDotThree() {
        #expect(m("A*B.PDF", "Arquivo B.pdf"))
        #expect(!m("A*B.PDF", "Arquivo C.pdf"))
        #expect(m("*.*", "sem ponto no fim."))
    }

    @Test func severalPatterns() {
        let p = Pattern("*.PDF; *.docx")!
        #expect(p.matches("a.pdf"))
        #expect(p.matches("b.DOCX"))
        #expect(!p.matches("c.txt"))
    }

    @Test func sameNameIgnoresCaseAccentsAndSpaces() {
        #expect(Pattern.sameName("documentos", "Documentos"))
        #expect(Pattern.sameName("musica ", "Música"))
        #expect(Pattern.sameName("Mu\u{0301}sica", "música"))
        #expect(!Pattern.sameName("Documento", "Documentos"))
    }

    @Test func emptyIsNoSearch() {
        #expect(Pattern("") == nil)
        #expect(Pattern("  ; ;") == nil)
    }

    @Test func backtrackingIsLinearEnough() {
        // Pathological input for naive recursive matchers.
        let name = String(repeating: "a", count: 2000) + "b"
        #expect(!m(String(repeating: "*a", count: 50) + "*c", name))
    }
}
