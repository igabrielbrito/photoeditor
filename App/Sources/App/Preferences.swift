import Combine
import Foundation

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
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Desktop"
        destinationRootPath = defaults.string(forKey: "destinationRootPath") ?? desktop
        exportRootPath = defaults.string(forKey: "exportRootPath")
        createExportFolder = defaults.object(forKey: "createExportFolder") as? Bool ?? false
        showWindowOnCard = defaults.object(forKey: "showWindowOnCard") as? Bool ?? true
        ejectAfterImport = defaults.object(forKey: "ejectAfterImport") as? Bool ?? false
        lastProfileID = defaults.string(forKey: "lastProfileID")
        lastCull = defaults.object(forKey: "lastCull") as? Bool ?? true
        lastEdit = defaults.object(forKey: "lastEdit") as? Bool ?? true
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
