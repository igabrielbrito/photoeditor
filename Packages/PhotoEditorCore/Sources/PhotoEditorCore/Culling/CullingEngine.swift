import Foundation

/// Motivo encontrado na análise de uma foto.
public enum CullReason: String, Codable, CaseIterable, Sendable {
    case blurry
    case eyesClosed
    case overexposed
    case underexposed
    case duplicate
    /// Careta: olhos semicerrados, boca torta no meio de uma palavra.
    case badExpression
    /// O foco foi para o fundo: o rosto está borrado, o resto está nítido.
    case missedFocus
    /// O rosto principal está cortado pela borda.
    case croppedFace
    /// Rejeitada pelo que o app aprendeu com as suas revisões (sem outro motivo).
    case learned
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
    /// Foco medido onde ele precisa estar (0–1), quando dá para medir.
    public var focus: Double?
    /// Limite de foco usado para esta foto (depende do nível e da câmera).
    public var focusThreshold: Double?
    /// Parte do limite que veio das suas revisões (já somada em `focusThreshold`).
    public var learnedFocusOffset: Double?
    /// Chance (0–1) de você manter a foto, pelo que o app aprendeu com as suas revisões.
    public var keepChance: Double?
    /// O que as regras tinham decidido, quando o aprendido mudou a decisão.
    public var ruleVerdict: Verdict?

    /// A decisão veio do que o app aprendeu com as suas revisões (e não das regras).
    public var changedByLearning: Bool { ruleVerdict != nil && ruleVerdict != verdict }

    /// O que as regras decidiram (antes do aprendido).
    public var rulesVerdict: Verdict { ruleVerdict ?? verdict }

    /// O limite antes do que foi aprendido nas revisões.
    public var baseFocusThreshold: Double? {
        focusThreshold.map { $0 - (learnedFocusOffset ?? 0) }
    }

    public init(verdict: Verdict, rejectReasons: [CullReason] = [], flags: [CullReason] = [], score: Double = 0.5, sequenceID: Int? = nil, isSequencePick: Bool = false, isHighlight: Bool = false, focus: Double? = nil, focusThreshold: Double? = nil) {
        self.verdict = verdict
        self.rejectReasons = rejectReasons
        self.flags = flags
        self.score = score
        self.sequenceID = sequenceID
        self.isSequencePick = isSequencePick
        self.isHighlight = isHighlight
        self.focus = focus
        self.focusThreshold = focusThreshold
    }

    /// O foco ficou perto do limite: vale conferir em resolução máxima.
    public var isFocusBorderline: Bool {
        guard let focus, let focusThreshold else { return false }
        return abs(focus - focusThreshold) < 0.07
    }

    public var allReasons: [CullReason] { rejectReasons + flags }
}

