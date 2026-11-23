import Foundation

/// Motivo encontrado na análise de uma foto.
public enum CullReason: String, Codable, CaseIterable, Sendable {
    case blurry
    case eyesClosed
    case overexposed
    case underexposed
    case duplicate
}

public enum Verdict: String, Codable, Sendable {
    case keep
    case reject
}

public struct CullDecision: Equatable, Codable, Sendable {
    public var verdict: Verdict
    /// Motivos que levaram à rejeição.
    public var rejectReasons: [CullReason]
    /// Motivos só sinalizados (a foto é mantida).
    public var flags: [CullReason]
    /// Nota relativa dentro do evento (0–1). Maior = melhor.
    public var score: Double
    /// Identificador da sequência de fotos parecidas (nil = foto isolada).
    public var sequenceID: Int?
    /// É a escolhida dentro da sequência.
    public var isSequencePick: Bool
    /// Está entre as melhores do evento.
    public var isHighlight: Bool

    public init(verdict: Verdict, rejectReasons: [CullReason] = [], flags: [CullReason] = [], score: Double = 0.5, sequenceID: Int? = nil, isSequencePick: Bool = false, isHighlight: Bool = false) {
        self.verdict = verdict
        self.rejectReasons = rejectReasons
        self.flags = flags
        self.score = score
        self.sequenceID = sequenceID
        self.isSequencePick = isSequencePick
        self.isHighlight = isHighlight
    }

    public var allReasons: [CullReason] { rejectReasons + flags }
}

/// Limites usados pelas regras, para cada nível de rigor.
public struct CullingThresholds: Equatable, Sendable {
    /// Quantos "desvios" abaixo da nitidez típica do evento a foto pode ficar.
    public var blurDeviations: Double
    /// Nitidez mínima absoluta (variância do Laplaciano na prévia).
    public var absoluteBlurFloor: Double
    /// Abaixo disso, o olho é considerado fechado.
    public var closedEyeOpenness: Double
    public var maxHighlightClip: Double
    public var minMeanLuma: Double
    public var maxMeanLuma: Double

    public static func forRigor(_ rigor: Rigor) -> CullingThresholds {
        switch rigor {
        case .gentle:
            return CullingThresholds(blurDeviations: 2.6, absoluteBlurFloor: 12, closedEyeOpenness: 0.12, maxHighlightClip: 0.30, minMeanLuma: 0.03, maxMeanLuma: 0.92)
        case .balanced:
            return CullingThresholds(blurDeviations: 2.0, absoluteBlurFloor: 20, closedEyeOpenness: 0.15, maxHighlightClip: 0.20, minMeanLuma: 0.05, maxMeanLuma: 0.88)
        case .strict:
            return CullingThresholds(blurDeviations: 1.5, absoluteBlurFloor: 30, closedEyeOpenness: 0.18, maxHighlightClip: 0.12, minMeanLuma: 0.07, maxMeanLuma: 0.85)
        }
    }
}

