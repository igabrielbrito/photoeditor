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
        case needsToken
        case badToken
        case tokenNoAccess
        case noFile
        case invalidApp
        case translocated
        case readOnlyLocation
        case blocked
        case unzip

        var errorDescription: String? {
            switch self {
            case .server: return "Não foi possível falar com o GitHub agora."
            case .needsToken: return "O GitHub não entregou a versão nova (o repositório do app pode ter voltado a ser privado). Baixe pela página de downloads ou cole um token de leitura em Ajustes › Geral › Atualizações."
            case .badToken: return "O GitHub não aceitou o token salvo: ele está errado ou venceu. Crie outro e cole em Ajustes › Geral › Atualizações."
            case .tokenNoAccess: return "O token funciona, mas não enxerga o repositório do app. Ao criar o token, em \"Repository access\" escolha \"Only select repositories\" › photoeditor, e em \"Repository permissions\" deixe \"Contents\" como \"Read-only\"."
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
    /// Por que a última tentativa falhou (decide os botões da janela).
    var failure: UpdateError?
    /// Token do GitHub (só leitura). O repositório é público, então não
    /// precisa; fica para o caso de ele voltar a ser privado.
    private(set) var token: String? = Updater.loadToken()
    /// Grava o que estiver pendente antes de o app fechar para a troca.
    @ObservationIgnored var prepareForQuit: (() -> Void)?

    static let repository = "igabrielbrito/photoeditor"

    /// Página das versões no GitHub (para baixar pelo navegador).
    var downloadsPage: URL {
        AppInfo.isDevelopmentBuild
            ? URL(string: "https://github.com/\(Self.repository)/releases/tag/dev")!
            : URL(string: "https://github.com/\(Self.repository)/releases/latest")!
    }

    /// Página do GitHub para criar um token "fine-grained".
    static let newTokenPage = URL(string: "https://github.com/settings/personal-access-tokens/new")!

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

    private func fetchFeed(token: String?) async throws -> (Data, Int) {
        var request = URLRequest(url: feedURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("PhotoEditor-Updater", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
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
        failure = nil
        state = .checking
        if userInitiated { isPresented = true }
        do {
            var (data, status) = try await fetchFeed(token: token)
            // O repositório é público: um token vencido não pode impedir a atualização.
            if status == 401, token != nil { (data, status) = try await fetchFeed(token: nil) }
            // Repositório privado responde 404 a quem não tem acesso.
            if status == 401 || status == 403 || status == 404 {
                if token == nil { throw UpdateError.needsToken }
                throw status == 401 ? UpdateError.badToken : UpdateError.tokenNoAccess
            }
            guard status == 200 else { throw UpdateError.server }
            UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
            guard let release = UpdateCatalog.release(fromGitHubJSON: data, appName: assetPrefix) else { throw UpdateError.noFile }
            if UpdateCatalog.isNewer(version: release.version, build: release.build, than: AppInfo.version, currentBuild: Int(AppInfo.build) ?? 0) {
                state = .available(release)
                isPresented = true
            } else {
                state = .upToDate
            }
        } catch {
            // Procura automática (sem internet, sem token): fica quieto.
            guard userInitiated else {
                state = .idle
                return
            }
            failure = error as? UpdateError
            state = .failed(Self.message(for: error))
        }
    }

    /// Baixa, confere, troca o app no lugar e abre de novo.
    ///
    /// A troca acontece com o app ainda aberto: se o macOS não deixar, o erro
    /// aparece aqui e a versão atual continua funcionando.
    /// - Parameter localFile: arquivo já baixado (o CI usa para testar a troca).
    func install(_ release: AppRelease, localFile: URL? = nil) async {
        failure = nil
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
                let onProgress: @Sendable (Double) -> Void = { fraction in
                    Task { @MainActor in
                        guard case .downloading = self.state else { return }
                        self.state = .downloading(release, fraction)
                    }
                }
                do {
                    // Repositório público: o link direto basta.
                    try await Self.download(publicRequest(for: release), to: zip, expectedSize: release.size, progress: onProgress)
                } catch UpdateError.needsToken {
                    // Se o repositório voltar a ser privado, baixa pela API com o token.
                    guard let request = tokenRequest(for: release) else { throw UpdateError.needsToken }
                    try await Self.download(request, to: zip, expectedSize: release.size, progress: onProgress)
                }
            }
            state = .installing(release)
            let newApp = try await Self.unzip(zip, into: folder)
            try Self.verify(newApp)
            let backup = try Self.replace(current, with: newApp)
            replaced = true
            try Self.relaunch(current, removing: [backup, folder])
            await quitForRelaunch()
        } catch {
            if replaced {
                state = .failed("A versão nova já está instalada. Feche o app e abra de novo para usar.")
                return
            }
            failure = error as? UpdateError
            state = .failed(Self.message(for: error))
        }
    }

    /// Fecha o app para a versão nova abrir. Com uma folha aberta (como esta
    /// janela de atualização), o macOS recusa o pedido de fechar; então a folha
    /// fecha antes. Se mesmo assim o app continuar aberto, ele sai direto (o
    /// que estava pendente já foi gravado).
    private func quitForRelaunch() async {
        prepareForQuit?()
        isPresented = false
        try? await Task.sleep(for: .milliseconds(500))
        for window in NSApp.windows {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
        }
        NSApp.terminate(nil)
        try? await Task.sleep(for: .seconds(4))
        exit(0)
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

    /// Modo demonstração: a janela com uma versão nova de exemplo.
    func showDemo() {
        let url = URL(string: "https://example.com/PhotoEditor-Dev-0.4.1-build30-sdk27.zip")!
        state = .available(AppRelease(version: "0.4.1", build: 30, assetName: url.lastPathComponent, downloadURL: url))
        isPresented = true
    }

    // MARK: - Token

    /// Guarda o token num arquivo só seu, na pasta de dados do app. (As Chaves
    /// do macOS pediriam a senha a cada versão nova, porque o app não é
    /// assinado por um desenvolvedor registrado.)
    func saveToken(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let url = Self.tokenURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: Data(trimmed.utf8), attributes: [.posixPermissions: 0o600])
        token = trimmed
        if failure == .needsToken || failure == .badToken || failure == .tokenNoAccess {
            failure = nil
            state = .idle
        }
    }

    /// Confere o token salvo direto no GitHub e diz o que está errado, se algo estiver.
    func testToken() async -> (ok: Bool, message: String) {
        guard let token else { return (false, "Nenhum token salvo.") }
        var request = URLRequest(url: feedURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("PhotoEditor-Updater", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200:
                guard let release = UpdateCatalog.release(fromGitHubJSON: data, appName: assetPrefix) else {
                    return (true, "Token certo. A versão publicada ainda não tem o arquivo do app.")
                }
                return (true, "Token certo. Última versão publicada: \(release.version) (build \(release.build)).")
            case 401: return (false, UpdateError.badToken.errorDescription ?? "")
            case 403, 404: return (false, UpdateError.tokenNoAccess.errorDescription ?? "")
            case let status: return (false, "O GitHub respondeu com erro \(status). Tente de novo daqui a pouco.")
            }
        } catch {
            return (false, Self.message(for: error))
        }
    }

    func removeToken() {
        try? FileManager.default.removeItem(at: Self.tokenURL)
        token = nil
    }

    nonisolated private static var tokenURL: URL {
        AppInfo.supportDirectory.appendingPathComponent("github-token")
    }

    nonisolated private static func loadToken() -> String? {
        guard let data = try? Data(contentsOf: tokenURL), let text = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Pelo link público da versão.
    private func publicRequest(for release: AppRelease) -> URLRequest {
        var request = URLRequest(url: release.downloadURL)
        request.setValue("PhotoEditor-Updater", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Pela API, com o token (funciona em repositório privado).
    private func tokenRequest(for release: AppRelease) -> URLRequest? {
        guard let token, let apiURL = release.apiURL else { return nil }
        var request = URLRequest(url: apiURL)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("PhotoEditor-Updater", forHTTPHeaderField: "User-Agent")
        return request
    }

    func openDownloadsPage() {
        NSWorkspace.shared.open(downloadsPage)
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
    nonisolated private static func download(_ request: URLRequest, to destination: URL, expectedSize: Int?, progress: @escaping @Sendable (Double) -> Void) async throws {
        let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: RedirectWithoutToken())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 || status == 404 {
            if request.value(forHTTPHeaderField: "Authorization") == nil { throw UpdateError.needsToken }
            throw status == 401 ? UpdateError.badToken : UpdateError.tokenNoAccess
        }
        guard status == 200 else { throw UpdateError.server }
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

/// O GitHub manda o download para outro servidor; o token não vai junto.
private final class RedirectWithoutToken: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        var request = request
        if request.url?.host != task.originalRequest?.url?.host {
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return request
    }
}
