import Foundation

/// Para quem valem as suas revisões e correções de um evento.
public enum LearningScope: String, Codable, CaseIterable, Sendable {
    /// Só para o evento, até você decidir (o app pergunta alguns dias depois).
    case pending
    /// Ensinam o perfil: valem para os próximos eventos.
    case profile
    /// Só para o evento, sempre.
    case event
}

/// Uma foto que você revisou, com o que o app mediu nela. Não guarda a imagem.
public struct ReviewedPhoto: Equatable, Sendable {
    public var id: String
    public var chosen: Verdict
    /// O que o app tinha decidido quando você revisou.
    public var automatic: Verdict
    /// O que as regras decidiam (sem o aprendido).
    public var rules: Verdict
    public var reasons: [CullReason]
    public var camera: String?
    public var focus: Double?
    public var focusThreshold: Double?
    public var capturedAt: Date?
    public var date: Date
    /// Medidas da foto (ver `SelectionFeatures`).
    public var features: [Float]

    public init(id: String, chosen: Verdict, automatic: Verdict, rules: Verdict, reasons: [CullReason] = [], camera: String? = nil, focus: Double? = nil, focusThreshold: Double? = nil, capturedAt: Date? = nil, date: Date = Date(), features: [Float] = []) {
        self.id = id
        self.chosen = chosen
        self.automatic = automatic
        self.rules = rules
        self.reasons = reasons
        self.camera = camera
        self.focus = focus
        self.focusThreshold = focusThreshold
        self.capturedAt = capturedAt
        self.date = date
        self.features = features
    }
}

extension ReviewedPhoto: Codable {
    enum CodingKeys: String, CodingKey {
        case id, chosen, automatic, rules, reasons, camera, focus, focusThreshold, capturedAt, date, features
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let chosen = try c.decode(Verdict.self, forKey: .chosen)
        let automatic = c.value(.automatic, or: chosen)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            chosen: chosen,
            automatic: automatic,
            rules: c.value(.rules, or: automatic),
            reasons: c.items(.reasons) ?? [],
            camera: c.optional(.camera),
            focus: c.optional(.focus),
            focusThreshold: c.optional(.focusThreshold),
            capturedAt: c.optional(.capturedAt),
            date: c.value(.date, or: .distantPast),
            features: c.floats(.features) ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(chosen, forKey: .chosen)
        try c.encode(automatic, forKey: .automatic)
        try c.encode(rules, forKey: .rules)
        try c.encode(reasons, forKey: .reasons)
        try c.encodeIfPresent(camera, forKey: .camera)
        try c.encodeIfPresent(focus, forKey: .focus)
        try c.encodeIfPresent(focusThreshold, forKey: .focusThreshold)
        try c.encodeIfPresent(capturedAt, forKey: .capturedAt)
        try c.encode(date, forKey: .date)
        try c.encodeFloats(features, forKey: .features)
    }
}