/// Decide quais fotos manter e quais rejeitar.
///
/// As regras são relativas ao próprio evento sempre que possível: num culto
/// com pouca luz, "nítida" é comparada com as outras fotos daquele culto, não
/// com um número fixo. Isso evita rejeitar metade das fotos de um evento
/// escuro ou aprovar tudo num evento claro.
public enum CullingEngine {
    public static func evaluate(_ photos: [PhotoAnalysis], settings: CullingSettings, output: OutputSettings = OutputSettings()) -> [String: CullDecision] {
        guard !photos.isEmpty else { return [:] }
        let thresholds = CullingThresholds.forRigor(settings.rigor)

        // Estatística de nitidez do evento (em log, que se comporta melhor).
        let logSharpness = photos.map { log(max($0.subjectSharpness, 0.0001)) }
        let center = Stats.median(logSharpness)
        let spread = max(Stats.robustSpread(logSharpness), 0.35)
        let useRelative = photos.count >= 8

        var decisions: [String: CullDecision] = [:]
        for (index, photo) in photos.enumerated() {
            var problems: [CullReason] = []
            let logS = logSharpness[index]

            // Nitidez
            if settings.blur != .ignore {
                let belowFloor = photo.subjectSharpness < thresholds.absoluteBlurFloor
                let belowEvent = useRelative && logS < center - thresholds.blurDeviations * spread
                if belowFloor || belowEvent { problems.append(.blurry) }
            }

            // Olhos fechados (só em rostos que são o assunto da foto)
            if settings.eyesClosed != .ignore {
                let faces = photo.prominentFaces()
                let measured = faces.compactMap(\.eyeOpenness)
                if !measured.isEmpty, measured.contains(where: { $0 < thresholds.closedEyeOpenness }) {
                    problems.append(.eyesClosed)
                }
            }

            // Exposição
            if settings.badExposure != .ignore {
                let e = photo.exposure
                if e.highlightClip > thresholds.maxHighlightClip || e.meanLuma > thresholds.maxMeanLuma {
                    problems.append(.overexposed)
                } else if e.meanLuma < thresholds.minMeanLuma && e.shadowClip > 0.5 {
                    problems.append(.underexposed)
                }
            }

            let score = qualityScore(photo, logSharpness: logS, center: center, spread: spread, problems: problems)
            var decision = CullDecision(verdict: .keep, score: score)
            for problem in problems {
                if action(for: problem, in: settings) == .reject {
                    decision.rejectReasons.append(problem)
                } else {
                    decision.flags.append(problem)
                }
            }
            decision.verdict = decision.rejectReasons.isEmpty ? .keep : .reject
            decisions[photo.id] = decision
        }

        // Sequências de fotos parecidas: mantém só as melhores.
        let sequences = SequenceGrouper.group(photos, maxGapSeconds: settings.sequenceMaxGapSeconds, maxDistance: settings.sequenceMaxDistance)
        for (sequenceIndex, members) in sequences.enumerated() where members.count > 1 {
            let ranked = members.sorted { lhs, rhs in
                let a = decisions[lhs]!, b = decisions[rhs]!
                // Fotos já rejeitadas por outro motivo ficam por último.
                if (a.verdict == .keep) != (b.verdict == .keep) { return a.verdict == .keep }
                return a.score > b.score
            }
            let keep = max(1, settings.keepPerSequence)
            for (rank, id) in ranked.enumerated() {
                guard var decision = decisions[id] else { continue }
                decision.sequenceID = sequenceIndex
                if rank < keep {
                    decision.isSequencePick = decision.verdict == .keep
                } else if settings.duplicates != .ignore, decision.verdict == .keep || settings.duplicates == .flag {
                    if settings.duplicates == .reject {
                        decision.rejectReasons.append(.duplicate)
                        decision.verdict = .reject
                    } else {
                        decision.flags.append(.duplicate)
                    }
                }
                decisions[id] = decision
            }
        }

        // Destaques: as melhores fotos mantidas.
        if output.highlightRating > 0 {
            let kept = decisions.filter { $0.value.verdict == .keep }.sorted { $0.value.score > $1.value.score }
            let count = Int((Double(kept.count) * output.highlightFraction).rounded())
            for (id, _) in kept.prefix(count) { decisions[id]?.isHighlight = true }
        }

        if !settings.enabled {
            // Seleção desligada: mantém tudo, só guarda notas e sequências.
            for key in decisions.keys {
                decisions[key]?.verdict = .keep
                decisions[key]?.rejectReasons = []
                decisions[key]?.flags = []
            }
        }
        return decisions
    }

    static func action(for reason: CullReason, in settings: CullingSettings) -> RuleAction {
        switch reason {
        case .blurry: return settings.blur
        case .eyesClosed: return settings.eyesClosed
        case .overexposed, .underexposed: return settings.badExposure
        case .duplicate: return settings.duplicates
        }
    }

