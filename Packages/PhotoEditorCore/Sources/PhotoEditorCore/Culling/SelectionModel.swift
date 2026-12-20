import Foundation

/// O que o app mede em cada foto para aprender o seu jeito de escolher.
///
/// Tudo é comparado com o próprio evento (e com a mesma câmera): "nítida"
/// num culto escuro é diferente de "nítida" ao ar livre, e o cartão de outro
/// fotógrafo é comparado com as fotos dele. As regras de seleção entram com
/// os ajustes padrão, para as medidas não mudarem quando você mexe na seleção
/// do evento.
public enum SelectionFeatures {
    /// Muda quando as medidas mudam (um modelo antigo deixa de valer).
    public static let version = 1

    public static let names: [String] = [
        "nota", "posição no evento", "regras mantêm",
        "desfocada", "olhos fechados", "estourada", "escura", "repetida", "careta", "foco no fundo", "rosto cortado",
        "foco no olho", "foco no olho (relativo)", "nitidez (relativa)", "nitidez",
        "rostos", "tamanho do rosto", "abertura dos olhos", "abertura dos olhos (relativa)", "sorriso", "expressão", "careta medida",
        "rosto de perfil", "qualidade do rosto", "rosto na borda",
        "luz média", "realces estourados", "sombras estouradas", "luz do assunto", "assunto estourado",
        "nota estética", "foto utilitária", "pessoas", "mãos levantadas",
        "tamanho da sequência", "posição na sequência", "distância da melhor da sequência", "escolhida da sequência",
        "foco em resolução máxima (distância da melhor)",
        "intervalo antes", "intervalo depois", "ISO", "velocidade", "área do assunto", "boca aberta", "diferença para as vizinhas"
    ]

    /// Ajustes fixos das regras usados nas medidas (os padrões).
    static var reference: CullingSettings {
        var settings = CullingSettings()
        settings.learnedFocusOffsets = [:]
        settings.useLearning = false
        return settings
    }

    static let reasons: [CullReason] = [.blurry, .eyesClosed, .overexposed, .underexposed, .duplicate, .badExpression, .missedFocus, .croppedFace]
    /// Intervalo usado quando não há foto antes (ou depois).
    static let farGap = log1p(3600.0) + 1

