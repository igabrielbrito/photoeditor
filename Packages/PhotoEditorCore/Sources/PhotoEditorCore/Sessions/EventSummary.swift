import Foundation

/// Quantas fotos de uma câmera há num evento (ou num perfil).
public struct CameraCount: Identifiable, Equatable, Sendable {
    public var identity: CameraIdentity
    public var count: Int
    /// Da primeira à última foto, com o relógio dela acertado.
    public var first: Date?
    public var last: Date?
    /// Mantidas e destaques (nil = o evento foi salvo por uma versão antiga, que não contava).
    public var kept: Int?
    public var highlights: Int?

    public init(identity: CameraIdentity, count: Int, first: Date? = nil, last: Date? = nil, kept: Int? = nil, highlights: Int? = nil) {
        self.identity = identity
        self.count = count
        self.first = first
        self.last = last
        self.kept = kept
        self.highlights = highlights
    }

    public var id: String { identity.primaryKey ?? "?" }

    /// Soma as contagens da mesma câmera, da que tem mais fotos para a que tem menos.
    public static func merged(_ lists: [[CameraCount]]) -> [CameraCount] {
        var totals: [String: CameraCount] = [:]
        for item in lists.joined() {
            guard item.identity.isKnown else { continue }
            var total = totals[item.id] ?? CameraCount(identity: item.identity, count: 0)
            total.count += item.count
            total.first = [total.first, item.first].compactMap { $0 }.min()
            total.last = [total.last, item.last].compactMap { $0 }.max()
            if let kept = item.kept { total.kept = (total.kept ?? 0) + kept }
            if let highlights = item.highlights { total.highlights = (total.highlights ?? 0) + highlights }
            totals[item.id] = total
        }
        return totals.values.sorted { ($1.count, $0.id) < ($0.count, $1.id) }
    }
}

extension CameraCount: Codable {
    enum CodingKeys: String, CodingKey { case identity, count, first, last, kept, highlights }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            identity: try c.decode(CameraIdentity.self, forKey: .identity),
            count: c.value(.count, or: 0),
            first: c.optional(.first),
            last: c.optional(.last),
            kept: c.optional(.kept),
            highlights: c.optional(.highlights)
        )
    }
}

/// Uma câmera fotografou num horário que nem encosta no das outras: o relógio
/// de uma delas pode estar errado.
public struct ClockGap: Equatable, Sendable {
    /// A que tem mais fotos.
    public var main: CameraCount
    public var other: CameraCount

    /// Menos fotos que isto podem ser de um teste.
    static let minimumPhotos = 10
    /// Dois fotógrafos se revezando ficam mais perto que isto.
    static let seconds = 2 * 3600.0

    public static func find(in cameras: [CameraCount]) -> ClockGap? {
        let known = cameras.filter { $0.count >= minimumPhotos && $0.first != nil && $0.last != nil }
        guard let main = known.first else { return nil }
        func gap(_ other: CameraCount) -> Double {
            guard let a = main.first, let b = main.last, let c = other.first, let d = other.last else { return 0 }
            return max(a, c).timeIntervalSince(min(b, d))
        }
        guard let other = known.dropFirst().max(by: { gap($0) < gap($1) }), gap(other) > seconds else { return nil }
        return ClockGap(main: main, other: other)
    }
}

/// Contagens de um evento, guardadas junto com ele: a lista de eventos e a
/// barra lateral não precisam ler as fotos, e as telas não contam tudo de novo
/// a cada movimento do mouse.
public struct EventSummary: Equatable, Sendable {
    public var photos = 0
    public var analyzed = 0
    /// Já escolhidas pelo app (ou por você). As fotos de um cartão que está
    /// sendo analisado só contam no fim, quando o app olha o evento inteiro.
    public var decided = 0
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
    /// Têm algum problema, mas ficaram por ser a única foto do momento.
    public var onlyOfMoment = 0
    /// Entre as melhores do evento.
    public var highlights = 0
    public var cameras: [CameraCount] = []
    /// A foto que representa o evento.
    public var cover: String?
    public var firstCapture: Date?
    public var lastCapture: Date?

    public init() {}

    /// Fotos que o app já escolheu e você ainda não revisou.
    public var toReview: Int { max(0, decided - reviewed) }

    public func count(of reason: CullReason) -> Int { reasons[reason.rawValue] ?? 0 }

    private struct RawCamera: Hashable {
        var model: String?
        var serial: String?
        var owner: String?
    }

    /// O evento foi salvo por uma versão que não contava o que foi mantido de cada câmera.
    public var lacksCameraResults: Bool { cameras.contains { $0.kept == nil } }

