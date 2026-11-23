import Foundation

/// Informações do build: versão, canal (dev/produção) e pastas do app.
///
/// Os builds de desenvolvimento ("PhotoEditor Dev") têm outro identificador
/// e outra pasta de dados, então podem ser instalados lado a lado com a
/// versão de produção sem misturar perfis, sessões ou configurações.
enum AppInfo {
    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "io.github.igabrielbrito.photoeditor.dev"
    }

    static var displayName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "PhotoEditor"
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    /// "dev" ou "production".
    static var channel: String {
        Bundle.main.object(forInfoDictionaryKey: "PEChannel") as? String ?? "dev"
    }

    static var isDevelopmentBuild: Bool { channel != "production" }

    static var versionDescription: String {
        isDevelopmentBuild ? "\(version) (build \(build)) · Dev" : "\(version) (build \(build))"
    }

    /// Gravado nos sidecars para identificar quem os escreveu.
    static var creatorTool: String { "PhotoEditor \(version)" }

    // MARK: - Modo demonstração (capturas de tela e testes de interface)

    /// `--demo`: dados de exemplo numa pasta separada, sem tocar nos dados reais.
    static let isDemo = ProcessInfo.processInfo.arguments.contains("--demo")

    /// Valor de um argumento de linha de comando (`--screen session` → "session").
    static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static var dataFolderName: String { isDemo ? bundleIdentifier + ".demo" : bundleIdentifier }

    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let url = base.appendingPathComponent(dataFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var cachesDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let url = base.appendingPathComponent(dataFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var profilesDirectory: URL { supportDirectory.appendingPathComponent("Profiles", isDirectory: true) }
    static var sessionsDirectory: URL { supportDirectory.appendingPathComponent("Sessions", isDirectory: true) }
    static var ledgerURL: URL { supportDirectory.appendingPathComponent("import-ledger.json") }

    static func thumbnailsDirectory(for sessionID: UUID) -> URL {
        cachesDirectory.appendingPathComponent("Thumbnails", isDirectory: true)
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)
    }
}
