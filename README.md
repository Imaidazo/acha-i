<p align="center"><img src="docs/imagens/icone.png" width="128" alt="Ícone do Acha.i"></p>

# Acha.i

**Um gerenciador de arquivos para o Mac com a busca do MS-DOS.** · [English](README.en.md)

O Finder procura num índice (o do Spotlight) que às vezes se perde, e mistura o que você
digitou com o conteúdo e os metadados dos arquivos. O resultado: não acha o que existe, e
mostra o que não foi pedido.

O Acha.i faz como o `DIR` do DOS: **lê o disco na hora e compara só o nome** com um padrão
simples. Se o arquivo existe, aparece; e só aparece o que casa com o que você digitou.

## A busca

Escolha um disco ou uma pasta na árvore à esquerda, digite o padrão e aperte Enter. A busca
inclui todas as subpastas (como o `DIR /S`).

| Digitado | Acha |
| --- | --- |
| `*.PDF` | todos os PDFs |
| `A*.PDF` | os PDFs cujo nome começa com A |
| `jogo.*` | `jogo` com qualquer extensão, ou sem extensão |
| `relat?rio.*` | `?` vale um caractere: `relatorio`, `relatório` |
| `fatura` | todo nome que **contém** "fatura" (= `*fatura*`) |
| `*.PDF;*.DOCX` | vários padrões de uma vez, separados por `;` |

- Maiúsculas e acentos não fazem diferença: `HABILITACAO*.*` acha `Habilitação.pdf`.
- Por padrão ficam de fora pastas ocultas, do sistema, o conteúdo de dentro dos apps e pastas
  de programação (`node_modules`, `.git`, `build`…). A caixa **Incluir arquivos do sistema**
  procura também nelas.
- Nunca olha o conteúdo dos arquivos.

## O resto do dia a dia, sem o Finder

- **Visualização** em ícones, lista ou colunas (as do Finder, com a prévia na última coluna).
- **Abrir**, **Abrir com**, **Informações** (com o caminho completo no topo), **Compartilhar**,
  **Comprimir**, **Duplicar**, **Nova pasta**.
- **Renomear** no próprio nome: Enter, ou um clique no item já selecionado.
- **⌘C ⌘X ⌘V**: recortar só move no momento de colar.
- **Arrastar e soltar** entre pastas, para outros apps e de outros apps. No mesmo disco move,
  para outro disco copia, ⌥ sempre copia.
- **Barra de espaço**: pré-visualização (Quick Look).
- **Lixeira** própria, com **Devolver** para o lugar de origem e **Limpar** (com confirmação).
- **Duplicados**: acha arquivos de conteúdo idêntico na pasta ou entre os resultados de uma
  busca, e remove todas as cópias de uma vez, mantendo o arquivo mais antigo. Cada cópia é
  comparada **byte a byte** com o arquivo que fica antes de ir para a Lixeira.
- A lista se atualiza sozinha quando algo muda no disco.
- Interface em português e inglês, conforme o idioma do Mac.

## Segurança e privacidade

- Nada é apagado de vez sem você confirmar: tudo vai para a Lixeira. A única exclusão
  definitiva é o **Limpar** da Lixeira, que pergunta antes.
- O Acha.i não usa a internet, não tem índice próprio, não roda em segundo plano e não coleta
  dados de uso.

## Instalar

O Acha.i é distribuído como código: você compila no seu Mac.

**Requisitos:** macOS 14.4 ou mais recente e Xcode 16 ou mais recente (com o Swift 6).

```sh
git clone https://github.com/Imaidazo/acha-i.git
cd acha-i
./scripts/montar-app.sh            # cria build/Acha.i.app
cp -R build/Acha.i.app /Applications/
```

Depois, em **Ajustes do Sistema › Privacidade e Segurança › Acesso Total ao Disco**, clique em
**+** e escolha o Acha.i. Sem isso o macOS esconde algumas pastas (Documentos, Mesa, discos
externos) e pergunta a cada uma.

> **Assinatura.** Sem nada configurado, o app é assinado só localmente ("ad hoc"), e a cada
> nova compilação o macOS o trata como outro app e pede as permissões de novo. Quem tem uma
> conta de desenvolvedor Apple evita isso:
>
> ```sh
> ACHAI_ASSINATURA="Apple Development: Seu Nome (XXXXXXXXXX)" ./scripts/montar-app.sh
> ```
>
> (`security find-identity -v -p codesigning` lista os certificados do seu Mac.)

### Pela linha de comando

O mesmo motor de busca existe como comando:

```sh
swift build -c release --product acha
.build/release/acha "/Volumes/Externo" "*.PDF"            # uma linha por arquivo
.build/release/acha ~/Documentos "fatura" --sistema
```

## Para quem quer contribuir

```sh
swift test                          # testes do motor (busca, cópia, Lixeira, duplicados)
./scripts/conferir-traducoes.py     # confere se todo texto da interface tem tradução
```

- `Sources/AchaiCore`: o motor, sem interface — padrões, varredura do disco, operações com
  arquivos, duplicados. Tudo testado em `Tests/`.
- `Sources/AchaI`: o app (SwiftUI).
- `Sources/acha`: o comando de linha.
- `Resources/Localization`: as traduções. Os textos do código são o português; o inglês fica
  em `en.lproj/Localizable.strings`.
- `docs/specs/acha-i.md`: a especificação e as decisões do projeto.

## Licença

[MIT](LICENSE)