    /// Medidas de cada foto do evento (pelo id).
    public static func extract(_ photos: [PhotoAnalysis]) -> [String: [Double]] {
        guard !photos.isEmpty else { return [:] }
        let count = photos.count
        let settings = reference
        let thresholds = CullingThresholds.forRigor(settings.rigor).applying(settings.focusLevel)
        let decisions = CullingEngine.evaluate(photos, settings: settings)
        let context = EventContext(photos, settings: settings)

        // Posição de cada foto no evento pela nota (0 = pior, 1 = melhor).
        let scores = photos.map { decisions[$0.id]?.score ?? 0.5 }
        var percentile = [Double](repeating: 0.5, count: count)
        if count > 1 {
            let order = scores.indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] < scores[$1] }
            for (rank, index) in order.enumerated() { percentile[index] = Double(rank) / Double(count - 1) }
        }

        // Sequências de fotos parecidas.
        var members: [Int: [Int]] = [:]
        for (index, photo) in photos.enumerated() {
            if let sequence = decisions[photo.id]?.sequenceID { members[sequence, default: []].append(index) }
        }
        var sequenceSize = [Double](repeating: 1, count: count)
        var sequenceRank = [Double](repeating: 0, count: count)
        var sequenceGap = [Double](repeating: 0, count: count)
        var fullFocusGap = [Double](repeating: -1, count: count)
        for indices in members.values where !indices.isEmpty {
            let ranked = indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
            let best = scores[ranked[0]]
            let bestFull = indices.compactMap { photos[$0].fullFocus }.max()
            for (rank, index) in ranked.enumerated() {
                sequenceSize[index] = Double(min(indices.count, 20))
                sequenceRank[index] = Double(min(rank, 20))
                sequenceGap[index] = best - scores[index]
                if let bestFull, let full = photos[index].fullFocus { fullFocusGap[index] = bestFull - full }
            }
        }

        // Vizinhas no tempo: intervalo e quanto a cena mudou.
        let timeline = photos.indices.sorted { lhs, rhs in
            switch (photos[lhs].captureDate, photos[rhs].captureDate) {
            case let (a?, b?): return a == b ? lhs < rhs : a < b
            case (nil, nil): return lhs < rhs
            case (nil, _): return false
            case (_, nil): return true
            }
        }
        var gapBefore = [Double](repeating: farGap, count: count)
        var gapAfter = [Double](repeating: farGap, count: count)
        var neighborDistance = [Double](repeating: 9, count: count)
        for position in timeline.indices.dropFirst() {
            let previous = timeline[position - 1]
            let index = timeline[position]
            if let a = photos[previous].captureDate, let b = photos[index].captureDate {
                let gap = log1p(min(abs(b.timeIntervalSince(a)), 3600))
                gapBefore[index] = gap
                gapAfter[previous] = gap
            }
            if let fa = photos[previous].featurePrint, let fb = photos[index].featurePrint, fa.count == fb.count, !fa.isEmpty {
                let distance = Stats.euclideanDistance(fa, fb)
                neighborDistance[index] = min(neighborDistance[index], distance)
                neighborDistance[previous] = min(neighborDistance[previous], distance)
            }
        }

        var result: [String: [Double]] = [:]
        for (index, photo) in photos.enumerated() {
            guard let decision = decisions[photo.id] else { continue }
            let group = context.group(for: photo)
            let found = Set(decision.allReasons)
            var row: [Double] = []
            row.reserveCapacity(names.count)
            row.append(decision.score)
            row.append(percentile[index])
            row.append(decision.verdict == .keep ? 1 : 0)
            for reason in reasons { row.append(found.contains(reason) ? 1 : 0) }

            let focus = photo.focusScore(.eyes)
            row.append(focus ?? -1)
            if let focus, let stats = context.focusStats[group] ?? context.focusStats[""] {
                row.append(Stats.clamp((focus - stats.center) / stats.spread, -8, 8))
            } else {
                row.append(-9)
            }
            let logSharpness = context.logSharpness[index]
            if let stats = context.sharpnessStats[group] ?? context.sharpnessStats[""] {
                row.append(Stats.clamp((logSharpness - stats.center) / stats.spread, -8, 8))
            } else {
                row.append(Stats.clamp((logSharpness - context.center) / context.spread, -8, 8))
            }
            row.append(logSharpness)

            let faces = photo.prominentFaces()
            let largest = faces.max { $0.bounds.width < $1.bounds.width }
            row.append(Double(min(faces.count, 6)))
            row.append(largest?.bounds.width ?? 0)
            let openness = faces.compactMap(\.eyeOpenness).min()
            row.append(openness ?? -1)
            if let openness, let typical = context.typicalOpenness, typical > 0 {
                row.append(min(openness / typical, 4))
            } else {
                row.append(-1)
            }
            row.append(faces.compactMap(\.smile).max() ?? -1)
            let expressions = faces.map { ExpressionScorer.assess($0, typicalOpenness: context.typicalOpenness, thresholds: thresholds) }
            row.append(expressions.isEmpty ? -1 : expressions.map(\.score).reduce(0, +) / Double(expressions.count))
            row.append(expressions.contains(where: \.isAwkward) ? 1 : 0)
            row.append(largest?.yaw.map { abs($0) } ?? -1)
            row.append(largest?.captureQuality ?? -1)
            row.append(largest?.touchesFrameEdge == true ? 1 : 0)

            row.append(photo.exposure.meanLuma)
            row.append(photo.exposure.highlightClip)
            row.append(photo.exposure.shadowClip)
            row.append(photo.keyLuma)
            row.append(photo.subject?.highlightClip ?? -1)

            row.append(photo.aestheticScore ?? -2)
            row.append(photo.isUtility.map { $0 ? 1 : 0 } ?? -1)
            row.append(photo.peopleCount.map { Double(min($0, 30)) } ?? -1)
            row.append(photo.handsRaised.map { Double(min($0, 10)) } ?? -1)

            row.append(sequenceSize[index])
            row.append(sequenceRank[index])
            row.append(sequenceGap[index])
            row.append(decision.sequenceID == nil || decision.isSequencePick ? 1 : 0)
            row.append(fullFocusGap[index])

            row.append(gapBefore[index])
            row.append(gapAfter[index])
            row.append(photo.iso.map { log2(max($0, 50)) } ?? -1)
            row.append(photo.shutterSeconds.map { log2(max($0, 1.0 / 16000)) } ?? -30)
            row.append(photo.subject?.coverage ?? -1)
            row.append(largest?.mouthOpenness ?? -1)
            row.append(neighborDistance[index])
            result[photo.id] = row
        }
        return result
    }
}

