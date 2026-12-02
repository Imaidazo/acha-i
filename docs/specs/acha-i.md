# Acha.i — especificação

Versão 1 · 01/12/2026 · Licença MIT · Código aberto (GitHub)

## O problema

O Finder não acha arquivos que existem, e quando acha mistura o resultado com coisas que não
foram pedidas. Isso tem duas causas:

1. **Depende do índice do Spotlight**, e o índice se perde. Caso real: a indexação
   de um disco externo estava "ligada", e mesmo assim a busca por um documento no índice voltou
   vazia. Uma leitura direta do disco achou o arquivo em 17 segundos.
2. **A busca é "inteligente"**: casa o texto com o conteúdo, os metadados e os tipos dos
   arquivos, não só com o nome.

O `DIR` do MS-DOS fazia o contrário. Ele lia as pastas na hora e casava **só o nome** com um
padrão simples (`*`, `?`). O resultado era literal e previsível.

## A ideia

Um gerenciador de arquivos para o Mac, para substituir o Finder no dia a dia, com a busca do DOS
no centro. Tudo acontece dentro do app: buscar, abrir, copiar, mover, apagar, renomear e navegar.

## Princípios

1. **Literal.** A busca olha só o nome do arquivo, nunca o conteúdo.
2. **Sem índice.** O app lê o disco na hora. Se o arquivo existe, aparece.
3. **Previsível.** O mesmo padrão no mesmo lugar dá sempre o mesmo resultado.
4. **Seguro.** Apagar manda para a Lixeira do Mac. Apagar de vez só esvaziando a Lixeira, com
   confirmação.

## A janela

```
┌──────────────────┬───────────────────────────────────────────────────┐
│ DISCOS           │ 📁 Externo › Projetos           🔍 [ A*.PDF      ] │
│ ▾ 💽 Macintosh HD │ ☐ incluir arquivos do sistema                     │
│   ▸ Usuários     ├───────────────────────────────────────────────────┤
│ ▾ 💾 Externo      │ Nome ▲          Pasta          Tamanho   Data     │
│   ▸ Nuvem        │ Artigo.pdf      …/Documentos   2,1 MB   15/09/26  │
│   ▾ Projetos     │ Ata.pdf         …/Reuniões     0,3 MB   02/10/26  │
│     ▸ PDF_i      │                                                   │
│                  │ 2 itens · 2,4 MB · procurou 48.211 em 1,2 s  [■]  │
└──────────────────┴───────────────────────────────────────────────────┘
```

- **À esquerda:** a árvore de todos os discos montados (interno, externos, de rede) e das
  pastas.
- **O lugar selecionado na árvore** é onde a busca acontece, **sempre incluindo as subpastas**
  (como o `DIR /S`). Selecionar um disco procura no disco inteiro.
- **Em cima:** um campo de busca comum, onde se digita o padrão no estilo DOS.
- **Sem nada digitado,** o painel mostra o conteúdo da pasta selecionada, como num navegador
  normal.
- **Com padrão,** mostra os resultados conforme vão sendo encontrados, sem esperar a busca
  terminar. Um botão interrompe a busca.
- **Na linha de baixo:** quantos itens, o tamanho total, quantos arquivos foram examinados e
  quanto tempo levou.

## A busca

| Digitado | Acha |
| --- | --- |
| `*.PDF` | todos os PDFs |
| `A*.PDF` | PDFs cujo nome começa com A |
| `jogo.*` | `jogo` com qualquer extensão, inclusive sem extensão |
| `relat?rio.*` | `?` vale exatamente um caractere: `relatorio`, `relatório` |
| `fatura` (palavra solta) | todo nome que **contém** "fatura", com qualquer extensão (= `*fatura*`) |

Regras:

- **Maiúsculas e acentos não fazem diferença.** `*.PDF` acha `.pdf`, e `HABILITACAO*.*` acha
  `Habilitação.pdf`. Isso inclui as duas formas Unicode que o macOS usa para gravar acentos
  (NFC e NFD).
- `*` vale qualquer sequência, inclusive pontos e espaços. Não há o limite 8.3 do DOS:
  `A*B.PDF` exige nome começando com A e terminando com B.