    public init(_ photos: [SessionPhoto]) {
        self.init()
        var cameraCounts: [RawCamera: (count: Int, first: Date?, last: Date?, kept: Int, highlights: Int)] = [:]
        for photo in photos {
            count(photo, 1)
            guard let analysis = photo.analysis else { continue }
            let camera = RawCamera(model: analysis.cameraModel, serial: analysis.cameraSerial, owner: analysis.cameraOwner)
            var seen = cameraCounts[camera] ?? (0, nil, nil, 0, 0)
            seen.count += 1
            if photo.isDecided, photo.verdict == .keep { seen.kept += 1 }
            if photo.isDecided, photo.isHighlight { seen.highlights += 1 }
            if let date = photo.takenAt {
                seen.first = seen.first.map { min($0, date) } ?? date
                seen.last = seen.last.map { max($0, date) } ?? date
                firstCapture = firstCapture.map { min($0, date) } ?? date
                lastCapture = lastCapture.map { max($0, date) } ?? date
            }
            cameraCounts[camera] = seen
        }
        cover = Self.cover(of: photos)
        cameras = CameraCount.merged([cameraCounts.map {
            CameraCount(identity: CameraIdentity(model: $0.key.model, serial: $0.key.serial, owner: $0.key.owner), count: $0.value.count, first: $0.value.first, last: $0.value.last, kept: $0.value.kept, highlights: $0.value.highlights)
        }])
    }

    /// Um destaque mantido, senão a mantida com a melhor nota (a primeira, no empate).
    static func cover(of photos: [SessionPhoto]) -> String? {
        var best: (rank: Int, score: Double, index: Int)?
        // Pelo índice: copiar cada foto só para olhar a nota pesa numa decisão.
        for index in photos.indices where photos[index].analysis != nil {
            let rank = photos[index].verdict == .reject ? 0 : (photos[index].isHighlight ? 2 : 1)
            let score = photos[index].decision?.score ?? 0
            if let best, (rank, score) <= (best.rank, best.score) { continue }
            best = (rank, score, index)
        }
        return best.map { photos[$0.index].id }
    }

    /// Uma foto mudou (decisão, plano): acerta as contagens sem contar tudo de
    /// novo. Capa e datas não mudam por aqui.
    mutating func replace(_ old: SessionPhoto, with new: SessionPhoto) {
        count(old, -1)
        count(new, 1)
        let kept = (new.isDecided && new.verdict == .keep ? 1 : 0) - (old.isDecided && old.verdict == .keep ? 1 : 0)
        let highlights = (new.isDecided && new.isHighlight ? 1 : 0) - (old.isDecided && old.isHighlight ? 1 : 0)
        guard kept != 0 || highlights != 0, let key = new.analysis?.camera.primaryKey, let index = cameras.firstIndex(where: { $0.id == key }) else { return }
        if let count = cameras[index].kept { cameras[index].kept = count + kept }
        if let count = cameras[index].highlights { cameras[index].highlights = count + highlights }
    }

    /// Soma (ou tira) uma foto das contagens.
    private mutating func count(_ photo: SessionPhoto, _ step: Int) {
        photos += step
        let isKept = photo.verdict == .keep
        // Só conta como mantida ou rejeitada a foto que já foi escolhida.
        if photo.isDecided {
            decided += step
            if isKept { kept += step } else { rejected += step }
            if photo.isHighlight { highlights += step }
        }
        if photo.isWaitingForAnalysis { waiting += step }
        if photo.analysis == nil, photo.error != nil { failed += step }
        if let decision = photo.decision {
            for reason in decision.rejectReasons { count(reason, step) }
            for reason in decision.flags { count(reason, step) }
            if decision.isOnlyOfMoment { onlyOfMoment += step }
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
        case photos, analyzed, decided, kept, rejected, reviewed, waiting, failed, outdated, reasons, withSuggestions, editToCheck
        case monochrome, denoise, planned, onlyOfMoment, highlights, cameras, cover, firstCapture, lastCapture
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        photos = c.value(.photos, or: 0)
        analyzed = c.value(.analyzed, or: 0)
        decided = c.value(.decided, or: analyzed)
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
        onlyOfMoment = c.value(.onlyOfMoment, or: 0)
        highlights = c.value(.highlights, or: 0)
        cameras = c.value(.cameras, or: [])
        cover = c.optional(.cover)
        firstCapture = c.optional(.firstCapture)
        lastCapture = c.optional(.lastCapture)
    }
}
