import AppKit
import Foundation

/// Mantém uma única cópia do app, em Aplicativos.
///
/// - Aberto fora de Aplicativos (de Transferências, por exemplo), oferece se
///   mover para lá: substitui a versão antiga, fecha a que estiver aberta e
///   abre de novo. Assim o ícone fixado no Dock continua valendo e a
///   atualização pelo app funciona.
/// - Em Aplicativos, procura outras cópias dele mesmo (builds antigos em
///   Transferências) e oferece mandar para o Lixo.
@MainActor
enum AppLocation {
    private static var current: URL { Bundle.main.bundleURL }

    static var isInApplications: Bool {
        let path = current.deletingLastPathComponent().path
        return path == "/Applications" || path == NSHomeDirectory() + "/Applications"
    }

    /// Chamado ao abrir o app (fora do modo demonstração).
    static func checkAtLaunch() {
        guard !AppInfo.isDemo, !ProcessInfo.processInfo.arguments.contains("--install-update") else { return }
        if isInApplications {
            offerToRemoveOldCopies()
        } else {
            offerToMove()
        }
    }

    // MARK: - Mover para Aplicativos

    private static func offerToMove() {
        let defaults = UserDefaults.standard
        let key = "declinedMoveFrom"
        if defaults.string(forKey: key) == current.path { return }

        let alert = NSAlert()
        alert.messageText = "Mover para a pasta Aplicativos?"
        alert.informativeText = "O \(AppInfo.displayName) está aberto fora de Aplicativos. Em Aplicativos ele fica num lugar só: o ícone do Dock continua valendo e as atualizações pelo app funcionam. A versão que estiver lá é substituída; perfis e eventos continuam."
        alert.addButton(withTitle: "Mover para Aplicativos")
        alert.addButton(withTitle: "Agora Não")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else {
            defaults.set(current.path, forKey: key)
            return
        }
        do {
            try moveToApplications()
        } catch {
            let failure = NSAlert()
            failure.messageText = "Não foi possível mover"
            failure.informativeText = "\(error.localizedDescription)\n\nVocê pode arrastar o app para Aplicativos pelo Finder."
            failure.runModal()
        }
    }

    private static func moveToApplications() throws {
        let fileManager = FileManager.default
        var folder = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if !fileManager.isWritableFile(atPath: folder.path) {
            folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications", isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let destination = folder.appendingPathComponent(current.lastPathComponent)

        // A versão antiga aberta precisa fechar antes da troca.
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: AppInfo.bundleIdentifier)
        where app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            _ = app.terminate()
        }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, NSRunningApplication.runningApplications(withBundleIdentifier: AppInfo.bundleIdentifier).count > 1 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }

        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.trashItem(at: destination, resultingItemURL: nil)
        }
        // Copia (mesmo de um lugar temporário do macOS, a cópia é idêntica).
        try fileManager.copyItem(at: current, to: destination)
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", destination.path]
        try? xattr.run()
        xattr.waitUntilExit()

        // Abre a cópia de Aplicativos depois que esta fechar.
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \(quote(destination.path))"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/usr/bin/nohup /bin/sh -c \(quote(script)) >/dev/null 2>&1 &"]
        try process.run()
        NSApp.terminate(nil)
    }

    // MARK: - Cópias antigas

    /// Outras cópias deste app que o macOS conhece (builds antigos).
    static func otherCopies() -> [URL] {
        let me = current.resolvingSymlinksInPath().standardizedFileURL
        return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: AppInfo.bundleIdentifier)
            .map { $0.resolvingSymlinksInPath().standardizedFileURL }
            .filter { url in
                url != me
                    && !url.path.contains("/AppTranslocation/")
                    && !url.path.contains("/.Trash/")
                    && !url.path.contains("/DerivedData/")
                    && !url.lastPathComponent.hasPrefix(".")
                    && FileManager.default.fileExists(atPath: url.path)
                    && FileManager.default.isDeletableFile(atPath: url.path)
            }
    }

    private static func offerToRemoveOldCopies() {
        let defaults = UserDefaults.standard
        let key = "keptAppCopies"
        let declined = Set(defaults.stringArray(forKey: key) ?? [])
        let copies = otherCopies().filter { !declined.contains($0.path) }
        guard !copies.isEmpty else { return }

        let alert = NSAlert()
        alert.messageText = copies.count == 1 ? "Há outra cópia do \(AppInfo.displayName) no Mac" : "Há \(copies.count) cópias antigas do \(AppInfo.displayName) no Mac"
        let list = copies.prefix(8).map { "• " + displayPath($0) }.joined(separator: "\n")
        alert.informativeText = "\(list)\n\nMandar para o Lixo? A versão em uso, em Aplicativos, continua. Se alguma estiver fixada no Dock, fixe esta no lugar."
        alert.addButton(withTitle: "Mandar para o Lixo")
        alert.addButton(withTitle: "Manter")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else {
            defaults.set(Array(declined.union(copies.map(\.path))), forKey: key)
            return
        }
        NSWorkspace.shared.recycle(copies) { _, _ in }
    }

    private static func displayPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