/// O seu jeito de escolher, aprendido com as fotos que você revisou.
public struct SelectionModel: Codable, Equatable, Sendable {
    public var ensemble: TreeEnsemble
    /// Chance mínima de você manter a foto para o app manter.
    public var threshold: Double
    /// Perto do limite (± margem) o app fica com o que as regras decidiram.
    public var margin: Double
    public var featureVersion: Int
    /// Fotos revisadas usadas no treino.
    public var labels: Int
    public var kept: Int
    public var rejected: Int
    /// Acerto em fotos que ficaram fora do treino (validação cruzada).
    public var accuracy: Double
    /// Acerto das regras nas mesmas fotos.
    public var rulesAccuracy: Double
    public var trainedAt: Date

    public init(ensemble: TreeEnsemble, threshold: Double, margin: Double, featureVersion: Int = SelectionFeatures.version, labels: Int, kept: Int, rejected: Int, accuracy: Double, rulesAccuracy: Double, trainedAt: Date = Date()) {
        self.ensemble = ensemble
        self.threshold = threshold
        self.margin = margin
        self.featureVersion = featureVersion
        self.labels = labels
        self.kept = kept
        self.rejected = rejected
        self.accuracy = accuracy
        self.rulesAccuracy = rulesAccuracy
        self.trainedAt = trainedAt
    }

    /// Chance (0–1) de você manter a foto.
    public func keepChance(_ features: [Double]) -> Double {
        Stats.clamp(ensemble.predict(features), 0, 1)
    }

    public func verdict(chance: Double, rules: Verdict) -> Verdict {
        Self.combine(chance: chance, rules: rules, threshold: threshold, margin: margin)
    }

    static func combine(chance: Double, rules: Verdict, threshold: Double, margin: Double) -> Verdict {
        if chance >= threshold + margin { return .keep }
        if chance < threshold - margin { return .reject }
        return rules
    }
}

/// Aprende a selecionar como você com as fotos que você revisou (manter ou
/// rejeitar), em todos os eventos do perfil.
public enum SelectionLearning {
    /// Uma foto revisada.
    public struct Sample: Sendable {
        public var features: [Double]
        public var keep: Bool
        /// O que as regras decidiram.
        public var rules: Verdict
        /// Bloco de fotos vizinhas no tempo (a validação separa blocos inteiros,
        /// para uma foto da rajada não "ensinar" a vizinha).
        public var block: Int

        public init(features: [Double], keep: Bool, rules: Verdict, block: Int) {
            self.features = features
            self.keep = keep
            self.rules = rules
            self.block = block
        }
    }

    public enum Outcome: Equatable, Sendable {
        /// Poucas fotos revisadas (ou quase todas com a mesma escolha).
        case notEnough(labels: Int, kept: Int, rejected: Int)
        /// O aprendido ainda não acerta mais que as regras.
        case notBetter(labels: Int, accuracy: Double, rulesAccuracy: Double)
        case trained(SelectionModel)
    }

    public static let minimumLabels = 80
    public static let minimumPerClass = 15
    static let blockSize = 40
    static let folds = 5
    public static let defaultParameters = TreeEnsemble.Parameters(rounds: 120, depth: 4, learningRate: 0.08, minLeaf: 10, subsample: 0.8, bins: 32, l2: 2)

    /// As fotos que você revisou em cada evento (com análise).
    public static func samples(from sessions: [ImportSession]) -> [Sample] {
        var samples: [Sample] = []
        var block = 0
        for session in sessions {
            let reviewed = session.photos.filter { $0.override != nil && $0.analysis != nil }
            guard !reviewed.isEmpty else { continue }
            let features = SelectionFeatures.extract(session.photos.compactMap(\.analysis))
            let ordered = reviewed.sorted { lhs, rhs in
                switch (lhs.analysis?.captureDate, rhs.analysis?.captureDate) {
                case let (a?, b?): return a == b ? lhs.id < rhs.id : a < b
                case (nil, nil): return lhs.id < rhs.id
                case (nil, _): return false
                case (_, nil): return true
                }
            }
            var position = 0
            for photo in ordered {
                guard let override = photo.override, let row = features[photo.id] else { continue }
                if position > 0, position % blockSize == 0 { block += 1 }
                position += 1
                samples.append(Sample(features: row, keep: override == .keep, rules: photo.decision?.rulesVerdict ?? .keep, block: block))
            }
            block += 1
        }
        return samples
    }

