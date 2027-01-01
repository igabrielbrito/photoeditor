import Foundation
import Observation
import PhotoEditorCore

/// Preferências do app (guardadas no UserDefaults deste canal).
@Observable
@MainActor
public final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults

    /// Pasta onde as pastas de evento são criadas.
    public var destinationRootPath: String {
        didSet { defaults.set(destinationRootPath, forKey: "destinationRootPath") }
    }

    /// Pasta (normalmente no Google Drive) onde criar a pasta de exportação.
    public var exportRootPath: String? {
        didSet { defaults.set(exportRootPath, forKey: "exportRootPath") }
    }

    /// A pasta de exportação que o app confere.
    public var exportCheckPath: String? {
        didSet { defaults.set(exportCheckPath, forKey: "exportCheckPath") }
    }

    public var createExportFolder: Bool {
        didSet { defaults.set(createExportFolder, forKey: "createExportFolder") }
    }

    /// Mostra a janela do app quando um cartão é conectado.
    public var showWindowOnCard: Bool {
        didSet { defaults.set(showWindowOnCard, forKey: "showWindowOnCard") }
    }

    /// Solta o cartão assim que a cópia estiver conferida.
    public var ejectAfterImport: Bool {
        didSet { defaults.set(ejectAfterImport, forKey: "ejectAfterImport") }
    }

    public var lastProfileID: String? {
        didSet { defaults.set(lastProfileID, forKey: "lastProfileID") }
    }

    /// Animação durante a análise.
    public var analysisAnimation: AnalysisAnimation {
        didSet { defaults.set(analysisAnimation.rawValue, forKey: "analysisAnimation") }
    }

    /// Velocidade da análise (quantos núcleos usar).
    public var analysisSpeed: AnalysisSpeed {
        didSet { defaults.set(analysisSpeed.rawValue, forKey: "analysisSpeed") }
    }

    /// Na tomada, mantém a tela acesa enquanto a análise roda.
    public var keepDisplayAwake: Bool {
        didSet { defaults.set(keepDisplayAwake, forKey: "keepDisplayAwake") }
    }

    /// Procura versões novas sozinho (quando há internet). Desligado por
    /// padrão: o app não acessa a internet sem você pedir.
    public var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: "checkForUpdates") }
    }

    /// Os eventos novos começam com a análise rápida (dá para mudar em cada um).
    public var quickAnalysis: Bool {
        didSet { defaults.set(quickAnalysis, forKey: "lastQuickAnalysis") }
    }

    /// A última importação foi para escolher primeiro e editar depois?
    public var choosesFirst: Bool {
        didSet { defaults.set(choosesFirst, forKey: "choosesFirst") }
    }
    /// O tipo do último evento novo.
    public var eventKind: String {
        didSet { defaults.set(eventKind, forKey: "eventKind") }
    }
    /// Manter as fotos baixadas quando a pasta está no iCloud.
    public var keepDownloaded: Bool {
        didSet { defaults.set(keepDownloaded, forKey: "keepDownloaded") }
    }

    /// O ícone na barra de menus do macOS.
    public var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: "showMenuBarIcon") }
    }

    /// Os passos da primeira vez já foram vistos (ou não fazem falta).
    public var finishedSetup: Bool {
        didSet { defaults.set(finishedSetup, forKey: "finishedSetup") }
    }

    /// Quanto a mão precisa andar para decidir uma foto na revisão.
    public var gestureSensitivity: GestureSensitivity {
        didSet { defaults.set(gestureSensitivity.rawValue, forKey: "gestureSensitivity") }
    }

    /// Decidir na revisão só movendo o ponteiro, sem clicar.
    public var decidesWithPointer: Bool {
        didSet { defaults.set(decidesWithPointer, forKey: "reviewMouseGestures") }
    }

    /// A linha do tempo em cima das fotos do evento.
    public var showsTimeline: Bool {
        didSet { defaults.set(showsTimeline, forKey: "showsTimeline") }
    }

    /// Quem fotografa com cada câmera, com o último nome que você deu.
    public var photographers: [String: String] {
        didSet { defaults.set(photographers, forKey: "photographers") }
    }

    /// - Parameter defaults: onde guardar (os testes usam um separado).
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        analysisAnimation = defaults.string(forKey: "analysisAnimation").flatMap(AnalysisAnimation.init(rawValue:)) ?? .full
        analysisSpeed = defaults.string(forKey: "analysisSpeed").flatMap(AnalysisSpeed.init(rawValue:)) ?? .automatic
        keepDisplayAwake = defaults.object(forKey: "keepDisplayAwake") as? Bool ?? true
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? false
        destinationRootPath = defaults.string(forKey: "destinationRootPath") ?? Self.defaultDestination
        exportRootPath = defaults.string(forKey: "exportRootPath")
        exportCheckPath = defaults.string(forKey: "exportCheckPath")
        createExportFolder = defaults.object(forKey: "createExportFolder") as? Bool ?? false
        showWindowOnCard = defaults.object(forKey: "showWindowOnCard") as? Bool ?? true
        ejectAfterImport = defaults.object(forKey: "ejectAfterImport") as? Bool ?? false
        lastProfileID = defaults.string(forKey: "lastProfileID")
        quickAnalysis = defaults.bool(forKey: "lastQuickAnalysis")
        choosesFirst = defaults.bool(forKey: "choosesFirst")
        eventKind = defaults.string(forKey: "eventKind") ?? ""
        keepDownloaded = defaults.object(forKey: "keepDownloaded") as? Bool ?? true
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
        finishedSetup = defaults.bool(forKey: "finishedSetup")
        gestureSensitivity = (defaults.object(forKey: "gestureSensitivity") as? Int).flatMap(GestureSensitivity.init(rawValue:)) ?? .balanced
        decidesWithPointer = defaults.object(forKey: "reviewMouseGestures") as? Bool ?? true
        showsTimeline = defaults.object(forKey: "showsTimeline") as? Bool ?? true
        photographers = defaults.dictionary(forKey: "photographers") as? [String: String] ?? [:]
    }

    /// Copia as preferências de outro canal que ainda não foram escolhidas aqui.
    public nonisolated static func adopt(_ values: [String: Any], into defaults: UserDefaults) {
        // Quando procurou versões e onde o app está são de cada um; as do macOS
        // (posição das janelas, idioma), também.
        let own: Set<String> = ["lastUpdateCheck", "declinedMoveFrom", "keptAppCopies"]
        for (key, value) in values where !own.contains(key) && defaults.object(forKey: key) == nil {
            guard let first = key.first, first.isLowercase, !key.contains(".") else { continue }
            defaults.set(value, forKey: key)
        }
    }

    /// Imagens/PhotoEditor: fora do iCloud (a Mesa e os Documentos podem
    /// estar sincronizados, e aí o macOS tira as fotos do Mac).
    public static var defaultDestination: String {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first?.path
            ?? NSHomeDirectory() + "/Pictures"
        return pictures + "/PhotoEditor"
    }

    public var destinationRoot: URL { URL(fileURLWithPath: destinationRootPath, isDirectory: true) }
    public var exportCheckFolder: URL? { exportCheckPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    public var exportRoot: URL? { exportRootPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
}

/// Animação mostrada enquanto o app analisa as fotos.
public enum AnalysisAnimation: String, CaseIterable, Identifiable, Sendable {
    /// Com brilho HDR nas telas que suportam (XDR/mini-LED).
    case full
    /// A mesma animação, sem o brilho extra.
    case simple
    /// Só o progresso.
    case off

    public var id: String { rawValue }
}

/// Quantos núcleos a análise usa.
public enum AnalysisSpeed: String, CaseIterable, Identifiable, Sendable {
    /// Máxima na tomada, equilibrada na bateria, econômica no Modo de Pouca Energia.
    case automatic
    case maximum
    /// Poucos núcleos e prioridade baixa: não esquenta nem liga a ventoinha.
    case economic

    public var id: String { rawValue }
}
