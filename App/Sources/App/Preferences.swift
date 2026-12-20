import Combine
import Foundation
import PhotoEditorCore

/// Preferências do app (guardadas no UserDefaults deste canal).
final class Preferences: ObservableObject {
    private let defaults = UserDefaults.standard

    /// Pasta onde as pastas de evento são criadas.
    @Published var destinationRootPath: String {
        didSet { defaults.set(destinationRootPath, forKey: "destinationRootPath") }
    }

    /// Pasta (normalmente no Google Drive) onde criar a pasta de exportação.
    @Published var exportRootPath: String? {
        didSet { defaults.set(exportRootPath, forKey: "exportRootPath") }
    }

    @Published var createExportFolder: Bool {
        didSet { defaults.set(createExportFolder, forKey: "createExportFolder") }
    }

    /// Mostra a janela do app quando um cartão é conectado.
    @Published var showWindowOnCard: Bool {
        didSet { defaults.set(showWindowOnCard, forKey: "showWindowOnCard") }
    }

    @Published var ejectAfterImport: Bool {
        didSet { defaults.set(ejectAfterImport, forKey: "ejectAfterImport") }
    }

    @Published var lastProfileID: String? {
        didSet { defaults.set(lastProfileID, forKey: "lastProfileID") }
    }

    /// Escolhas da última importação, para o assistente já vir preenchido.
    @Published var lastCull: Bool {
        didSet { defaults.set(lastCull, forKey: "lastCull") }
    }

    @Published var lastEdit: Bool {
        didSet { defaults.set(lastEdit, forKey: "lastEdit") }
    }

    /// Animação durante a análise.
    @Published var analysisAnimation: AnalysisAnimation {
        didSet { defaults.set(analysisAnimation.rawValue, forKey: "analysisAnimation") }
    }

    /// Velocidade da análise (quantos núcleos usar).
    @Published var analysisSpeed: AnalysisSpeed {
        didSet { defaults.set(analysisSpeed.rawValue, forKey: "analysisSpeed") }
    }

    /// Na tomada, mantém a tela acesa enquanto a análise roda.
    @Published var keepDisplayAwake: Bool {
        didSet { defaults.set(keepDisplayAwake, forKey: "keepDisplayAwake") }
    }

    /// Procura versões novas sozinho (uma vez por dia, quando há internet).
    /// Desligado por padrão: o app não acessa a internet sem você pedir.
    @Published var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: "checkForUpdates") }
    }

    init() {
        let defaults = UserDefaults.standard
        analysisAnimation = defaults.string(forKey: "analysisAnimation").flatMap(AnalysisAnimation.init(rawValue:)) ?? .full
        analysisSpeed = defaults.string(forKey: "analysisSpeed").flatMap(AnalysisSpeed.init(rawValue:)) ?? .automatic
        keepDisplayAwake = defaults.object(forKey: "keepDisplayAwake") as? Bool ?? true
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? false
        destinationRootPath = defaults.string(forKey: "destinationRootPath") ?? Self.defaultDestination
        exportRootPath = defaults.string(forKey: "exportRootPath")
        createExportFolder = defaults.object(forKey: "createExportFolder") as? Bool ?? false
        showWindowOnCard = defaults.object(forKey: "showWindowOnCard") as? Bool ?? true
        ejectAfterImport = defaults.object(forKey: "ejectAfterImport") as? Bool ?? false
        lastProfileID = defaults.string(forKey: "lastProfileID")
        lastCull = defaults.object(forKey: "lastCull") as? Bool ?? true
        lastEdit = defaults.object(forKey: "lastEdit") as? Bool ?? true
        lastIntensity = defaults.string(forKey: "lastIntensity").flatMap(StyleIntensity.init(rawValue:)) ?? .full
        lastQuickAnalysis = defaults.bool(forKey: "lastQuickAnalysis")
        lastAllowMonochrome = defaults.object(forKey: "lastAllowMonochrome") as? Bool ?? true
        keepDownloaded = defaults.object(forKey: "keepDownloaded") as? Bool ?? true
    }

    /// Imagens/PhotoEditor: fora do iCloud (a Mesa e os Documentos podem
    /// estar sincronizados, e aí o macOS tira as fotos do Mac).
    static var defaultDestination: String {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Pictures"
        return pictures + "/PhotoEditor"
    }

    /// Intensidade da edição na última importação.
    @Published var lastIntensity: StyleIntensity {
        didSet { defaults.set(lastIntensity.rawValue, forKey: "lastIntensity") }
    }

    /// Última escolha entre análise completa e rápida.
    @Published var lastQuickAnalysis: Bool {
        didSet { defaults.set(lastQuickAnalysis, forKey: "lastQuickAnalysis") }
    }

    /// Última escolha de deixar (ou não) fotos em preto e branco.
    @Published var lastAllowMonochrome: Bool {
        didSet { defaults.set(lastAllowMonochrome, forKey: "lastAllowMonochrome") }
    }

    /// Manter as fotos baixadas quando a pasta está no iCloud.
    @Published var keepDownloaded: Bool {
        didSet { defaults.set(keepDownloaded, forKey: "keepDownloaded") }
    }

    var destinationRoot: URL { URL(fileURLWithPath: destinationRootPath, isDirectory: true) }
    var exportRoot: URL? { exportRootPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
}

/// Animação mostrada enquanto o app analisa as fotos.
enum AnalysisAnimation: String, CaseIterable, Identifiable {
    /// Com brilho HDR nas telas que suportam (XDR/mini-LED).
    case full
    /// A mesma animação, sem o brilho extra.
    case simple
    /// Só o progresso.
    case off

    var id: String { rawValue }
}

/// Quantos núcleos a análise usa.
enum AnalysisSpeed: String, CaseIterable, Identifiable {
    /// Máxima na tomada, equilibrada na bateria, econômica no Modo de Pouca Energia.
    case automatic
    case maximum
    /// Poucos núcleos e prioridade baixa: não esquenta nem liga a ventoinha.
    case economic

    var id: String { rawValue }
}
