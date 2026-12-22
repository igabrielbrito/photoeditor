import Foundation

/// Quantas fotos de uma câmera há num evento (ou num perfil).
public struct CameraCount: Identifiable, Codable, Equatable, Sendable {
    public var identity: CameraIdentity
    public var count: Int

    public init(identity: CameraIdentity, count: Int) {
        self.identity = identity
        self.count = count
    }

    public var id: String { identity.primaryKey ?? "?" }

    /// Soma as contagens da mesma câmera, da que tem mais fotos para a que tem menos.
    public static func merged(_ lists: [[CameraCount]]) -> [CameraCount] {
        var totals: [String: CameraCount] = [:]
        for item in lists.joined() {
            guard item.identity.isKnown else { continue }
            totals[item.id, default: CameraCount(identity: item.identity, count: 0)].count += item.count
        }
        return totals.values.sorted { ($1.count, $0.id) < ($0.count, $1.id) }
    }
}

/// Contagens de um evento, guardadas junto com ele: a lista de eventos e a
/// barra lateral não precisam ler as fotos, e as telas não contam tudo de novo
/// a cada movimento do mouse.
public struct EventSummary: Equatable, Sendable {
    public var photos = 0
    public var analyzed = 0
    public var kept = 0
    public var rejected = 0
    /// Já revisadas por você (uma a uma ou em bloco).
    public var reviewed = 0
    /// Ainda falta analisar.
    public var waiting = 0
    /// Não deu para analisar.
    public var failed = 0
    /// Analisadas por uma versão antiga do app.
    public var outdated = 0
    /// Fotos com cada motivo (rejeitadas e sinalizadas).
    public var reasons: [String: Int] = [:]
    /// Com outra versão para testar, com edição para conferir, em P&B e com
    /// Denoise sugerido.
    public var withSuggestions = 0
    public var editToCheck = 0
    public var monochrome = 0
    public var denoise = 0
    /// Mantidas com pré-edição.
    public var planned = 0
    public var cameras: [CameraCount] = []
    /// A foto que representa o evento.
    public var cover: String?
    public var firstCapture: Date?
    public var lastCapture: Date?

    public init() {}

    /// Fotos analisadas que você ainda não revisou.
    public var toReview: Int { max(0, analyzed - reviewed) }

    public func count(of reason: CullReason) -> Int { reasons[reason.rawValue] ?? 0 }

    private struct RawCamera: Hashable {
        var model: String?
        var serial: String?
        var owner: String?
    }

    public init(_ photos: [SessionPhoto]) {
        self.init()
        var cameraCounts: [RawCamera: Int] = [:]
        var best: (rank: Int, score: Double, id: String)?
        for photo in photos {
            count(photo, 1)
            guard let analysis = photo.analysis else { continue }
            cameraCounts[RawCamera(model: analysis.cameraModel, serial: analysis.cameraSerial, owner: analysis.cameraOwner), default: 0] += 1
            if let date = analysis.captureDate {
                firstCapture = firstCapture.map { min($0, date) } ?? date
                lastCapture = lastCapture.map { max($0, date) } ?? date
            }
            // Capa: um destaque mantido, senão a mantida com a melhor nota.
            let rank = photo.verdict == .reject ? 0 : (photo.decision?.isHighlight == true ? 2 : 1)
            let score = photo.decision?.score ?? 0
            if let current = best {
                if (rank, score) > (current.rank, current.score) { best = (rank, score, photo.id) }
            } else {
                best = (rank, score, photo.id)
            }
        }
        cover = best?.id
        cameras = CameraCount.merged([cameraCounts.map {
            CameraCount(identity: CameraIdentity(model: $0.key.model, serial: $0.key.serial, owner: $0.key.owner), count: $0.value)
        }])
    }

    /// Uma foto mudou (decisão, plano): acerta as contagens sem contar tudo de
    /// novo. Capa, câmeras e datas não mudam por aqui.
    mutating func replace(_ old: SessionPhoto, with new: SessionPhoto) {
        count(old, -1)
        count(new, 1)
    }

    /// Soma (ou tira) uma foto das contagens.
    private mutating func count(_ photo: SessionPhoto, _ step: Int) {
        photos += step
        let isKept = photo.verdict == .keep
        // Só conta como mantida ou rejeitada a foto que o app já viu.
        if photo.analysis != nil { if isKept { kept += step } else { rejected += step } }
        if photo.isWaitingForAnalysis { waiting += step }
        if photo.analysis == nil, photo.error != nil { failed += step }
        if let decision = photo.decision {
            for reason in decision.rejectReasons { count(reason, step) }
            for reason in decision.flags { count(reason, step) }
        }
        if let plan = photo.plan {
            if plan.needsReview == true { editToCheck += step }
            if plan.isMonochrome { monochrome += step }
            if plan.hasSuggestions { withSuggestions += step }
            if plan.denoiseSuggested == true { denoise += step }
            if isKept { planned += step }
        }
        if let analysis = photo.analysis {
            analyzed += step
            if photo.override != nil { reviewed += step }
            if analysis.tone == nil { outdated += step }
        }
    }

    private mutating func count(_ reason: CullReason, _ step: Int) {
        let total = (reasons[reason.rawValue] ?? 0) + step
        reasons[reason.rawValue] = total == 0 ? nil : total
    }
}

extension EventSummary: Codable {
    enum CodingKeys: String, CodingKey {
        case photos, analyzed, kept, rejected, reviewed, waiting, failed, outdated, reasons, withSuggestions, editToCheck
        case monochrome, denoise, planned, cameras, cover, firstCapture, lastCapture
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        photos = c.value(.photos, or: 0)
        analyzed = c.value(.analyzed, or: 0)
        kept = c.value(.kept, or: 0)
        rejected = c.value(.rejected, or: 0)
        reviewed = c.value(.reviewed, or: 0)
        waiting = c.value(.waiting, or: 0)
        failed = c.value(.failed, or: 0)
        outdated = c.value(.outdated, or: 0)
        reasons = c.value(.reasons, or: [:])
        withSuggestions = c.value(.withSuggestions, or: 0)
        editToCheck = c.value(.editToCheck, or: 0)
        monochrome = c.value(.monochrome, or: 0)
        denoise = c.value(.denoise, or: 0)
        planned = c.value(.planned, or: 0)
        cameras = c.value(.cameras, or: [])
        cover = c.optional(.cover)
        firstCapture = c.optional(.firstCapture)
        lastCapture = c.optional(.lastCapture)
    }
}
