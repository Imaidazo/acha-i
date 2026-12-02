import AchaiCore
import Foundation

// acha <pasta> <padrão> [--sistema]
// Prints one matching path per line, then a summary on stderr.
var args = Array(CommandLine.arguments.dropFirst())
let includeSystem = args.contains("--sistema")
args.removeAll { $0 == "--sistema" }

guard args.count == 2, let pattern = Pattern(args[1]) else {
    FileHandle.standardError.write(Data("uso: acha <pasta> <padrão> [--sistema]\n".utf8))
    exit(2)
}

let root = URL(fileURLWithPath: args[0], isDirectory: true)
let start = Date()
var found = 0
let stats = Scanner.scan(root: root, pattern: pattern, options: ScanOptions(includeSystem: includeSystem)) {
    found += 1
    print($0.url.path + ($0.isDirectory ? "/" : ""))
}
let seconds = String(format: "%.1f", Date().timeIntervalSince(start))
FileHandle.standardError.write(Data(
    "\(found) itens · examinou \(stats.examined) em \(seconds) s · \(stats.unreadable) pastas sem acesso\n".utf8))