    /// Treina e confere em fotos que ficaram fora do treino. Só devolve um
    /// modelo quando ele acerta mais que as regras.
    public static func train(_ samples: [Sample], parameters: TreeEnsemble.Parameters = defaultParameters, seed: UInt64 = 7, now: Date = Date()) -> Outcome {
        let kept = samples.filter(\.keep).count
        let rejected = samples.count - kept
        let blocks = Array(Set(samples.map(\.block))).sorted()
        let foldCount = min(folds, blocks.count)
        guard samples.count >= minimumLabels, kept >= minimumPerClass, rejected >= minimumPerClass, foldCount >= 2 else {
            return .notEnough(labels: samples.count, kept: kept, rejected: rejected)
        }

        // Blocos sorteados (sempre do mesmo jeito) entre as partes da validação.
        var generator = SplitMix64(seed: seed)
        var foldOf: [Int: Int] = [:]
        for (position, block) in blocks.shuffled(using: &generator).enumerated() { foldOf[block] = position % foldCount }

        var outOfFold = [Double](repeating: 0.5, count: samples.count)
        for fold in 0..<foldCount {
            let training = samples.indices.filter { foldOf[samples[$0].block] != fold }
            let testing = samples.indices.filter { foldOf[samples[$0].block] == fold }
            guard !training.isEmpty, !testing.isEmpty else { continue }
            let model = TreeEnsemble.fit(rows: training.map { samples[$0].features }, targets: training.map { samples[$0].keep ? 1 : 0 }, parameters: parameters, seed: seed &+ UInt64(fold + 1))
            for index in testing { outOfFold[index] = Stats.clamp(model.predict(samples[index].features), 0, 1) }
        }

        let rulesCorrect = samples.filter { ($0.rules == .keep) == $0.keep }.count
        let rulesAccuracy = Double(rulesCorrect) / Double(samples.count)

        // Limite e margem que mais acertam. No empate: limite mais perto do
        // meio e margem menor.
        var best = (threshold: 0.5, margin: 0.0, correct: -1)
        for step in 0...20 {
            let threshold = 0.30 + Double(step) * 0.02
            for margin in [0.0, 0.05, 0.1, 0.15, 0.2, 0.3] {
                var correct = 0
                for (index, sample) in samples.enumerated() {
                    let verdict = SelectionModel.combine(chance: outOfFold[index], rules: sample.rules, threshold: threshold, margin: margin)
                    if (verdict == .keep) == sample.keep { correct += 1 }
                }
                let better = correct > best.correct
                    || (correct == best.correct && (abs(threshold - 0.5), margin) < (abs(best.threshold - 0.5), best.margin))
                if better { best = (threshold, margin, correct) }
            }
        }
        let accuracy = Double(best.correct) / Double(samples.count)
        guard accuracy >= rulesAccuracy + 0.01 else {
            return .notBetter(labels: samples.count, accuracy: accuracy, rulesAccuracy: rulesAccuracy)
        }
        let ensemble = TreeEnsemble.fit(rows: samples.map(\.features), targets: samples.map { $0.keep ? 1 : 0 }, parameters: parameters, seed: seed)
        return .trained(SelectionModel(
            ensemble: ensemble,
            threshold: (best.threshold * 100).rounded() / 100,
            margin: best.margin,
            featureVersion: SelectionFeatures.version,
            labels: samples.count,
            kept: kept,
            rejected: rejected,
            accuracy: accuracy,
            rulesAccuracy: rulesAccuracy,
            trainedAt: now
        ))
    }

    /// Decide como você decidiria. `decisions` são as das regras (com os
    /// ajustes do evento), recém-calculadas. Quando o app não tem certeza,
    /// fica o que as regras decidiram. Devolve quantas decisões mudaram.
    @discardableResult
    public static func apply(_ model: SelectionModel, to decisions: inout [String: CullDecision], photos: [PhotoAnalysis]) -> Int {
        guard model.featureVersion == SelectionFeatures.version, !photos.isEmpty else { return 0 }
        let features = SelectionFeatures.extract(photos)
        var changed = 0
        for (id, row) in features {
            guard var decision = decisions[id] else { continue }
            let chance = model.keepChance(row)
            decision.keepChance = chance
            let verdict = model.verdict(chance: chance, rules: decision.verdict)
            if verdict != decision.verdict {
                decision.ruleVerdict = decision.verdict
                if verdict == .reject {
                    decision.rejectReasons = [.learned]
                    decision.isHighlight = false
                    decision.isSequencePick = false
                } else {
                    decision.flags += decision.rejectReasons
                    decision.rejectReasons = []
                }
                decision.verdict = verdict
                changed += 1
            }
            decisions[id] = decision
        }
        return changed
    }
}
