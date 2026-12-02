<p align="center"><img src="docs/imagens/icone.png" width="128" alt="Acha.i icon"></p>

# Acha.i

**A file manager for the Mac with MS-DOS-style search.** · [Português](README.md)

Finder searches an index (Spotlight's) that sometimes gets lost, and it mixes what you typed
with the contents and metadata of your files. The result: it misses files that exist, and shows
things you did not ask for.

Acha.i works like DOS `DIR`: **it reads the disk live and matches only the name** against a
simple pattern. If the file exists, it shows up — and only what matches what you typed shows up.

("Acha.i" plays on *acha*, Portuguese for "finds".)

## Searching

Pick a disk or folder in the tree on the left, type a pattern and press Return. The search
covers every subfolder (like `DIR /S`).

| Typed | Finds |
| --- | --- |
| `*.PDF` | every PDF |
| `A*.PDF` | PDFs whose name starts with A |
| `game.*` | `game` with any extension, or none |
| `colo?r.*` | `?` is exactly one character: finds `colour`, not `color` |
| `invoice` | every name that **contains** "invoice" (= `*invoice*`) |
| `*.PDF;*.DOCX` | several patterns at once, separated by `;` |

- Case and accents don't matter: `CAFE*.*` finds `Café.pdf`.
- By default, hidden folders, system folders, the inside of app bundles and developer folders
  (`node_modules`, `.git`, `build`…) are skipped. **Include system files** searches them too.
- File contents are never read for a search.

## Everything else, without Finder

- **Views**: icons, list or columns (Finder's, with a preview in the last column).
- **Open**, **Open With**, **Get Info** (with the full path on top), **Share**, **Compress**,
  **Duplicate**, **New Folder**.
- **Rename** in place: Return, or a click on the item that is already selected.
- **⌘C ⌘X ⌘V**: cut only moves when you paste.
- **Drag and drop** between folders, to and from other apps. Same disk moves, another disk
  copies, ⌥ always copies.
- **Space bar**: Quick Look.
- Its own **Trash**, with **Put Back** to where the item came from and **Empty** (asks first).
- **Duplicates**: finds files with identical contents in a folder or among search results, and
  removes every copy at once, keeping the oldest file. Each copy is compared **byte by byte**
  with the file that stays before it goes to the Trash.
- The list updates by itself when something changes on disk.
- English and Portuguese interface, following the Mac's language.

## Safety and privacy

- Nothing is deleted for good without your confirmation: everything goes to the Trash. The only
  permanent deletion is the Trash's **Empty**, which asks first.
- Acha.i does not use the network, keeps no index, does not run in the background and collects
  no usage data.

## Install

Acha.i is distributed as source code: you build it on your Mac.

**Requirements:** macOS 14.4 or later and Xcode 16 or later (Swift 6).

```sh
git clone https://github.com/Imaidazo/acha-i.git
cd acha-i
./scripts/montar-app.sh            # builds build/Acha.i.app
cp -R build/Acha.i.app /Applications/
```

Then, in **System Settings › Privacy & Security › Full Disk Access**, click **+** and choose
Acha.i. Without it, macOS hides some folders (Documents, Desktop, external disks) and asks about
each one.

> **Signing.** With nothing set up, the app is only signed locally ("ad hoc"), and after every
> rebuild macOS treats it as a different app and asks for permissions again. With an Apple
> developer account you can avoid that:
>
> ```sh
> ACHAI_ASSINATURA="Apple Development: Your Name (XXXXXXXXXX)" ./scripts/montar-app.sh
> ```
>
> (`security find-identity -v -p codesigning` lists the certificates on your Mac.)

### From the command line

The same search engine is available as a command:

```sh
swift build -c release --product acha
.build/release/acha "/Volumes/External" "*.PDF"           # one line per file
.build/release/acha ~/Documents "invoice" --sistema       # --sistema = include system files
```

## Contributing

```sh
swift test                          # engine tests (search, copy, Trash, duplicates)
./scripts/conferir-traducoes.py     # checks every interface text has a translation
```

- `Sources/AchaiCore`: the engine, no UI — patterns, disk walk, file operations, duplicates.
  All tested in `Tests/`.
- `Sources/AchaI`: the app (SwiftUI).
- `Sources/acha`: the command-line tool.
- `Resources/Localization`: translations. The texts in the code are Portuguese; English lives
  in `en.lproj/Localizable.strings`.
- `docs/specs/acha-i.md`: the specification and project decisions (in Portuguese).

The code, comments and commit history mix Portuguese and English; contributions in either
language are welcome.

## License

[MIT](LICENSE)
