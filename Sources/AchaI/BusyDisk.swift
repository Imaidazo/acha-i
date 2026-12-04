import AppKit
import SwiftUI

/// Who keeps a disk from being ejected: the programs with files (or their working folder) open
/// on it, found the way Activity Monitor finds them (`lsof`).
struct DiskHolder: Identifiable, Hashable {
    let pid: pid_t
    let name: String
    /// A regular app (with a Dock icon or a menu bar presence).
    let isApp: Bool
    /// Owned by macOS (Spotlight, for example): an app cannot close it.
    let isSystem: Bool
    /// For a Terminal program: the app it runs in ("Terminal", "Visual Studio Code"…).
    var hostApp: String?
    var id: pid_t { pid }

    /// A command shell (zsh, bash…): interactive shells ignore the polite stop signal on
    /// purpose; what ends them is the signal sent when their Terminal window is closed.
    var isShell: Bool {
        ["zsh", "bash", "sh", "fish", "tcsh", "csh", "ksh"].contains(name.trimmingCharacters(in: CharacterSet(charactersIn: "-")))
    }

    var icon: NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
    }

    /// Everyone using `volume`, except Acha.i itself (it steps out of the disk before ejecting).
    nonisolated static func using(_ volume: URL) -> [DiskHolder] {
        guard let data = SearchModel.run("/usr/sbin/lsof", ["-w", "-F", "pcL", volume.path]),
              let text = String(data: data, encoding: .utf8) else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        let user = NSUserName()
        var holders: [pid_t: (command: String, login: String)] = [:]
        var pid: pid_t = 0
        for line in text.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = pid_t(value) ?? 0; holders[pid] = holders[pid] ?? ("", "")
            case "c": holders[pid]?.command = value
            case "L": holders[pid]?.login = value
            default: break
            }
        }
        // Parent of every process, to say which app a Terminal program belongs to.
        var parent: [pid_t: pid_t] = [:]
        if let ps = SearchModel.run("/bin/ps", ["-axo", "pid=,ppid="]), let table = String(data: ps, encoding: .utf8) {
            for line in table.split(separator: "\n") {
                let parts = line.split(separator: " ").compactMap { pid_t($0) }
                if parts.count == 2 { parent[parts[0]] = parts[1] }
            }
        }
        func host(of pid: pid_t) -> String? {
            var current = parent[pid]
            for _ in 0..<10 {
                guard let p = current, p > 1 else { return nil }
                if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy != .prohibited {
                    return app.localizedName
                }
                current = parent[p]
            }
            return nil
        }
        return holders.filter { $0.key != me && $0.key > 0 }.map { pid, info in
            let app = NSRunningApplication(processIdentifier: pid)
            let isApp = app.map { $0.activationPolicy != .prohibited } ?? false
            return DiskHolder(pid: pid, name: app?.localizedName ?? info.command, isApp: isApp,
                              isSystem: !info.login.isEmpty && info.login != user,
                              hostApp: isApp ? nil : host(of: pid))
        }
        .sorted { ($0.isApp ? 0 : 1, $0.name) < ($1.isApp ? 0 : 1, $1.name) }
    }

    /// Asks it to quit the usual way: an app gets the same request as ⌘Q (and asks to save
    /// what is unsaved); a Terminal program gets SIGTERM, the polite stop signal.
    func close() {
        if isApp, let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
        } else {
            // The programs it started go too (they often sit in the same folder).
            for child in DiskHolder.descendants(of: pid) { kill(child, SIGTERM) }
            kill(pid, isShell ? SIGHUP : SIGTERM)
        }
    }

    /// Every process started by `pid`, children first.
    nonisolated static func descendants(of pid: pid_t) -> [pid_t] {
        guard let ps = SearchModel.run("/bin/ps", ["-axo", "pid=,ppid="]),
              let table = String(data: ps, encoding: .utf8) else { return [] }
        var children: [pid_t: [pid_t]] = [:]
        for line in table.split(separator: "\n") {
            let parts = line.split(separator: " ").compactMap { pid_t($0) }
            if parts.count == 2 { children[parts[1], default: []].append(parts[0]) }
        }
        var found: [pid_t] = []
        var queue = children[pid] ?? []
        while let next = queue.popLast() {
            found.append(next)
            queue += children[next] ?? []
        }
        return found.reversed()
    }

    /// Only after the person asked, when the polite way did not work (Activity Monitor's
    /// Force Quit): unsaved work in that program is lost.
    func forceClose() {
        if isApp, let app = NSRunningApplication(processIdentifier: pid) {
            app.forceTerminate()
        } else {
            // Stop it first so it cannot start new programs, then its programs, then it.
            kill(pid, SIGSTOP)
            for child in DiskHolder.descendants(of: pid) { kill(child, SIGKILL) }
            kill(pid, SIGKILL)
        }
    }

    var isRunning: Bool { kill(pid, 0) == 0 }
}

/// "Disco em uso": the list, Cancelar and Fechar todos e ejetar — or, when some did not close
/// the normal way, Forçar fechamento.
struct BusyDiskSheet: View {
    let volumeName: String
    let holders: [DiskHolder]
    /// The second round: these were asked to quit and did not.
    var refused = false
    let onCancel: () -> Void
    let onCloseAll: () -> Void

    var body: some View {
        let closable = holders.filter { !$0.isSystem }
        let system = holders.filter(\.isSystem)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive.badge.exclamationmark").font(.largeTitle).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("“\(volumeName)” está em uso").font(.headline)
                    Text(closable.isEmpty ? "Quem está usando o disco é o próprio macOS."
                         : refused ? "Estes programas não fecharam do jeito normal:"
                         : "Para ejetar, estes programas precisam ser fechados:")
                        .foregroundStyle(.secondary)
                }
            }
            List {
                ForEach(closable) { holder in
                    HolderRow(holder: holder)
                }
                if !system.isEmpty {
                    Section("Do sistema (não podem ser fechados por aqui)") {
                        ForEach(system) { HolderRow(holder: $0) }
                    }
                }
            }
            .frame(minHeight: 180)
            Text(refused && !closable.isEmpty
                 ? "Forçar fechamento é como o Forçar Encerrar do Monitor de Atividade: o que não estiver salvo nesses programas se perde."
                 : system.isEmpty
                 ? "Os apps fecham como no ⌘Q: se algum tiver um documento sem salvar, ele mesmo pergunta antes."
                 : "Processos do sistema, como o Spotlight, costumam soltar o disco em instantes. Se o disco não for ejetado, tente de novo daqui a pouco.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                if refused && !closable.isEmpty {
                    Button("Forçar fechamento e ejetar", role: .destructive, action: onCloseAll)
                } else {
                    Button(closable.isEmpty ? "Tentar ejetar de novo" : "Fechar todos e ejetar", action: onCloseAll)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

private struct HolderRow: View {
    let holder: DiskHolder

    var body: some View {
        HStack(spacing: 10) {
            if let icon = holder.icon {
                Image(nsImage: icon).resizable().frame(width: 24, height: 24)
            } else {
                Image(systemName: holder.isSystem ? "gearshape" : "terminal").frame(width: 24, height: 24)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: holder.name)
                Text(holder.isApp ? String(localized: "App")
                     : holder.isSystem ? String(localized: "Processo do sistema")
                     : holder.hostApp.map { String(localized: "Programa de Terminal, numa janela do \($0)") }
                     ?? String(localized: "Programa de Terminal"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
