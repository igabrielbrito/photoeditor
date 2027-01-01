import Foundation
import PhotoEditorCore

/// O Lightroom instalado neste Mac, agora.
public struct LightroomState: Equatable, Sendable {
    public var isRunning: Bool
    /// Quando o que está aberto começou (o que o app gravou depois disso, ele ainda não leu).
    public var launchedAt: Date?

    public init(isRunning: Bool = false, launchedAt: Date? = nil) {
        self.isRunning = isRunning
        self.launchedAt = launchedAt
    }
}

/// O que o app pede ao macOS na tela: janelas, avisos, cartões e Lightroom.
/// Nos testes, é tudo de mentira.
@MainActor
public protocol MacServices: AnyObject {
    /// Traz a janela do app para a frente (e abre, se estiver fechada).
    func showWindow()
    func beep()
    /// "Reduzir movimento", nos Ajustes do macOS.
    var reducesMotion: Bool { get }
    /// Impede o Mac de dormir (e a tela de apagar) enquanto algo importante roda.
    func keepAwake(display: Bool, reason: String)
    func allowSleep()

    func askToNotify()
    func notify(title: String, body: String)

    /// Cartões de câmera conectados.
    func cards() -> [URL]
    func volumeName(_ volume: URL) -> String
    /// Pode demorar alguns segundos (o macOS termina de usar o cartão antes).
    func eject(_ volume: URL) async throws

    func lightroom() -> LightroomState
    /// Abre o Lightroom e, se pedir, mostra a pasta no Finder.
    func openLightroom(folder: URL, revealInFinder: Bool)
    /// Pede para o Lightroom fechar e espera. false = ele não fechou.
    func quitLightroom() async -> Bool
}

/// O que o trabalho em segundo plano pede ao Mac.
public struct MacTools: Sendable {
    /// Quem analisa as fotos.
    /// - Parameters:
    ///   - thumbnails: onde gravar as miniaturas (nil = não grava).
    ///   - measuresFocus: mede o foco nos olhos e no rosto.
    ///   - quick: pula a pose, o contorno das pessoas e a nota estética.
    ///   - measuresLight: mede a luz no RAW, para a edição (sem isso, a análise é bem mais rápida).
    public var analyzer: @Sendable (_ thumbnails: URL?, _ measuresFocus: Bool, _ quick: Bool, _ measuresLight: Bool) -> any PhotoAnalyzing
    public var cameraModel: @Sendable (URL) -> String?
    public var freeSpace: @Sendable (URL) -> Int64?
    /// A pasta está num cartão de câmera ou noutro disco removível: o app nunca grava nela.
    public var isOnCard: @Sendable (URL) -> Bool

    /// A pasta (ou a de cima, se ela ainda não existir) está no iCloud Drive?
    public var isInCloud: @Sendable (URL) -> Bool
    /// Fotos da lista que estão só na nuvem.
    public var onlyInCloud: @Sendable (_ folder: URL, _ files: [String]) -> [String]
    public var download: @Sendable (_ folder: URL, _ files: [String]) -> Void
    /// "Manter Baixado" do Finder.
    public var setPinned: @Sendable (URL, Bool) -> Void

    /// Guarda nessa pasta o que o app está fazendo agora (quando algo trava).
    public var captureHang: @Sendable (URL) -> Void
    /// Junta uma pasta num arquivo .zip.
    public var archive: @Sendable (_ folder: URL, _ file: URL) throws -> Void

    /// Lê uma foto exportada (nil = não abre).
    public var readExport: @Sendable (URL) -> ExportReading?
    /// O arquivo está só na nuvem (iCloud, Google Drive…)?
    public var isOnlyInCloud: @Sendable (URL) -> Bool
    /// Manda para o Lixo e diz onde o arquivo ficou (nil = o macOS não disse).
    public var trash: @Sendable (URL) throws -> URL?

    public init(
        analyzer: @escaping @Sendable (URL?, Bool, Bool, Bool) -> any PhotoAnalyzing,
        cameraModel: @escaping @Sendable (URL) -> String? = { _ in nil },
        freeSpace: @escaping @Sendable (URL) -> Int64? = { _ in nil },
        isOnCard: @escaping @Sendable (URL) -> Bool = { _ in false },
        isInCloud: @escaping @Sendable (URL) -> Bool = { _ in false },
        onlyInCloud: @escaping @Sendable (URL, [String]) -> [String] = { _, _ in [] },
        download: @escaping @Sendable (URL, [String]) -> Void = { _, _ in },
        setPinned: @escaping @Sendable (URL, Bool) -> Void = { _, _ in },
        captureHang: @escaping @Sendable (URL) -> Void = { _ in },
        archive: @escaping @Sendable (URL, URL) throws -> Void = { _, _ in },
        readExport: @escaping @Sendable (URL) -> ExportReading? = { _ in nil },
        isOnlyInCloud: @escaping @Sendable (URL) -> Bool = { _ in false },
        trash: @escaping @Sendable (URL) throws -> URL? = { _ in throw CocoaError(.featureUnsupported) }
    ) {
        self.analyzer = analyzer
        self.cameraModel = cameraModel
        self.freeSpace = freeSpace
        self.isOnCard = isOnCard
        self.isInCloud = isInCloud
        self.onlyInCloud = onlyInCloud
        self.download = download
        self.setPinned = setPinned
        self.captureHang = captureHang
        self.archive = archive
        self.readExport = readExport
        self.isOnlyInCloud = isOnlyInCloud
        self.trash = trash
    }
}

extension MacTools {
    /// Sem espaço no Mac, o macOS deixa até os XMP só no iCloud, e ler um deles
    /// espera o download. Pedidos todos de uma vez, eles chegam juntos.
    func bringSidecars(of photos: [String], in folder: URL) {
        guard isInCloud(folder) else { return }
        let missing = onlyInCloud(folder, photos.map { Sidecar.sidecarURL(for: folder.file($0)).lastPathComponent })
        if !missing.isEmpty { download(folder, missing) }
    }
}

/// Pastas e versão do app.
public struct AppPlace: Sendable {
    /// Perfis, eventos e cópias de segurança.
    public var support: URL
    /// Miniaturas (o macOS pode limpar).
    public var caches: URL
    public var name: String
    /// "0.11.0"
    public var version: String
    public var build: String
    /// Dados de exemplo, para capturas de tela.
    public var isDemo: Bool
    /// Onde o macOS guarda os relatórios de falha.
    public var crashReports: URL?
    /// Modelo do Mac ("MacBookPro18,3").
    public var machine = ""

    public init(support: URL, caches: URL, name: String = "PhotoEditor", version: String, build: String = "0", isDemo: Bool = false) {
        self.support = support
        self.caches = caches
        self.name = name
        self.version = version
        self.build = build
        self.isDemo = isDemo
    }

    /// Gravado nos XMP para identificar quem os escreveu.
    public var creatorTool: String { "PhotoEditor \(version)" }
    public var logs: URL { support.appendingPathComponent("Logs", isDirectory: true) }

    public func thumbnails(for event: UUID) -> URL {
        caches.appendingPathComponent("Thumbnails", isDirectory: true).appendingPathComponent(event.uuidString, isDirectory: true)
    }
}
