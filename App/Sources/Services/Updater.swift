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
        case readOnlyLocation
        case unzip

        var errorDescription: String? {
            switch self {
            case .server: return "Não foi possível falar com o GitHub agora."
            case .noFile: return "A versão publicada não tem o arquivo do app."
            case .invalidApp: return "O arquivo baixado não é este app."
            case .readOnlyLocation: return "O app está numa pasta que não pode ser alterada. Mova o PhotoEditor para a pasta Aplicativos e tente de novo."
            case .unzip: return "Não foi possível abrir o arquivo baixado."
            }
        }
    }

    var state: State = .idle
    /// Mostra a janela de atualização.
    var isPresented = false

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

    /// Procura em segundo plano, no máximo uma vez a cada ~20 horas.
    func checkIfDue() {
        guard !AppInfo.isDemo else { return }
        let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 20 * 3600 else { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        switch state {
        case .downloading, .installing, .checking: return
        default: break
        }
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

    /// Baixa, confere, troca o app e abre de novo.
    func install(_ release: AppRelease) async {
        state = .downloading(release, 0)
        do {
            let current = Bundle.main.bundleURL
            let parent = current.deletingLastPathComponent()
            guard !current.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: parent.path) else {
                throw UpdateError.readOnlyLocation
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoEditorUpdate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let zip = folder.appendingPathComponent(release.assetName)
            try await download(release, to: zip)
            state = .installing(release)
            let newApp = try await Self.unzip(zip, into: folder)
            try Self.verify(newApp)
            try Self.relaunch(replacing: current, with: newApp)
            NSApp.terminate(nil)
        } catch {
            state = .failed(Self.message(for: error))
        }
    }

    private func download(_ release: AppRelease, to destination: URL) async throws {
        var request = URLRequest(url: release.downloadURL)
        request.setValue("PhotoEditor-Updater", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.server }
        let expected = response.expectedContentLength > 0 ? Double(response.expectedContentLength) : Double(release.size ?? 0)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        var buffer = Data()
        buffer.reserveCapacity(1 << 16)
        var received = 0.0
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 1 << 16 {
                try handle.write(contentsOf: buffer)
                received += Double(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expected > 0 { state = .downloading(release, min(received / expected, 1)) }
            }
        }
        if !buffer.isEmpty { try handle.write(contentsOf: buffer) }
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

    /// Um script pequeno espera este app fechar, troca o app e abre de novo.
    private static func relaunch(replacing current: URL, with newApp: URL) throws {
        let backup = current.deletingLastPathComponent().appendingPathComponent(".\(current.lastPathComponent).antigo")
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        #!/bin/sh
        while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done
        /bin/rm -rf \(quote(backup.path))
        /bin/mv \(quote(current.path)) \(quote(backup.path)) || exit 1
        if /bin/mv \(quote(newApp.path)) \(quote(current.path)); then
          /bin/rm -rf \(quote(backup.path))
        else
          /bin/mv \(quote(backup.path)) \(quote(current.path))
        fi
        /usr/bin/xattr -dr com.apple.quarantine \(quote(current.path)) 2>/dev/null
        /usr/bin/open \(quote(current.path))
        """
        let scriptURL = newApp.deletingLastPathComponent().appendingPathComponent("instalar.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/usr/bin/nohup /bin/sh \(quote(scriptURL.path)) >/dev/null 2>&1 &"]
        try process.run()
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
