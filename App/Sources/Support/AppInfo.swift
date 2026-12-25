import AppKit
import PhotoEditorCore
import PhotoEditorModel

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

    /// Os idiomas do Mac, do preferido para o último, sem a escolha feita só para este app.
    static var macLanguages: [String] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? Locale.preferredLanguages
    }

    // MARK: - Modo demonstração (capturas de tela e testes de interface)

    // Os comandos de teste só existem no canal Dev (`DEMO` em project.yml).
    #if DEMO
    /// `--demo`: dados de exemplo numa pasta separada, sem tocar nos dados reais.
    static let isDemo = ProcessInfo.processInfo.arguments.contains("--demo")

    /// Valor de um argumento de linha de comando (`--screen session` → "session").
    static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// `--import-test <pasta>`: os dados ficam todos nessa pasta, longe dos seus.
    static let testFolder = argument("--import-test").map { URL(fileURLWithPath: $0, isDirectory: true) }
    #else
    static let isDemo = false
    static func argument(_ name: String) -> String? { nil }
    static let testFolder: URL? = nil
    #endif

    // MARK: - Pastas

    private static func folder(in directory: FileManager.SearchPathDirectory, fallback: String) -> URL {
        let base = testFolder?.appendingPathComponent(fallback, isDirectory: true)
            ?? FileManager.default.urls(for: directory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(fallback, isDirectory: true)
        let url = base.appendingPathComponent(isDemo ? bundleIdentifier + ".demo" : bundleIdentifier, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Pastas, versão e modelo do Mac, como o app precisa.
    static let place: AppPlace = {
        var place = AppPlace(
            support: folder(in: .applicationSupportDirectory, fallback: "Library/Application Support"),
            caches: folder(in: .cachesDirectory, fallback: "Library/Caches"),
            name: displayName,
            version: version,
            build: build,
            isDemo: isDemo
        )
        place.crashReports = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        place.machine = machine
        return place
    }()

    /// Preferências do app.
    static let defaults: UserDefaults = {
        guard !isDemo else { return UserDefaults(suiteName: bundleIdentifier + ".demo") ?? .standard }
        guard testFolder == nil else { return UserDefaults(suiteName: bundleIdentifier + ".teste") ?? .standard }
        if handover != nil {
            Preferences.adopt(UserDefaults.standard.persistentDomain(forName: developmentIdentifier) ?? [:], into: .standard)
        }
        return .standard
    }()

    // MARK: - Do Dev para a versão final

    /// Para o macOS, o Dev e a versão final são dois apps, cada um com a sua pasta.
    private static var developmentIdentifier: String { bundleIdentifier + ".dev" }

    /// Os dados do Dev, quando a versão final abre pela primeira vez.
    static let handover: DataHandover? = {
        guard !isDevelopmentBuild, !isDemo else { return nil }
        func development(_ folder: URL) -> URL {
            folder.deletingLastPathComponent().appendingPathComponent(developmentIdentifier, isDirectory: true)
        }
        let handover = DataHandover(
            from: DataHandover.Folders(support: development(place.support), caches: development(place.caches)),
            to: DataHandover.Folders(support: place.support, caches: place.caches)
        )
        return handover.isNeeded ? handover : nil
    }()

    static var isDevelopmentAppOpen: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: developmentIdentifier).isEmpty
    }

    /// Modelo do Mac ("MacBookPro18,3").
    private static var machine: String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var name = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &name, &size, nil, 0) == 0 else { return "" }
        return String(cString: name)
    }
}