    /// Nota de 0 a 1 combinando nitidez, rostos, estética e exposição.
    static func qualityScore(_ photo: PhotoAnalysis, logSharpness: Double, center: Double, spread: Double, problems: [CullReason]) -> Double {
        let z = (logSharpness - center) / spread
        let sharpness = 1 / (1 + exp(-z))

        let faces = photo.prominentFaces()
        let faceQuality: Double = {
            let values = faces.compactMap(\.captureQuality)
            guard !values.isEmpty else { return 0.5 }
            return values.reduce(0, +) / Double(values.count)
        }()
        let eyes: Double = {
            let values = faces.compactMap(\.eyeOpenness)
            guard !values.isEmpty else { return 0.5 }
            return Stats.clamp(values.min()! / 0.3, 0, 1)
        }()
        let aesthetic = photo.aestheticScore.map { ($0 + 1) / 2 } ?? 0.5
        let exposure: Double = {
            let e = photo.exposure
            let clipPenalty = Stats.clamp(e.highlightClip * 3, 0, 1)
            let darkPenalty = e.meanLuma < 0.08 ? (0.08 - e.meanLuma) / 0.08 : 0
            return Stats.clamp(1 - clipPenalty - darkPenalty, 0, 1)
        }()

        var score = 0.40 * sharpness + 0.20 * faceQuality + 0.10 * eyes + 0.20 * aesthetic + 0.10 * exposure
        if photo.isUtility == true { score -= 0.2 }
        score -= 0.1 * Double(problems.count)
        return Stats.clamp(score, 0, 1)
    }
}

/// Agrupa fotos tiradas em sequência que mostram praticamente a mesma cena.
public enum SequenceGrouper {
    /// Devolve grupos de IDs, na ordem em que foram fotografados.
    public static func group(_ photos: [PhotoAnalysis], maxGapSeconds: Double, maxDistance: Double) -> [[String]] {
        let ordered = photos.enumerated().sorted { lhs, rhs in
            switch (lhs.element.captureDate, rhs.element.captureDate) {
            case let (a?, b?): return a == b ? lhs.offset < rhs.offset : a < b
            case (nil, nil): return lhs.offset < rhs.offset
            case (nil, _): return false
            case (_, nil): return true
            }
        }.map(\.element)

        var groups: [[String]] = []
        var current: [PhotoAnalysis] = []
        for photo in ordered {
            if let previous = current.last, belongTogether(previous, photo, maxGapSeconds: maxGapSeconds, maxDistance: maxDistance) {
                current.append(photo)
            } else {
                if !current.isEmpty { groups.append(current.map(\.id)) }
                current = [photo]
            }
        }
        if !current.isEmpty { groups.append(current.map(\.id)) }
        return groups
    }

    static func belongTogether(_ a: PhotoAnalysis, _ b: PhotoAnalysis, maxGapSeconds: Double, maxDistance: Double) -> Bool {
        guard let dateA = a.captureDate, let dateB = b.captureDate else { return false }
        let gap = abs(dateB.timeIntervalSince(dateA))
        guard gap <= maxGapSeconds else { return false }
        if a.cameraModel != nil, b.cameraModel != nil, a.cameraModel != b.cameraModel { return false }
        if let fa = a.featurePrint, let fb = b.featurePrint {
            return Stats.euclideanDistance(fa, fb) <= maxDistance
        }
        // Sem vetor de características, só junta rajadas bem rápidas.
        return gap <= 0.7
    }
}

/// Detecção provisória de foto tremida enquanto as fotos ainda estão sendo
/// analisadas (a decisão final compara com o evento inteiro).
public struct RunningBlurDetector: Sendable {
    private var logs: [Double] = []
    public let floor: Double

    public init(floor: Double = 20) {
        self.floor = floor
    }

    /// Acrescenta a nitidez de uma foto e diz se ela parece tremida em relação às anteriores.
    public mutating func add(_ sharpness: Double) -> Bool {
        let value = log(max(sharpness, 0.0001))
        defer { logs.append(value) }
        if sharpness < floor { return true }
        guard logs.count >= 8 else { return false }
        let center = Stats.median(logs)
        let spread = max(Stats.robustSpread(logs), 0.35)
        return value < center - 2 * spread
    }
}