/// As suas revisões de um evento, guardadas no perfil: o app aprende com elas
/// sem abrir o evento, e elas continuam lá se o evento sair da lista.
public struct EventReviews: Equatable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var eventName: String
    public var eventDate: Date
    public var scope: LearningScope
    public var featureVersion: Int
    public var photos: [ReviewedPhoto]
    public var updatedAt: Date

    public init(id: UUID, eventName: String, eventDate: Date, scope: LearningScope, featureVersion: Int = SelectionFeatures.version, photos: [ReviewedPhoto], updatedAt: Date = Date()) {
        self.id = id
        self.eventName = eventName
        self.eventDate = eventDate
        self.scope = scope
        self.featureVersion = featureVersion
        self.photos = photos
        self.updatedAt = updatedAt
    }

    /// As fotos que você revisou uma a uma no evento.
    /// - Parameter previous: o que já estava guardado. Do que não mudou, fica a
    ///   decisão que o app tinha na hora (a de agora pode já ser a aprendida).
    public init(_ session: ImportSession, previous: EventReviews? = nil, now: Date = Date()) {
        let reviewed = session.photos.filter { $0.isReviewedByHand && $0.analysis != nil }
        let features = reviewed.isEmpty ? [:] : SelectionFeatures.extract(session.photos.compactMap(\.analysis))
        let old = Dictionary((previous?.photos ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var photos: [ReviewedPhoto] = []
        for photo in reviewed {
            guard let chosen = photo.override, let row = features[photo.id] else { continue }
            var entry = ReviewedPhoto(
                id: photo.id,
                chosen: chosen,
                automatic: photo.decision?.verdict ?? .keep,
                rules: photo.decision?.rulesVerdict ?? .keep,
                reasons: photo.decision?.rejectReasons ?? [],
                camera: photo.analysis?.cameraModel,
                focus: photo.decision?.focus,
                focusThreshold: photo.decision?.baseFocusThreshold,
                capturedAt: photo.analysis?.captureDate,
                date: now,
                features: row.map { Float($0) }
            )
            if let known = old[photo.id], known.chosen == chosen {
                entry.automatic = known.automatic
                entry.reasons = known.reasons
                entry.focus = known.focus
                entry.focusThreshold = known.focusThreshold
                entry.date = known.date
            }
            photos.append(entry)
        }
        self.init(id: session.id, eventName: session.eventName, eventDate: session.eventDate, scope: session.learningScope, photos: photos, updatedAt: now)
    }

    enum CodingKeys: String, CodingKey { case id, eventName, eventDate, scope, featureVersion, photos, updatedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            eventName: c.value(.eventName, or: "Evento"),
            eventDate: c.value(.eventDate, or: .distantPast),
            // Sem saber a sua escolha, não muda o perfil.
            scope: c.value(.scope, or: .pending),
            featureVersion: c.value(.featureVersion, or: 0),
            photos: c.items(.photos) ?? [],
            updatedAt: c.value(.updatedAt, or: .distantPast)
        )
    }

    /// Escolhas no formato usado pela calibração do foco.
    public var feedback: [CullFeedback] {
        photos.map {
            CullFeedback(sessionID: id, photoID: $0.id, camera: $0.camera, automatic: $0.automatic, chosen: $0.chosen, reasons: $0.reasons, focus: $0.focus, focusThreshold: $0.focusThreshold, date: $0.date)
        }
    }

    /// Fotos marcadas de uma vez só ("Marcar todas como revisadas" das versões
    /// antigas): o app gravava a própria resposta como se fosse sua. Ninguém
    /// decide dezenas de fotos no mesmo segundo.
    public static func markedInBulk(_ feedback: [CullFeedback], perSecond: Int = 15) -> Set<String> {
        var latest: [String: CullFeedback] = [:]
        for item in feedback where latest[item.photoID].map({ $0.date <= item.date }) ?? true { latest[item.photoID] = item }
        let agreed = latest.values.filter { $0.chosen == $0.automatic }
        func second(_ item: CullFeedback) -> Int { Int(item.date.timeIntervalSince1970) }
        let crowded = Set(Dictionary(grouping: agreed, by: second).filter { $0.value.count >= perSecond }.keys)
        // As últimas podem ter caído no segundo seguinte.
        return Set(agreed.filter { crowded.contains(second($0)) || crowded.contains(second($0) - 1) }.map(\.photoID))
    }

    /// Revisões das versões antigas (`cull-feedback.json`) de eventos que não
    /// estão mais no app: servem para a calibração, sem as medidas da foto.
    public static func fromFeedback(_ feedback: [CullFeedback], excluding known: Set<UUID>) -> [EventReviews] {
        let groups = Dictionary(grouping: feedback.filter { !known.contains($0.sessionID) }, by: \.sessionID)
        return groups.map { id, items in
            var latest: [String: CullFeedback] = [:]
            for item in items.sorted(by: { $0.date < $1.date }) { latest[item.photoID] = item }
            let photos = latest.values.sorted { $0.photoID < $1.photoID }.map {
                ReviewedPhoto(id: $0.photoID, chosen: $0.chosen, automatic: $0.automatic, rules: $0.automatic, reasons: $0.reasons, camera: $0.camera, focus: $0.focus, focusThreshold: $0.focusThreshold, date: $0.date)
            }
            let last = items.map(\.date).max() ?? .distantPast
            return EventReviews(id: id, eventName: "Evento removido", eventDate: last, scope: .profile, photos: photos, updatedAt: last)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }
}

public extension Array where Element == EventReviews {
    /// O que vale para um evento: o que ensina o perfil, mais o que é dele.
    /// Sem evento, só o que ensina o perfil.
    func teaching(_ event: UUID?) -> [EventReviews] {
        filter { $0.scope == .profile || $0.id == event }
    }

    /// Muda quando alguma revisão muda (para treinar de novo só quando precisa).
    var signature: String {
        let parts = sorted { $0.id.uuidString < $1.id.uuidString }
            .map { "\($0.id.uuidString):\($0.photos.count):\($0.photos.reduce(0) { $0 + ($1.chosen == .keep ? 1 : 0) }):\(Int($0.updatedAt.timeIntervalSince1970))" }
        return "v\(SelectionFeatures.version)|" + parts.joined(separator: "|")
    }
}

extension SelectionLearning {
    /// Fotos revisadas prontas para o treino (as medidas por uma versão antiga
    /// das medidas ficam de fora).
    public static func samples(from reviews: [EventReviews]) -> [Sample] {
        var samples: [Sample] = []
        var block = 0
        // Sempre na mesma ordem: o mesmo conjunto dá sempre o mesmo resultado.
        for event in reviews.sorted(by: { ($0.eventDate, $0.id.uuidString) < ($1.eventDate, $1.id.uuidString) }) {
            guard event.featureVersion == SelectionFeatures.version else { continue }
            let usable = event.photos.filter { $0.features.count == SelectionFeatures.names.count }
            guard !usable.isEmpty else { continue }
            let ordered = usable.sorted { lhs, rhs in
                switch (lhs.capturedAt, rhs.capturedAt) {
                case let (a?, b?): return a == b ? lhs.id < rhs.id : a < b
                case (nil, nil): return lhs.id < rhs.id
                case (nil, _): return false
                case (_, nil): return true
                }
            }
            for (position, photo) in ordered.enumerated() {
                if position > 0, position % blockSize == 0 { block += 1 }
                samples.append(Sample(features: photo.features.map(Double.init), keep: photo.chosen == .keep, rules: photo.rules, block: block))
            }
            block += 1
        }
        return samples
    }
}

/// O que foi aprendido com as revisões de um perfil, guardado para o app não
/// treinar de novo toda vez que abre.
public struct SelectionTraining: Codable, Equatable, Sendable {
    public var outcome: SelectionLearning.Outcome
    /// Revisões usadas (ver `signature`).
    public var signature: String

    public init(outcome: SelectionLearning.Outcome, signature: String) {
        self.outcome = outcome
        self.signature = signature
    }

    public var model: SelectionModel? {
        guard case let .trained(model) = outcome, model.featureVersion == SelectionFeatures.version else { return nil }
        return model
    }
}
