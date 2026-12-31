import AppKit
import CoreServices
import Foundation
import PhotoEditorCore
import PhotoEditorModel

/// Mantém uma única cópia do app, em Aplicativos.
///
/// - Aberto fora de Aplicativos (de Transferências, por exemplo), oferece se
///   mover para lá: substitui a versão antiga, fecha a que estiver aberta e
///   abre de novo. Assim o ícone fixado no Dock continua valendo e a
///   atualização pelo app funciona.
/// - Em Aplicativos, procura outras cópias dele mesmo (builds antigos em
///   Transferências) e oferece mandar para o Lixo.
///
/// Com duas cópias abertas, a que abriu por último fica, e pede para a outra
/// encerrar: elas usam os mesmos dados.
@MainActor
enum AppLocation {
    private static var current: URL { Bundle.main.bundleURL }

    // MARK: - Duas cópias abertas

    private static var openCopies: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: AppInfo.bundleIdentifier)
            .filter { !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }

    static var isOtherCopyOpen: Bool { !openCopies.isEmpty }

    /// Pede como quem usa "Encerrar": ela salva tudo e, se estiver copiando
    /// fotos, pergunta antes.
    static func closeOlderCopies() {
        let me = NSRunningApplication.current
        func order(_ app: NSRunningApplication) -> (Date, pid_t) { (app.launchDate ?? .distantPast, app.processIdentifier) }
        for app in openCopies where order(app) < (me.launchDate ?? Date(), me.processIdentifier) { _ = app.terminate() }
    }

    /// Conta ao macOS que o app deste lugar mudou. O Dock ainda pode mostrar o
    /// ícone da versão anterior por um tempo: ele guarda a imagem.
    static func register(_ app: URL) {
        LSRegisterURL(app as CFURL, true)
    }

    static var isInApplications: Bool {
        let path = current.deletingLastPathComponent().path
        return path == "/Applications" || path == NSHomeDirectory() + "/Applications"
    }

    /// Chamado depois de abrir o app (fora do modo demonstração).
    static func checkAtLaunch(_ model: AppModel) {
        guard !AppInfo.isDemo, !ProcessInfo.processInfo.arguments.contains("--install-update") else { return }
        if isInApplications {
            offerToRemoveOldCopies(model)
        } else {
            offerToMove(model)
        }
    }

    // MARK: - Mover para Aplicativos

    private static func offerToMove(_ model: AppModel) {
        let defaults = UserDefaults.standard
        let key = "declinedMoveFrom"
        if defaults.string(forKey: key) == current.path { return }

        model.alert = AppAlert(
            title: tr("Mover para a pasta Aplicativos?"),
            message: tr("O \(AppInfo.displayName) está aberto fora de Aplicativos. Em Aplicativos ele fica num lugar só: o ícone do Dock continua valendo e as atualizações pelo app funcionam. A versão que estiver lá é substituída; perfis e eventos continuam."),
            buttons: [
                AppAlert.Button(tr("Mover para Aplicativos"), role: .main) { move(model) },
                AppAlert.Button(tr("Agora Não"), role: .cancel) { defaults.set(current.path, forKey: key) }
            ]
        )
    }

    private static func move(_ model: AppModel) {
        Task {
            // Com um aviso aberto, o macOS não deixa o app encerrar nem mostrar outro.
            for _ in 0..<40 where NSApp.windows.contains(where: { $0.attachedSheet != nil }) { try? await Task.sleep(for: .milliseconds(50)) }
            do {
                model.flushPendingWrites()
                try moveToApplications()
            } catch {
                model.alert = AppAlert(
                    title: tr("Não foi possível mover"),
                    message: tr("\(error.localizedDescription)\n\nVocê pode arrastar o app para Aplicativos pelo Finder.")
                )
            }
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

        try openAfterQuitting(destination)
        NSApp.terminate(nil)
    }

    // MARK: - Reabrir

    /// Fecha e abre de novo, para o idioma novo valer.
    static func reopen(_ model: AppModel) {
        model.flushPendingWrites()
        do {
            try openAfterQuitting(current)
            NSApp.terminate(nil)
        } catch {
            model.alert = AppAlert(title: tr("Não foi possível reabrir"), message: tr("Encerre o app e abra de novo: o idioma já está escolhido."))
        }
    }

    /// Abre um app (este, ou a cópia de Aplicativos) depois que este fechar.
    private static func openAfterQuitting(_ app: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \(quote(app.path))"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/usr/bin/nohup /bin/sh -c \(quote(script)) >/dev/null 2>&1 &"]
        try process.run()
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

    private static func offerToRemoveOldCopies(_ model: AppModel) {
        let defaults = UserDefaults.standard
        let key = "keptAppCopies"
        let declined = Set(defaults.stringArray(forKey: key) ?? [])
        let copies = otherCopies().filter { !declined.contains($0.path) }
        guard !copies.isEmpty else { return }

        let list = copies.prefix(8).map { "• " + displayPath($0) }.joined(separator: "\n")
        model.alert = AppAlert(
            title: copies.count == 1 ? tr("Há outra cópia do \(AppInfo.displayName) no Mac") : tr("Há \(copies.count) cópias antigas do \(AppInfo.displayName) no Mac"),
            message: tr("\(list)\n\nMandar para o Lixo? A versão em uso, em Aplicativos, continua. Se alguma estiver fixada no Dock, fixe esta no lugar."),
            buttons: [
                AppAlert.Button(tr("Mandar para o Lixo"), role: .main) { NSWorkspace.shared.recycle(copies) { _, _ in } },
                AppAlert.Button(tr("Manter"), role: .cancel) { defaults.set(Array(declined.union(copies.map(\.path))), forKey: key) }
            ]
        )
    }

    private static func displayPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
