import Foundation

/// Quem analisa uma foto (no app, o Vision e o Core Image).
public protocol PhotoAnalyzing: Sendable {
    func analyze(_ url: URL, id: String) throws -> PhotoAnalysis
    /// Mede o foco dos olhos em resolução máxima (rajadas).
    func refineFocus(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis?
    /// Mede a luz no RAW de uma foto analisada sem ela (nil = não deu).
    func measureLight(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis?
    /// A conta de impressão digital que este Mac faz (ver `FeaturePrint`).
    var printRevision: Int { get }
    /// Só a impressão digital de uma imagem (miniatura ou original).
    func featurePrint(of image: URL) -> [Float]?
}

public extension PhotoAnalyzing {
    var printRevision: Int { FeaturePrint.revision }
    func featurePrint(of image: URL) -> [Float]? { nil }
    func measureLight(_ url: URL, analysis: PhotoAnalysis) -> PhotoAnalysis? { nil }
}

/// Quem é dono do evento. O trabalho em segundo plano nunca devolve o evento
/// inteiro: ele manda pedaços, e cada um é juntado ao evento como ele está
/// agora (com o que você decidiu enquanto isso).
public protocol JobHost: Sendable {
    /// O evento agora (nil = saiu da lista).
    func current() async -> ImportSession?
    /// Muda o evento.
    func change(_ change: @escaping @Sendable (inout ImportSession) -> Void) async
    /// Guarda no disco o que já foi feito.
    func saveProgress() async
    func show(_ progress: JobProgress) async
    func show(_ event: PipelineEvent) async
    /// As fotos que você editou no Lightroom e que estas contas mudariam de
    /// lado sem você pedir: elas ficam como estão.
    func editsStaying(with decided: [SessionPhoto]) async -> Set<String>
    /// Grava os XMP do evento (na mesma fila das outras gravações).
    func writeSidecars(onProgress: @escaping @Sendable (Int) -> Void) async -> SidecarBatch.Report
}

/// O que o trabalho pede ao Mac (nos testes, tudo é de mentira).
public struct JobEnvironment: Sendable {
    /// Copia um arquivo e confere a cópia.
    public var copy: @Sendable (_ from: URL, _ to: URL) throws -> Void
    /// Espaço livre no disco dessa pasta.
    public var freeSpace: @Sendable (URL) -> Int64?
    /// Modelo da câmera que fez a foto (para separar nomes iguais).
    public var cameraModel: @Sendable (URL) -> String?
    /// Fotos da lista que estão só no iCloud.
    public var onlyInCloud: @Sendable (_ folder: URL, _ ids: [String]) -> [String]
    /// Pede o download dessas fotos.
    public var download: @Sendable (_ folder: URL, _ ids: [String]) -> Void
    /// Anota no registro do app (sem nomes de eventos nem de pessoas).
    public var log: @Sendable (String) -> Void
    /// Quando uma foto trava: guarda o que o app estava fazendo.
    public var captureHang: @Sendable () -> Void
    /// Limite para analisar uma foto que já está no Mac, e uma que ainda vem do iCloud.
    public var photoTimeout: TimeInterval
    public var cloudTimeout: TimeInterval
    /// Travas seguidas até parar e avisar.
    public var hangLimit: Int
    /// De quantas em quantas fotos o que já foi feito é guardado.
    public var checkpoint: Int

    public init(
        copy: @escaping @Sendable (URL, URL) throws -> Void = { try FileCopier.copyVerified(from: $0, to: $1) },
        freeSpace: @escaping @Sendable (URL) -> Int64? = { _ in nil },
        cameraModel: @escaping @Sendable (URL) -> String? = { _ in nil },
        onlyInCloud: @escaping @Sendable (URL, [String]) -> [String] = { _, _ in [] },
        download: @escaping @Sendable (URL, [String]) -> Void = { _, _ in },
        log: @escaping @Sendable (String) -> Void = { _ in },
        captureHang: @escaping @Sendable () -> Void = {},
        photoTimeout: TimeInterval = 60,
        cloudTimeout: TimeInterval = 300,
        hangLimit: Int = 3,
        checkpoint: Int = 50
    ) {
        self.copy = copy
        self.freeSpace = freeSpace
        self.cameraModel = cameraModel
        self.onlyInCloud = onlyInCloud
        self.download = download
        self.log = log
        self.captureHang = captureHang
        self.photoTimeout = photoTimeout
        self.cloudTimeout = cloudTimeout
        self.hangLimit = hangLimit
        self.checkpoint = checkpoint
    }
}

/// Por que o trabalho parou.
public enum JobError: LocalizedError, Equatable, Sendable {
    case noPhotos
    /// O Mac não tem espaço: faltam estes bytes. Nada foi copiado.
    case noSpace(missing: Int64)
    /// A cópia parou no meio, e nada mais vai copiar (disco cheio...).
    case copyStopped(reason: String, copied: Int, missing: Int)
    /// Várias fotos seguidas travaram.
    case hanging
    /// O evento foi tirado da lista.
    case eventGone

    public var errorDescription: String? {
        switch self {
        case .noPhotos: return tr("Nenhuma foto nova encontrada")
        case let .noSpace(missing): return tr("Faltam \(Self.gigabytes(missing)) de espaço no Mac para copiar estas fotos.")
        case let .copyStopped(reason, _, _): return reason
        case .hanging: return tr("O macOS parou de responder durante a análise.")
        case .eventGone: return tr("O evento foi removido da lista.")
        }
    }

    /// "3,2 GB", arredondando para cima (é o que falta liberar).
    private static func gigabytes(_ bytes: Int64) -> String {
        let tenths = Int((Double(max(bytes, 0)) / 1e8).rounded(.up))
        return tenths % 10 == 0 ? "\(tenths / 10) GB" : "\(tenths / 10)\(AppLanguage.current.decimalMark)\(tenths % 10) GB"
    }
}
