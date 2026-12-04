import SwiftUI

/// Ajuda › Ajuda do Acha.i (⌘?): everything in one scrollable page, in the Mac's language.
struct HelpView: View {
    var body: some View {
        ScrollView {
            HelpContent()
        }
    }
}

/// The help text itself (separate from the scroll view so it can also be drawn to an image).
struct HelpContent: View {
    var body: some View {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "Acha.i").font(.largeTitle.bold())
                        Text("Gerenciador de arquivos com a busca do MS-DOS.").foregroundStyle(.secondary)
                    }
                }

                HelpSection("Procurar") {
                    Text("Escolha um disco ou pasta à esquerda, digite um padrão no campo de busca e aperte Enter. A busca inclui todas as subpastas e olha só o nome dos arquivos, nunca o conteúdo.")
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                        HelpPattern("*.PDF", "todos os PDFs")
                        HelpPattern("A*.PDF", "os PDFs cujo nome começa com A")
                        HelpPattern(String(localized: "jogo.*"), "o nome com qualquer extensão, ou sem extensão")
                        HelpPattern("?", "exatamente um caractere")
                        HelpPattern(String(localized: "fatura"), "uma palavra solta acha todo nome que a contém")
                        HelpPattern("*.PDF;*.DOCX", "vários padrões de uma vez, separados por ponto e vírgula")
                    }
                    Text("Maiúsculas e acentos não fazem diferença. Pastas ocultas, do sistema e de programação ficam de fora, a menos que a caixa Incluir arquivos do sistema, no rodapé, esteja marcada.")
                }

                HelpSection("Navegar") {
                    Text("Clique numa pasta à esquerda ou dê clique duplo numa pasta da lista. Voltar e Avançar ficam no alto da janela. Ir › Ir para a pasta (⇧⌘G) aceita um caminho digitado. A barra de caminho, no rodapé, mostra onde está o item selecionado; clique numa pasta dela para ir até lá.")
                    Text("Visualizar oferece ícones (⌘1), lista (⌘2) e colunas (⌘3). Nas colunas, cada pasta escolhida abre a seguinte, e um arquivo mostra a prévia.")
                }

                HelpSection("Trabalhar com arquivos") {
                    Text("Renomear: Enter, ou um clique no item que já estava selecionado. Copiar, recortar e colar: ⌘C, ⌘X, ⌘V; recortar só move o arquivo no momento de colar. Arrastar e soltar: no mesmo disco move, para outro disco copia, e com ⌥ sempre copia. A barra de espaço mostra a prévia do item.")
                    Text("O botão direito oferece Abrir com, Informações, Duplicar, Comprimir, Compartilhar, Copiar para e Mover para.")
                }

                HelpSection("Lixeira e duplicados") {
                    Text("Apagar manda para a Lixeira. Na Lixeira do Acha.i, Devolver põe o item de volta no lugar de onde saiu, e Limpar apaga tudo de vez, sempre perguntando antes.")
                    Text("Duplicados (⌥⇧⌘D) acha arquivos de conteúdo idêntico na pasta aberta ou entre os resultados de uma busca. Remover todos os duplicados mantém o arquivo mais antigo de cada grupo e compara cada cópia byte a byte antes de mandá-la para a Lixeira.")
                }

                HelpSection("Área de transferência e etiquetas") {
                    Text("Editar › Mostrar Área de Transferência lista os últimos arquivos copiados ou recortados, aqui ou em outros apps. Escolha um e clique em Colar aqui para colar na janela da frente, ou em Pôr na área de transferência para colar com ⌘V em qualquer app.")
                    Text("As etiquetas são as do Finder. Ponha ou tire pelo botão direito › Etiquetas; clique numa etiqueta na barra lateral para ver tudo o que a tem, ou arraste arquivos até ela.")
                }

                HelpSection("Ajustes") {
                    Text("Acha.i › Ajustes (⌘,) define onde as janelas novas abrem, o modo de visualização padrão, o que aparece na barra lateral, as etiquetas e o tamanho do histórico da área de transferência.")
                }

                HelpSection("Discos e servidores") {
                    Text("O botão ⏏ ao lado de um disco o ejeta. Ir › Conectar ao servidor (⌘K) abre pastas de rede, como smb://servidor/pasta.")
                }

                HelpSection("Permissão") {
                    Text("Para procurar em tudo, o Acha.i precisa do Acesso Total ao Disco: Ajustes do Sistema › Privacidade e Segurança › Acesso Total ao Disco › + › Acha.i. Sem ela, o macOS esconde pastas como Documentos, Mesa e discos externos.")
                }

                HelpSection("Privacidade") {
                    Text("O Acha.i não usa a internet, não cria índice e não coleta dados de uso.")
                }

                Link(destination: URL(string: "https://github.com/Imaidazo/acha-i")!) {
                    Label("Código e novidades no GitHub", systemImage: "arrow.up.right.square")
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HelpSection<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title2.bold())
            content
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A search pattern (shown literally: an asterisk would turn into italics) and what it finds.
private struct HelpPattern: View {
    let pattern: String
    let meaning: LocalizedStringKey

    init(_ pattern: String, _ meaning: LocalizedStringKey) {
        self.pattern = pattern
        self.meaning = meaning
    }

    var body: some View {
        GridRow {
            Text(verbatim: pattern).font(.body.monospaced().bold())
            Text(meaning).foregroundStyle(.secondary)
        }
    }
}