- **Pastas também aparecem** quando o nome casa, como no DOS, com um ícone que as distingue.
- *Decisão provisória (minha):* vários padrões separados por `;`, como em `*.PDF;*.DOCX`. Usei
  `;` porque nomes de arquivo têm espaços.

### Pastas puladas por padrão

Ficam de fora, a menos que a caixa **"incluir arquivos do sistema"** esteja marcada (o
equivalente ao `/A:H` do DOS):

- itens ocultos (nome começando com ponto, ou marcados como ocultos);
- `~/Library` e as pastas de sistema (`/System`, `/private`, `/Library` etc.);
- o conteúdo de dentro de pacotes (`.app`, `.photoslibrary`, `.xcodeproj`…). O pacote em si
  aparece como um item;
- pastas de ferramentas de programação: `node_modules`, `.git`, `build`, `DerivedData`,
  `Pods`, `.venv`, `__pycache__`.

## Ações

Sobre um ou vários itens selecionados, na lista de resultados ou no navegador:

| Ação | Comportamento |
| --- | --- |
| Abrir | clique duplo abre no app padrão do arquivo. Pasta abre dentro do Acha.i |
| Ir para a pasta | mostra o item dentro da pasta onde ele está, no próprio Acha.i |
| Ordenar | clicar no título da coluna (nome, pasta, tamanho, data, tipo), como o `/O` do DOS |
| Copiar / Mover | para uma pasta escolhida na árvore ou por arrastar e soltar. Se o nome já existe: pergunta (substituir, manter os dois, pular) |
| Apagar | envia para a Lixeira do Mac |
| Renomear | no próprio nome, como no Finder (Enter) |
| Nova pasta | na pasta atual |
| Pré-visualizar | barra de espaço, com o Quick Look do sistema |
| Marcar duplicados | agrupa arquivos idênticos: primeiro por tamanho, depois pelo conteúdo (hash) |

## O que o Acha.i não faz

- Busca por conteúdo dentro dos arquivos.
- Índice próprio ou serviço rodando em segundo plano.
- Etiquetas, iCloud, AirDrop e compartilhamento (podem vir depois).
- Mexer no Finder ou no Dock. O ícone do Finder não sai do Dock pelo caminho normal do macOS.

## Técnica

- **Swift + SwiftUI**, app nativo do Mac. Mínimo: macOS 14.4 (decisão minha, para alcançar mais
  gente na comunidade).
- **Motor de busca num pacote Swift separado** da interface (`AchaiCore`), com testes
  automáticos: o tradutor de padrões, a comparação de nomes e a varredura.
- **Varredura direta do disco**, em segundo plano, com cancelamento. A primeira medição foi
  com `find`: um disco externo inteiro em 17 s. Meta: igual ou melhor.
- **Sem sandbox:** o app precisa ler o disco inteiro. Na primeira vez, ele orienta o usuário a
  dar **Acesso Total ao Disco** em Ajustes do Sistema › Privacidade e Segurança.
- **Distribuição:** só o código no GitHub. Quem quiser compila no Xcode. Sem assinatura nem App
  Store.
- **Idiomas:** português do Brasil e inglês (comunidade). Decisão minha.

## Etapas

Cada etapa termina com algo que funciona, e com um commit.

1. **Motor de busca:** padrões, comparação sem maiúsculas e acentos, varredura com as
   exclusões e cancelamento. Testes automáticos. Prova: achar um documento num disco externo, com os mesmos
   resultados do `find` e sem o lixo de build.
2. **Janela:** árvore de discos, campo de busca, lista ordenável com resultados chegando aos
   poucos, contador e botão de parar.
3. **Ações nos resultados:** abrir, ir para a pasta, copiar, mover (com conflito de nome) e
   Lixeira.
4. **Navegador:** conteúdo da pasta sem busca, renomear, nova pasta, arrastar e soltar, Quick
   Look.
5. **Duplicados.**
6. **Publicação:** README em português e inglês, instruções de compilação e repositório no
   GitHub.

## Em aberto

- Separador de vários padrões (`;`): decisão provisória, confirmar com o uso.
- Mostrar ou não o resultado da busca agrupado por pasta (hoje: lista plana com a coluna
  "Pasta").