extension CullDecision {
    enum CodingKeys: String, CodingKey {
        case verdict, rejectReasons, flags, score, sequenceID, isSequencePick, isHighlight, focus, focusThreshold
        case learnedFocusOffset, keepChance, ruleVerdict
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            verdict: try c.decode(Verdict.self, forKey: .verdict),
            rejectReasons: c.items(.rejectReasons) ?? [],
            flags: c.items(.flags) ?? [],
            score: c.value(.score, or: 0.5),
            sequenceID: c.optional(.sequenceID),
            isSequencePick: c.value(.isSequencePick, or: false),
            isHighlight: c.value(.isHighlight, or: false),
            focus: c.optional(.focus),
            focusThreshold: c.optional(.focusThreshold)
        )
        learnedFocusOffset = c.optional(.learnedFocusOffset)
        keepChance = c.optional(.keepChance)
        ruleVerdict = c.optional(.ruleVerdict)
    }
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
    /// Olho semicerrado: abertura abaixo dessa fração da abertura típica do evento.
    public var halfBlinkRatio: Double
    /// Boca torta: ângulo (radianos) entre os cantos da boca e a linha dos olhos.
    public var mouthAsymmetry: Double
    /// Nota mínima do macOS para um rosto grande e de frente.
    public var minFaceQuality: Double
    /// Quantos "desvios" abaixo da nitidez típica dos rostos do evento indica foco errado.
    public var focusDeviations: Double
    /// Foco mínimo no olho/rosto (0–1), qualquer que seja o resto do evento.
    public var focusFloor: Double = 0.3
    /// Compara o foco com as outras fotos do evento (desligado no nível
    /// mínimo: só o muito borrado sai, mesmo num evento todo nítido).
    public var relativeFocus = true

    /// Limites de foco para o nível escolhido (as outras regras seguem o rigor).
    public func applying(_ level: FocusLevel) -> CullingThresholds {
        var result = self
        switch level {
        case .off:
            break
        case .minimal:
            result.blurDeviations = 4.0; result.absoluteBlurFloor = 5; result.focusDeviations = 4.0; result.focusFloor = 0.16; result.relativeFocus = false
        case .tolerant:
            result.blurDeviations = 2.8; result.absoluteBlurFloor = 10; result.focusDeviations = 2.8; result.focusFloor = 0.3
        case .normal:
            result.blurDeviations = 2.0; result.absoluteBlurFloor = 20; result.focusDeviations = 2.2; result.focusFloor = 0.36
        case .demanding:
            result.blurDeviations = 1.5; result.absoluteBlurFloor = 30; result.focusDeviations = 1.6; result.focusFloor = 0.44
        case .strict:
            result.blurDeviations = 1.1; result.absoluteBlurFloor = 45; result.focusDeviations = 1.1; result.focusFloor = 0.52
        }
        return result
    }

    public static func forRigor(_ rigor: Rigor) -> CullingThresholds {
        switch rigor {
        case .gentle:
            return CullingThresholds(blurDeviations: 2.6, absoluteBlurFloor: 12, closedEyeOpenness: 0.12, maxHighlightClip: 0.30, minMeanLuma: 0.03, maxMeanLuma: 0.92, halfBlinkRatio: 0.5, mouthAsymmetry: 0.16, minFaceQuality: 0.12, focusDeviations: 2.4)
        case .balanced:
            return CullingThresholds(blurDeviations: 2.0, absoluteBlurFloor: 20, closedEyeOpenness: 0.15, maxHighlightClip: 0.20, minMeanLuma: 0.05, maxMeanLuma: 0.88, halfBlinkRatio: 0.6, mouthAsymmetry: 0.12, minFaceQuality: 0.18, focusDeviations: 1.9)
        case .strict:
            return CullingThresholds(blurDeviations: 1.5, absoluteBlurFloor: 30, closedEyeOpenness: 0.18, maxHighlightClip: 0.12, minMeanLuma: 0.07, maxMeanLuma: 0.85, halfBlinkRatio: 0.68, mouthAsymmetry: 0.09, minFaceQuality: 0.25, focusDeviations: 1.5)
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
        let thresholds = CullingThresholds.forRigor(settings.rigor).applying(settings.focusLevel)
        let context = EventContext(photos, settings: settings)

        var decisions: [String: CullDecision] = [:]
        for (index, photo) in photos.enumerated() {
            var problems: [CullReason] = []
            let logS = context.logSharpness[index]
            let group = context.group(for: photo)

            // Foco. Comparado com as fotos da mesma câmera (quando há fotos
            // suficientes), para fotos de voluntários com outra câmera e foco
            // manual não serem julgadas pelas suas.
            var blurry = false
            var missed = false
            var focus: Double?
            var focusThreshold: Double?
            var appliedOffset: Double?
            if settings.focusLevel != .off {
                let belowFloor = photo.subjectSharpness < thresholds.absoluteBlurFloor
                let stats = context.sharpnessStats[group] ?? context.sharpnessStats[""]
                let belowGroup = stats.map { logS < $0.center - thresholds.blurDeviations * $0.spread } ?? false
                blurry = belowFloor || belowGroup

                if settings.focusTarget != .photo, let score = photo.focusScore(settings.focusTarget) {
                    focus = score
                    var threshold = thresholds.focusFloor
                    if thresholds.relativeFocus, let target = context.focusStats[group] ?? context.focusStats[""] {
                        threshold = max(threshold, target.center - thresholds.focusDeviations * target.spread)
                    }
                    // O que você ensinou nas revisões desta câmera.
                    if let offset = settings.learnedFocusOffsets[photo.cameraModel ?? ""] {
                        let adjusted = max(0.12, threshold + offset)
                        appliedOffset = adjusted - threshold
                        threshold = adjusted
                    }
                    focusThreshold = threshold
                    missed = !blurry && score < threshold
                } else if settings.focusTarget != .photo, !blurry {
                    // Análise antiga, sem a medida de foco nos olhos.
                    missed = context.missedFocus(photo, thresholds: thresholds)
                }
            }
            if settings.blur != .ignore, blurry { problems.append(.blurry) }
            if settings.missedFocus != .ignore, missed { problems.append(.missedFocus) }

            // Olhos fechados (só em rostos que são o assunto da foto)
            let faces = photo.prominentFaces()
            var eyesClosed = false
            if settings.eyesClosed != .ignore {
                let measured = faces.compactMap(\.eyeOpenness)
                if !measured.isEmpty, measured.contains(where: { $0 < thresholds.closedEyeOpenness }) {
                    eyesClosed = true
                    problems.append(.eyesClosed)
                }
            }

            // Expressão (careta) em rostos grandes o bastante para julgar
            let expressions = faces.map { ExpressionScorer.assess($0, typicalOpenness: context.typicalOpenness, thresholds: thresholds) }
            if settings.expression != .ignore, !eyesClosed, !blurry {
                let judged = zip(faces, expressions).filter { $0.0.bounds.width >= 0.09 && context.faceIsSharpEnough($0.0) }
                if judged.contains(where: { $0.1.isAwkward }) { problems.append(.badExpression) }
            }

            // Rosto principal cortado pela borda
            if settings.croppedFace != .ignore, let main = faces.max(by: { $0.bounds.width < $1.bounds.width }), main.bounds.width >= 0.08, main.touchesFrameEdge {
                problems.append(.croppedFace)
            }

            // Exposição
            if settings.badExposure != .ignore, let problem = exposureProblem(photo, thresholds: thresholds) {
                problems.append(problem)
            }

            let score = qualityScore(photo, logSharpness: logS, context: context, expressions: expressions, problems: problems, focus: focus, group: group)
            var decision = CullDecision(verdict: .keep, score: score, focus: focus, focusThreshold: focusThreshold)
            decision.learnedFocusOffset = appliedOffset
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

        // Sequências de fotos parecidas: mantém só as melhores (melhor expressão e foco).
        let byID = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sequences = SequenceGrouper.group(photos, maxGapSeconds: settings.sequenceMaxGapSeconds, maxDistance: settings.sequenceMaxDistance)
        for (sequenceIndex, members) in sequences.enumerated() where members.count > 1 {
            // Rajada conferida em resolução máxima: o olho mais nítido pesa muito
            // (todas têm o mesmo enquadramento, então dá para comparar direto).
            let fullFocus = members.compactMap { byID[$0]?.fullFocus }
            let compareFull = fullFocus.count == members.count
            let ranked = members.sorted { lhs, rhs in
                let a = decisions[lhs]!, b = decisions[rhs]!
                // Fotos já rejeitadas por outro motivo ficam por último.
                if (a.verdict == .keep) != (b.verdict == .keep) { return a.verdict == .keep }
                var scoreA = a.score, scoreB = b.score
                if compareFull, let focusA = byID[lhs]?.fullFocus, let focusB = byID[rhs]?.fullFocus {
                    scoreA += 0.6 * focusA
                    scoreB += 0.6 * focusB
                }
                if abs(scoreA - scoreB) > 0.015 { return scoreA > scoreB }
                // Empate: a mais nítida onde importa (olho, senão rosto, senão a foto).
                if let focusA = a.focus, let focusB = b.focus, abs(focusA - focusB) > 0.005 { return focusA > focusB }
                let sharpA = byID[lhs]?.focusSharpness ?? byID[lhs]?.subjectSharpness ?? 0
                let sharpB = byID[rhs]?.focusSharpness ?? byID[rhs]?.subjectSharpness ?? 0
                return sharpA > sharpB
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
        case .badExpression: return settings.expression
        case .missedFocus: return settings.missedFocus
        case .croppedFace: return settings.croppedFace
        case .learned: return .reject
        }
    }

    /// Exposição pelo assunto quando ele é conhecido: um palco escuro com o
    /// pregador bem iluminado não é foto "escura", e um telão estourado atrás
    /// não é foto "estourada".
    static func exposureProblem(_ photo: PhotoAnalysis, thresholds: CullingThresholds) -> CullReason? {
        let e = photo.exposure
        guard let subject = photo.subject else {
            if e.highlightClip > thresholds.maxHighlightClip || e.meanLuma > thresholds.maxMeanLuma { return .overexposed }
            if e.meanLuma < thresholds.minMeanLuma && e.shadowClip > 0.5 { return .underexposed }
            return nil
        }
        let subjectBlown = subject.highlightClip > 0.25 || (subject.faceLuma ?? 0) > 0.93
        let frameBlown = e.highlightClip > thresholds.maxHighlightClip * 1.5 && subject.p95Luma > 0.97
        if subjectBlown || frameBlown || e.meanLuma > thresholds.maxMeanLuma { return .overexposed }
        if subject.keyLuma < thresholds.minMeanLuma * 1.2 && subject.p95Luma < 0.2 { return .underexposed }
        return nil
    }

    /// Nota de 0 a 1 combinando foco, expressão, estética e exposição.
    static func qualityScore(_ photo: PhotoAnalysis, logSharpness: Double, context: EventContext, expressions: [ExpressionAssessment], problems: [CullReason], focus focusScore: Double? = nil, group: String = "") -> Double {
        let stats = context.sharpnessStats[group] ?? context.sharpnessStats[""]
        let z = stats.map { (logSharpness - $0.center) / $0.spread } ?? (logSharpness - context.center) / context.spread
        var focus = 1 / (1 + exp(-z))
        if let focusScore, let target = context.focusStats[group] ?? context.focusStats[""] {
            // Foco no olho/rosto, comparado com as fotos da mesma câmera.
            let zf = (focusScore - target.center) / target.spread
            focus = 0.35 * focus + 0.65 / (1 + exp(-zf))
        } else if let faceSharpness = photo.prominentFaces().compactMap(\.sharpness).max(), let faceCenter = context.faceCenter {
            let zf = (log(max(faceSharpness, 0.0001)) - faceCenter) / context.faceSpread
            focus = 0.5 * focus + 0.5 / (1 + exp(-zf))
        }

        let expression: Double = {
            guard !expressions.isEmpty else { return 0.5 }
            return expressions.map(\.score).reduce(0, +) / Double(expressions.count)
        }()
        let aesthetic = photo.aestheticScore.map { ($0 + 1) / 2 } ?? 0.5
        let exposure: Double = {
            if let subject = photo.subject {
                let clipPenalty = Stats.clamp(subject.highlightClip * 4, 0, 1)
                let key = subject.keyLuma
                let darkPenalty = key < 0.12 ? (0.12 - key) / 0.12 : 0
                let brightPenalty = key > 0.85 ? (key - 0.85) / 0.15 : 0
                return Stats.clamp(1 - clipPenalty - darkPenalty - brightPenalty, 0, 1)
            }
            let e = photo.exposure
            let clipPenalty = Stats.clamp(e.highlightClip * 3, 0, 1)
            let darkPenalty = e.meanLuma < 0.08 ? (0.08 - e.meanLuma) / 0.08 : 0
            return Stats.clamp(1 - clipPenalty - darkPenalty, 0, 1)
        }()

        var score = 0.34 * focus + 0.26 * expression + 0.24 * aesthetic + 0.16 * exposure
        if expressions.contains(where: \.smiling) { score += 0.03 }
        if (photo.handsRaised ?? 0) > 0 { score += 0.04 }
        if photo.isUtility == true { score -= 0.2 }
        score -= 0.1 * Double(problems.count)
        return Stats.clamp(score, 0, 1)
    }
}

/// O que é "normal" neste evento: nitidez típica, abertura típica dos olhos,
/// nitidez típica dos rostos.
struct EventContext {
    struct Distribution {
        let center: Double
        let spread: Double
        let count: Int
    }

    let logSharpness: [Double]
    let center: Double
    let spread: Double
    let useRelative: Bool
    /// Abertura típica dos olhos dos rostos principais.
    let typicalOpenness: Double?
    /// Nitidez típica dos rostos principais (em log), quando há rostos suficientes.
    let faceCenter: Double?
    let faceSpread: Double
    /// Nitidez geral (log) por câmera; "" = evento inteiro.
    let sharpnessStats: [String: Distribution]
    /// Foco no olho/rosto (0–1) por câmera; "" = evento inteiro.
    let focusStats: [String: Distribution]
    let perCamera: Bool

    /// Fotos por câmera necessárias para comparar só com a mesma câmera.
    static let minimumPerCamera = 8

    init(_ photos: [PhotoAnalysis], settings: CullingSettings = CullingSettings()) {
        logSharpness = photos.map { log(max($0.subjectSharpness, 0.0001)) }
        center = Stats.median(logSharpness)
        spread = max(Stats.robustSpread(logSharpness), 0.35)
        useRelative = photos.count >= 8
        perCamera = settings.focusPerCamera

        // Distribuições por câmera (só as que têm fotos suficientes).
        var sharpness: [String: Distribution] = [:]
        var focus: [String: Distribution] = [:]
        if useRelative { sharpness[""] = Distribution(center: center, spread: spread, count: photos.count) }
        let target = settings.focusTarget
        let scores = photos.compactMap { $0.focusScore(target) }
        if scores.count >= 6 {
            focus[""] = Distribution(center: Stats.median(scores), spread: max(Stats.robustSpread(scores), 0.07), count: scores.count)
        }
        if settings.focusPerCamera {
            let byCamera = Dictionary(grouping: photos.indices, by: { photos[$0].cameraModel ?? "" })
            for (camera, indices) in byCamera where !camera.isEmpty && indices.count >= Self.minimumPerCamera {
                let logs = indices.map { photos.indices.contains($0) ? log(max(photos[$0].subjectSharpness, 0.0001)) : 0 }
                sharpness[camera] = Distribution(center: Stats.median(logs), spread: max(Stats.robustSpread(logs), 0.35), count: logs.count)
                let cameraScores = indices.compactMap { photos[$0].focusScore(target) }
                if cameraScores.count >= 6 {
                    focus[camera] = Distribution(center: Stats.median(cameraScores), spread: max(Stats.robustSpread(cameraScores), 0.07), count: cameraScores.count)
                }
            }
        }
        sharpnessStats = sharpness
        focusStats = focus

        let openness = photos.flatMap { $0.prominentFaces().filter { !$0.isProfile }.compactMap(\.eyeOpenness) }
        typicalOpenness = openness.count >= 5 ? Stats.percentile(openness, 0.6) : nil

        let faceLogs = photos.compactMap { photo -> Double? in
            guard let value = photo.prominentFaces().filter({ $0.bounds.width >= 0.06 }).compactMap(\.sharpness).max() else { return nil }
            return log(max(value, 0.0001))
        }
        if faceLogs.count >= 6 {
            faceCenter = Stats.median(faceLogs)
            faceSpread = max(Stats.robustSpread(faceLogs), 0.35)
        } else {
            faceCenter = nil
            faceSpread = 0.5
        }
    }

    /// Grupo de comparação da foto: a câmera dela, quando há fotos suficientes.
    func group(for photo: PhotoAnalysis) -> String {
        guard perCamera, let camera = photo.cameraModel, sharpnessStats[camera] != nil || focusStats[camera] != nil else { return "" }
        return camera
    }

    /// O rosto não está entre os mais borrados do evento (para julgar a expressão).
    func faceIsSharpEnough(_ face: FaceInfo) -> Bool {
        guard let sharpness = face.sharpness, let faceCenter else { return true }
        return log(max(sharpness, 0.0001)) >= faceCenter - 1.5 * faceSpread
    }

    /// Rosto principal bem mais borrado que os rostos deste evento, enquanto o
    /// resto da foto está nítido: o foco foi para o fundo.
    func missedFocus(_ photo: PhotoAnalysis, thresholds: CullingThresholds) -> Bool {
        guard let faceCenter else { return false }
        let faces = photo.prominentFaces().filter { $0.bounds.width >= 0.06 }
        guard let faceSharpness = faces.compactMap(\.sharpness).max() else { return false }
        let faceIsSoft = log(max(faceSharpness, 0.0001)) < faceCenter - thresholds.focusDeviations * faceSpread
        let restIsSharp = log(max(photo.sharpness, 0.0001)) >= center - 0.5 * spread
        let background = photo.subject?.backgroundSharpness ?? photo.sharpness
        return faceIsSoft && restIsSharp && background > faceSharpness * 2.5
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
