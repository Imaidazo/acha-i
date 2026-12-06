import AchaiCore
import AppKit

@MainActor
enum Dialogs {
    /// A search for duplicates that found none says so in a window: the status bar alone went
    /// unnoticed.
    static func noDuplicates(compared: Int, in folder: String, leftOut: Int) {
        var text = compared == 1
            ? String(localized: "1 arquivo foi comparado em “\(folder)”.")
            : String(localized: "\(compared.formatted()) arquivos foram comparados em “\(folder)”.")
        if leftOut > 0 {
            text += "\n\n" + (leftOut == 1
                ? String(localized: "1 arquivo dentro de projetos e repositórios não entra na comparação, para não ser removido por engano.")
                : String(localized: "\(leftOut.formatted()) arquivos dentro de projetos e repositórios não entram na comparação, para não serem removidos por engano."))
        }
        if autoConfirm { print("aviso: nenhum duplicado ·", text.replacingOccurrences(of: "\n", with: " ")); return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Nenhum arquivo duplicado encontrado.")
        alert.informativeText = text
        alert.runModal()
    }

    static func inform(_ text: String) {
        if autoConfirm { print("aviso:", text); return }
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }

    /// The only permanent deletion in Acha.i: always asked, never assumed.
    static func confirmEmptyTrash(count: Int) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = count == 1
            ? String(localized: "Apagar de vez o item que está na Lixeira?")
            : String(localized: "Apagar de vez os \(count.formatted()) itens que estão na Lixeira?")
        alert.informativeText = String(localized: "Isso não pode ser desfeito. Vale para a Lixeira de todos os discos.")
        let delete = alert.addButton(withTitle: String(localized: "Apagar de vez"))
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancelar"))
        // Enter must not delete by accident: Cancelar is the default button.
        delete.keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Test scripts only (`--roteiro … --confirmar sim`): answers "yes" without showing the
    /// question, so a script can run past it. Ignored without a script. It takes a value because
    /// macOS reads launch arguments in "-key value" pairs: a lone flag in the middle shifted the
    /// pairs and the window never opened.
    static var autoConfirm: Bool {
        let args = CommandLine.arguments
        guard args.contains("--roteiro"), let i = args.firstIndex(of: "--confirmar"), args.indices.contains(i + 1) else { return false }
        return args[i + 1] == "sim"
    }

    static func confirmRemoveDuplicates(copies: Int, groups: Int, bytes: Int64,
                                        sources: [(folder: String, count: Int)]) -> Bool {
        if autoConfirm {
            print("de onde:", sources.prefix(10).map { "\($0.folder)=\($0.count)" }.joined(separator: " "))
            return true
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = copies == 1
            ? String(localized: "Mover 1 cópia para a Lixeira?")
            : String(localized: "Mover \(copies.formatted()) cópias para a Lixeira?")
        alert.informativeText = String(localized: """
        Fica o arquivo mais antigo de cada um dos \(groups.formatted()) grupos. Antes de sair, cada \
        cópia é comparada byte a byte com o arquivo que fica; a que tiver mudado desde a busca não \
        é tocada.

        Libera \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) quando a Lixeira \
        for limpa. Até lá, tudo pode voltar pela Lixeira do Acha.i › Devolver.
        """)
        // Where they come from, so a folder that should not lose anything shows up before it does.
        var whereFrom = "\n\n" + String(localized: "De onde sairão as cópias:")
        for source in sources.prefix(10) {
            whereFrom += "\n• \(source.count.formatted()) — \(source.folder)"
        }
        if sources.count > 10 {
            whereFrom += "\n" + String(localized: "… e mais \((sources.count - 10).formatted()) pastas")
        }
        alert.informativeText += whereFrom
        alert.addButton(withTitle: String(localized: "Mover para a Lixeira"))
        alert.addButton(withTitle: String(localized: "Cancelar"))
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func reportDuplicateRemoval(_ out: Duplicates.Removal) {
        if autoConfirm {
            print("removidas=\(out.removed) liberados=\(out.freed) puladas=\(out.skipped) parou=\(out.stopped)")
            return
        }
        let alert = NSAlert()
        alert.messageText = out.removed == 1
            ? String(localized: "1 cópia foi para a Lixeira.")
            : String(localized: "\(out.removed.formatted()) cópias foram para a Lixeira.")
        var text = String(localized: "\(ByteCountFormatter.string(fromByteCount: out.freed, countStyle: .file)) serão liberados quando a Lixeira for limpa.")
        if out.stopped { text = String(localized: "Parado a pedido; o que faltava não foi tocado.") + "\n\n" + text }
        if out.skipped > 0 {
            text += "\n\n" + (out.skipped == 1 ? String(localized: "1 não foi tocada:") : String(localized: "\(out.skipped.formatted()) não foram tocadas:"))
            for (reason, count) in out.skippedCount.sorted(by: { $0.value > $1.value }) {
                text += "\n• \(count.formatted()) — \(reason.description)"
            }
            let examples = out.skippedExamples.prefix(5).map { "\($0.0.lastPathComponent) (\($0.1.description))" }
            text += "\n" + String(localized: "Por exemplo: \(examples.joined(separator: ", "))")
        }
        alert.informativeText = text
        alert.runModal()
    }

    static func ejectFailed(name: String, reason: String) {
        if autoConfirm { print("aviso: ejetar falhou:", reason); return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Não foi possível ejetar “\(name)”.")
        alert.informativeText = reason + "\n\n"
            + String(localized: "Se algum app estiver usando um arquivo desse disco, feche-o e tente de novo.")
        alert.runModal()
    }

    static func reportFailures(_ failed: [(URL, String)]) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failed.count == 1
            ? String(localized: "Não foi possível concluir com “\(failed[0].0.lastPathComponent)”.")
            : String(localized: "Não foi possível concluir com \(failed.count.formatted()) itens.")
        alert.informativeText = failed.prefix(8)
            .map { "• \($0.0.lastPathComponent): \($0.1)" }
            .joined(separator: "\n") + (failed.count > 8 ? "\n…" : "")
        alert.runModal()
    }
}

/// Asks what to do when a name already exists at the destination. Called from the background
/// copy, it shows the question on the main thread and waits; "Aplicar aos demais" answers the
/// rest of the batch without asking again.
final class ConflictResolver: @unchecked Sendable {
    private var remembered: FileOps.Conflict?

    func ask(_ existing: URL) -> FileOps.Conflict {
        if let remembered { return remembered }
        var answer = FileOps.Conflict.skip
        var applyToAll = false
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = String(localized: "Já existe “\(existing.lastPathComponent)” em “\(existing.deletingLastPathComponent().lastPathComponent)”.")
                alert.informativeText = String(localized: "Substituir manda o item que já está lá para a Lixeira.")
                alert.addButton(withTitle: String(localized: "Manter os dois"))
                alert.addButton(withTitle: String(localized: "Substituir"))
                alert.addButton(withTitle: String(localized: "Pular"))
                alert.showsSuppressionButton = true
                alert.suppressionButton?.title = String(localized: "Aplicar aos demais")
                switch alert.runModal() {
                case .alertFirstButtonReturn: answer = .keepBoth
                case .alertSecondButtonReturn: answer = .replace
                default: answer = .skip
                }
                applyToAll = alert.suppressionButton?.state == .on
            }
        }
        if applyToAll { remembered = answer }
        return answer
    }
}
