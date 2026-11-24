import AppKit
import Foundation
import Observation
import PhotoEditorCore

/// Procura, baixa e instala versões novas do app (GitHub Releases).
///
/// Só acessa a internet quando você pede (ou se ligar "Procurar atualizações
/// automaticamente" nos Ajustes), e só para baixar o app: nenhum dado sai do
/// Mac. A instalação troca o app no mesmo lugar e abre de novo; perfis,
/// eventos e exemplos ficam na pasta de dados e continuam como estão.
@Observable
@MainActor
final class Updater {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppRelease)
        case downloading(AppRelease, Double)
        case installing(AppRelease)
        case failed(String)
    }

    enum UpdateError: LocalizedError {
        case server
        case noFile
        case invalidApp
        case translocated
        case readOnlyLocation
        case blocked
        case unzip

        var errorDescription: String? {
            switch self {
            case .server: return "Não foi possível falar com o GitHub agora."
            case .noFile: return "A versão publicada não tem o arquivo do app."
            case .invalidApp: return "O arquivo baixado não é este app."
            case .translocated: return "O app está rodando direto da pasta em que foi baixado. Mova o \(AppInfo.displayName) para a pasta Aplicativos, abra de novo e tente outra vez."
            case .readOnlyLocation: return "Não há permissão para trocar o app na pasta em que ele está. Mova o \(AppInfo.displayName) para a pasta Aplicativos e tente de novo."
            case .blocked: return "O macOS não deixou o app trocar a si mesmo. Em Ajustes do Sistema › Privacidade e Segurança › Gerenciamento de Apps, ative o \(AppInfo.displayName) e tente de novo. A versão atual continua instalada."
            case .unzip: return "Não foi possível abrir o arquivo baixado."
            }
        }
    }

    var state: State = .idle
    /// Mostra a janela de atualização.
    var isPresented = false
    /// A troca foi barrada pelo macOS (permissão de Gerenciamento de Apps).
    var needsPermission = false

    static let repository = "igabrielbrito/photoeditor"

    private var feedURL: URL {
        AppInfo.isDevelopmentBuild
            ? URL(string: "https://api.github.com/repos/\(Self.repository)/releases/tags/dev")!
            : URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!
    }

    /// Nome dos arquivos deste canal: "PhotoEditor-Dev" ou "PhotoEditor".
    private var assetPrefix: String {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? AppInfo.displayName
        return name.replacingOccurrences(of: " ", with: "-")
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    /// Procura em segundo plano, no máximo uma vez a cada ~20 horas.
    func checkIfDue() {
        guard !AppInfo.isDemo else { return }
        let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 20 * 3600 else { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        guard !isBusy else {
            if userInitiated { isPresented = true }
            return
        }
        needsPermission = false
        state = .checking
        if userInitiated { isPresented = true }
        do {
            var request = URLRequest(url: feedURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("PhotoEditor-Updater", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.server }
            UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
            guard let release = UpdateCatalog.release(fromGitHubJSON: data, appName: assetPrefix) else { throw UpdateError.noFile }
            if UpdateCatalog.isNewer(version: release.version, build: release.build, than: AppInfo.version, currentBuild: Int(AppInfo.build) ?? 0) {
                state = .available(release)
                isPresented = true
            } else {
                state = .upToDate
            }
        } catch {
            // Procura automática sem internet: fica quieto.
            state = userInitiated ? .failed(Self.message(for: error)) : .idle
        }
    }

    /// Baixa, confere, troca o app no lugar e abre de novo.
    ///
    /// A troca acontece com o app ainda aberto: se o macOS não deixar, o erro
    /// aparece aqui e a versão atual continua funcionando.
    /// - Parameter localFile: arquivo já baixado (o CI usa para testar a troca).
    func install(_ release: AppRelease, localFile: URL? = nil) async {
        needsPermission = false
        state = .downloading(release, 0)
        let current = Bundle.main.bundleURL
        var replaced = false
        do {
            try Self.checkLocation(of: current)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoEditorUpdate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let zip: URL
            if let localFile {
                zip = localFile
            } else {
                zip = folder.appendingPathComponent(release.assetName)
                try await Self.download(release.downloadURL, to: zip, expectedSize: release.size) { fraction in
                    Task { @MainActor in
                        guard case .downloading = self.state else { return }
                        self.state = .downloading(release, fraction)
                    }
                }
            }
            state = .installing(release)
            let newApp = try await Self.unzip(zip, into: folder)
            try Self.verify(newApp)
            let backup = try Self.replace(current, with: newApp)
            replaced = true
            try Self.relaunch(current, removing: [backup, folder])
            NSApp.terminate(nil)
        } catch {
            if replaced {
                state = .failed("A versão nova já está instalada. Feche o app e abra de novo para usar.")
                return
            }
            if (error as? UpdateError) == .blocked { needsPermission = true }
            state = .failed(Self.message(for: error))
        }
    }

    /// `--install-update <zip>`: instala um arquivo local, como se tivesse
    /// sido baixado. O CI usa para conferir que a troca e a reabertura funcionam.
    func installFromArgumentIfRequested() {
        guard let path = AppInfo.argument("--install-update") else { return }
        let zip = URL(fileURLWithPath: path)
        let release = AppRelease(version: AppInfo.version, build: Int(AppInfo.build) ?? 0, assetName: zip.lastPathComponent, downloadURL: zip)
        isPresented = true
        Task { await install(release, localFile: zip) }
    }

    /// Abre os Ajustes do Sistema na permissão de Gerenciamento de Apps.
    func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Apaga a cópia da versão anterior, se uma atualização não terminou de limpar.
    static func removeLeftovers() {
        guard !AppInfo.isDemo else { return }
        let current = Bundle.main.bundleURL
        let prefix = ".\(current.lastPathComponent).antigo"
        let parent = current.deletingLastPathComponent()
        guard let items = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) else { return }
        for item in items where item.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: item)
        }
    }

    // MARK: - Etapas

    private static func checkLocation(of app: URL) throws {
        if app.path.contains("/AppTranslocation/") { throw UpdateError.translocated }
        let parent = app.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else { throw UpdateError.readOnlyLocation }
    }

    /// Baixa fora da thread principal, avisando o progresso a cada 1%.
    nonisolated private static func download(_ url: URL, to destination: URL, expectedSize: Int?, progress: @escaping @Sendable (Double) -> Void) async throws {
        var request = URLRequest(url: url)
        request.setValue("PhotoEditor-Updater", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.server }
        let expected = response.expectedContentLength > 0 ? Double(response.expectedContentLength) : Double(expectedSize ?? 0)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        var buffer = Data()
        buffer.reserveCapacity(1 << 16)
        var received = 0.0
        var reported = 0.0
        for try await byte in bytes {
            buffer.append(byte)
            guard buffer.count >= 1 << 16 else { continue }
            try handle.write(contentsOf: buffer)
            received += Double(buffer.count)
            buffer.removeAll(keepingCapacity: true)
            if expected > 0, received / expected - reported >= 0.01 {
                reported = min(received / expected, 1)
                progress(reported)
            }
        }
        if !buffer.isEmpty { try handle.write(contentsOf: buffer) }
        progress(1)
    }

    private static func unzip(_ zip: URL, into folder: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", zip.path, folder.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw UpdateError.unzip }
            let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            guard let app = items.first(where: { $0.pathExtension == "app" }) else { throw UpdateError.unzip }
            return app
        }.value
    }

    private static func verify(_ app: URL) throws {
        guard let bundle = Bundle(url: app), bundle.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateError.invalidApp
        }
    }

    /// Põe a versão nova no lugar da atual e devolve onde ficou a anterior.
    /// Se algo falhar no meio, a versão atual volta para o lugar.
    private static func replace(_ current: URL, with newApp: URL) throws -> URL {
        let fileManager = FileManager.default
        let suffix = UUID().uuidString.prefix(8)
        let backup = current.deletingLastPathComponent().appendingPathComponent(".\(current.lastPathComponent).antigo-\(suffix)", isDirectory: true)
        do {
            try fileManager.moveItem(at: current, to: backup)
        } catch {
            if isPermissionError(error) { throw UpdateError.blocked }
            throw error
        }
        do {
            try fileManager.moveItem(at: newApp, to: current)
        } catch {
            try? fileManager.moveItem(at: backup, to: current)
            if isPermissionError(error) { throw UpdateError.blocked }
            throw error
        }
        return backup
    }

    /// Um script pequeno espera este app fechar, apaga a versão anterior e abre a nova.
    private static func relaunch(_ app: URL, removing leftovers: [URL]) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let removals = leftovers.map { "/bin/rm -rf \(quote($0.path))" }.joined(separator: "\n")
        let script = """
        #!/bin/sh
        while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done
        /usr/bin/xattr -dr com.apple.quarantine \(quote(app.path)) 2>/dev/null
        /usr/bin/open \(quote(app.path))
        \(removals)
        /bin/rm -f "$0"
        """
        let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoEditorUpdate-\(UUID().uuidString).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/usr/bin/nohup /bin/sh \(quote(scriptURL.path)) >/dev/null 2>&1 &"]
        try process.run()
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileWriteNoPermissionError { return true }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EPERM) || nsError.code == Int(EACCES) { return true }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain,
           underlying.code == Int(EPERM) || underlying.code == Int(EACCES) {
            return true
        }
        return false
    }

    private static func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func message(for error: Error) -> String {
        if let error = error as? UpdateError, let description = error.errorDescription { return description }
        if (error as? URLError)?.code == .notConnectedToInternet { return "Sem internet agora. Tente de novo quando estiver conectado." }
        return error.localizedDescription
    }
}
