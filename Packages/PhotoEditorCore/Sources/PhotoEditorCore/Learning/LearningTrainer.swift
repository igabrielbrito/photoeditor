import Foundation

/// Erros médios de um método de pré-edição, medidos nas suas próprias fotos.
public struct LearningMetrics: Codable, Equatable, Sendable {
    /// Fração das fotos em que o preset escolhido foi o mesmo que você usou.
    public var presetAccuracy: Double?
    public var presetCompared: Int
    /// Erro médio de exposição, em EV.
    public var exposureError: Double?
    /// Erro médio de temperatura, em Kelvin (só fotos coloridas).
    public var temperatureError: Double?
    /// O mesmo erro em mired, a escala em que o olho percebe a cor
    /// (10 mired ≈ 150 K a 3200 K, ≈ 300 K a 5500 K).
    public var temperatureMiredError: Double?
    public var tintError: Double?
    /// Fração das fotos em que acertou se você usaria Denoise.
    public var denoiseAccuracy: Double?
    /// Fração das fotos em que acertou se você deixaria em P&B.
    public var monochromeAccuracy: Double?
    /// Erro médio de outros ajustes (Contraste, Realces…).
    public var parameterErrors: [String: Double]
    /// Nota combinada (menor = melhor).
    public var score: Double

    public init(presetAccuracy: Double? = nil, presetCompared: Int = 0, exposureError: Double? = nil, temperatureError: Double? = nil, tintError: Double? = nil, denoiseAccuracy: Double? = nil, monochromeAccuracy: Double? = nil, parameterErrors: [String: Double] = [:], score: Double = 0) {
        self.presetAccuracy = presetAccuracy
        self.presetCompared = presetCompared
        self.exposureError = exposureError
        self.temperatureError = temperatureError
        self.tintError = tintError
        self.denoiseAccuracy = denoiseAccuracy
        self.monochromeAccuracy = monochromeAccuracy
        self.parameterErrors = parameterErrors
        self.score = score
    }
}

/// Resultado de "Treinar e avaliar": quanto cada método acerta nas suas fotos.
public struct LearningReport: Codable, Equatable, Sendable {
    public struct MethodResult: Codable, Equatable, Sendable {
        public var method: PredictionMethod
        public var metrics: LearningMetrics
    }

    public struct PresetResult: Codable, Equatable, Sendable {
        public var presetID: String
        public var name: String
        public var count: Int
        public var correct: Int
        public var accuracy: Double { count > 0 ? Double(correct) / Double(count) : 0 }
    }

    public var createdAt: Date
    public var exampleCount: Int
    public var evaluatedCount: Int
    public var folds: Int
    /// A avaliação separou as fotos por evento (mais realista).
    public var groupedByEvent: Bool
    public var eventCount: Int
    /// Fotos em que nenhum dos seus presets foi reconhecido.
    public var unrecognizedPresetCount: Int
    /// Só o preset padrão, sem aprendizado (para comparação).
    public var baseline: LearningMetrics
    public var results: [MethodResult]
    public var bestMethod: PredictionMethod
    public var perPreset: [PresetResult]
    public var weights: NeighborWeights
    public var modelTrained: Bool
    /// Fotos de exemplo com a análise nova (assunto, cor, cena).
    public var deepExampleCount: Int?
    /// Fotos de exemplo em P&B.
    public var monochromeExampleCount: Int?
    /// Correções aprendidas sobre as fotos parecidas (erro antes e depois, por ajuste).
    public var corrections: [CorrectionResult]?
    /// O que o app aprendeu sobre cada câmera e lente.
    public var equipment: [EquipmentInsight]?
    /// Fotos de exemplo com a análise da 0.4 (lente, abertura, luz, névoa):
    /// sem ela, a correção por câmera e lente não tem como aprender.
    public var currentExampleCount: Int?
    /// Quanto o treino levou, em segundos.
    public var duration: Double?
    /// Como a precisão foi medida (ver `currentMeasurement`; nil = até a 0.10).
    public var measurement: Int?

    /// 2: o resultado final, com o evento editado inteiro. Até a 0.10 era só a
    /// primeira etapa da conta, foto por foto.
    public static let currentMeasurement = 2
    public var isOutdated: Bool { (measurement ?? 1) < Self.currentMeasurement }

    /// Acerto em cada estilo do perfil.
    public var styles: [StyleResult]?
    /// Pares de presets que o app troca (o que você usou → o que ele escolheu).
    public var confusions: [PresetConfusion]?
    /// Só os eventos mais recentes (o seu estilo de hoje).
    public var recent: LearningMetrics?
    public var recentEventCount: Int?

    public struct StyleResult: Codable, Equatable, Sendable {
        public var styleID: UUID
        public var name: String
        public var metrics: LearningMetrics
    }

    public struct PresetConfusion: Codable, Equatable, Sendable {
        public var actualID: String
        public var actualName: String
        public var predictedID: String
        public var predictedName: String
        public var count: Int
        /// Os dois presets são quase iguais (o erro quase não aparece na foto).
        public var nearlyEqual: Bool
    }

    public struct CorrectionResult: Codable, Equatable, Sendable {
        public var key: String
        public var kind: ResidualCorrector.Kind
        public var errorBefore: Double
        public var errorAfter: Double
        public var improvement: Double { errorBefore > 0 ? 1 - errorAfter / errorBefore : 0 }
    }

    public func metrics(for method: PredictionMethod) -> LearningMetrics? {
        results.first(where: { $0.method == method })?.metrics
    }

    public var best: LearningMetrics? { metrics(for: bestMethod) }
}

public struct LearningOutcome: Sendable {
    public var report: LearningReport
    public var model: TrainedModel?
    public var weights: NeighborWeights
    /// Correção por câmera, lente e luz sobre as fotos parecidas.
    public var corrector: ResidualCorrector?
}

/// Calibra a comparação, treina o modelo e mede a precisão de cada método
/// com validação cruzada: separa parte das suas fotos, prevê os ajustes
/// delas sem olhar a resposta e compara com o que você fez.
public enum LearningTrainer {
    public static let minimumExamples = 20

    static let reportedParameters = ["Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012", "Clarity2012", "Texture", "Dehaze", "Vibrance", "Saturation", "Sharpness"]

    public static func run(
        examples allExamples: [ExampleRecord],
        presets: [LightroomPreset],
        settings: EditingSettings,
        maxEvaluationExamples: Int = 1200,
        calibrate: Bool = true,
        now: Date = Date(),
        context: PlanningContext = .neutral,
        printRevision: Int = FeaturePrint.revision,
        progress: (String, Double) -> Void = { _, _ in }
    ) -> LearningOutcome? {
        let allExamples = PresetMatcher.rematch(allExamples, presets: presets)
        let usable = comparable(allExamples, revision: printRevision)
        guard usable.count >= minimumExamples else { return nil }

        // Amostra para a avaliação (o modelo final usa tudo).
        let sample = pick(usable, limit: maxEvaluationExamples)
        let n = sample.count
        // Cada foto com o número dela: o nome do arquivo pode repetir de um evento para outro.
        let photos = sample.enumerated().map { index, example in
            var photo = example.analysis
            photo.id = String(index)
            return photo
        }
        let layout = scenes(of: sample, photos: photos)
        let folds = makeFolds(sample, scenes: layout.flatMap(\.scenes))
        let foldOf = folds.assignment

        progress("Comparando suas fotos", 0.05)
        let distances = featureDistances(sample) { fraction in progress("Comparando suas fotos", 0.05 + 0.25 * fraction) }

        var evaluationSettings = settings
        evaluationSettings.enabled = true
        evaluationSettings.learnFromExamples = true
        evaluationSettings.minimumExamples = 1
        evaluationSettings.suggestDenoise = true
        // As sugestões e o recorte não entram na conta.
        evaluationSettings.doubleCheck = false
        evaluationSettings.cropping = .off
        let hasBothColorKinds = sample.contains(where: \.isMonochrome) && sample.contains(where: { !$0.isMonochrome })
        let deepShare = Double(sample.filter(\.hasDeepAnalysis).count) / Double(max(n, 1))

        var evaluationContext = context
        evaluationContext.now = now
        evaluationContext.eventID = nil
        evaluationContext.styleOverride = nil
        let typicality = ExampleWeighting.typicality(sample)
        let styleOf: [UUID?] = sample.map { context.styleBook.isActive ? context.styleID(of: $0) : nil }
        let recentFlags = recentEvents(sample)
        // Tipo de cena calculado uma vez (a calibração compara todas as fotos muitas vezes).
        let kinds = photos.map { $0.sceneLabels != nil ? SceneClassifier.assess($0) : nil }

        // As fotos parecidas de cada uma, só entre as que ficaram fora da parte dela.
        func nearest(_ weights: NeighborWeights) -> [[Neighbor]] {
            var plannerSettings = evaluationSettings
            plannerSettings.neighborWeights = weights
            let planner = EditPlanner(presets: presets, examples: [], settings: plannerSettings, context: evaluationContext, typicality: typicality)
            return (0..<n).map { neighbors($0, sample: sample, photos: photos, scenes: kinds, distances: distances, foldOf: foldOf, planner: planner) }
        }
        // A primeira etapa da conta: cada foto sozinha, pela semelhança.
        func firstStep(_ weights: NeighborWeights, _ nearby: [[Neighbor]]) -> [EditPlan?] {
            var plannerSettings = evaluationSettings
            plannerSettings.neighborWeights = weights
            let planner = EditPlanner(presets: presets, examples: [], settings: plannerSettings, context: evaluationContext, typicality: typicality)
            return (0..<n).map { planner.planFromExamples(photos[$0], method: .neighbors, neighbors: nearby[$0]) }
        }
        func calibrationScore(_ weights: NeighborWeights) -> Double {
            var evaluation = Evaluation(countMonochrome: hasBothColorKinds)
            for (i, plan) in firstStep(weights, nearest(weights)).enumerated() {
                if let plan { evaluation.add(plan: plan, actual: sample[i]) }
            }
            return evaluation.metrics.score
        }

        // O P&B das regras de cena, como o app escolheria sem ver a parte medida.
        let monochromeOf = (0..<folds.count).map { fold in
            Monochrome.preferredPreset(presets: presets, examples: (0..<n).filter { foldOf[$0] != fold }.map { sample[$0] }, configuredID: settings.sceneRules.monochromePresetID)?.id
        }
        // O resultado final, do jeito que chega ao Lightroom: cada evento é
        // editado inteiro (cenas, P&B, temperatura e exposição alinhadas) só
        // com o que o app aprendeu nas outras partes.
        func finalResult(_ method: PredictionMethod, _ weights: NeighborWeights, _ nearby: [[Neighbor]], corrections: [[String: Double]] = [], models: [TrainedModel?] = []) -> Evaluation {
            var evaluation = Evaluation(countMonochrome: hasBothColorKinds)
            for fold in 0..<folds.count {
                var plannerSettings = evaluationSettings
                plannerSettings.neighborWeights = weights
                plannerSettings.method = method
                plannerSettings.sceneRules.monochromePresetID = monochromeOf[fold]
                var planner = EditPlanner(presets: presets, examples: [], settings: plannerSettings, model: models.isEmpty ? nil : models[fold], context: evaluationContext, typicality: typicality)
                for event in layout {
                    let scenes = event.scenes.map { $0.filter { foldOf[$0] == fold } }.filter { !$0.isEmpty }
                    let members = scenes.flatMap { $0 }
                    guard !members.isEmpty else { continue }
                    planner.prepared = EditPlanner.Prepared(
                        neighbors: Dictionary(uniqueKeysWithValues: members.map { (photos[$0].id, nearby[$0]) }),
                        corrections: corrections.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: members.map { (photos[$0].id, corrections[$0]) })
                    )
                    let plans = planner.planAll(members.map { photos[$0] }, groups: scenes.map { $0.map { photos[$0].id } })
                    for i in members {
                        if let plan = plans[photos[i].id] { evaluation.add(plan: plan, actual: sample[i], style: styleOf[i], recent: recentFlags.flags[i]) }
                    }
                }
            }
            return evaluation
        }

        // 1. Calibração dos pesos da semelhança (descida coordenada).
        var weights = settings.neighborWeights
        if calibrate && n >= 40 {
            var bestScore = calibrationScore(weights)
            var grids: [(WritableKeyPath<NeighborWeights, Double>?, WritableKeyPath<NeighborWeights, Int>?, [Double])] = [
                (nil, \NeighborWeights.neighbors, [3, 5, 7, 9, 13, 19]),
                (\NeighborWeights.iso, nil, [0, 0.04, 0.08, 0.16, 0.32]),
                (\NeighborWeights.luma, nil, [0, 0.6, 1.2, 2.4, 4.8]),
                (\NeighborWeights.whiteBalance, nil, [0, 1.0 / 400, 1.0 / 200, 1.0 / 150, 1.0 / 100, 1.0 / 50])
            ]
            // Pesos novos só fazem diferença quando os exemplos têm a análise nova.
            if deepShare >= 0.2 {
                grids += [
                    (\NeighborWeights.subject, nil, [0, 0.4, 0.8, 1.6, 3.2]),
                    (\NeighborWeights.color, nil, [0, 0.3, 0.6, 1.2, 2.4]),
                    (\NeighborWeights.scene, nil, [0, 0.2, 0.4, 0.8, 1.6]),
                    (\NeighborWeights.exposureAdaptation, nil, [0, 0.25, 0.5, 0.75, 1])
                ]
            }
            let steps = Double(grids.reduce(0) { $0 + $1.2.count } * 2)
            var done = 0.0
            for _ in 0..<2 {
                for (doublePath, intPath, values) in grids {
                    for value in values {
                        done += 1
                        progress("Calibrando a comparação", 0.3 + 0.3 * done / steps)
                        var candidate = weights
                        if let doublePath { candidate[keyPath: doublePath] = value }
                        if let intPath { candidate[keyPath: intPath] = Int(value) }
                        guard candidate != weights else { continue }
                        let score = calibrationScore(candidate)
                        if score < bestScore - 1e-9 {
                            weights = candidate
                            bestScore = score
                        }
                    }
                }
            }
        }
        var nearby = nearest(weights)
        var bestNeighbors = finalResult(.neighbors, weights, nearby)
        if weights != settings.neighborWeights {
            // A calibração olha uma etapa só: fica se o resultado final também melhorar.
            let previous = nearest(settings.neighborWeights)
            let before = finalResult(.neighbors, settings.neighborWeights, previous)
            if before.metrics.score <= bestNeighbors.metrics.score {
                (weights, nearby, bestNeighbors) = (settings.neighborWeights, previous, before)
            }
        }

        // 1b. Correção por câmera, lente e luz, treinada nas diferenças entre a
        // previsão das fotos parecidas e o que você fez.
        var corrector: ResidualCorrector?
        var equipment: [EquipmentInsight] = []
        if n >= CorrectorTrainer.minimumExamples {
            progress("Aprendendo câmeras e lentes", 0.6)
            let training = CorrectorTrainer.train(examples: sample, predictions: firstStep(weights, nearby).map { $0?.settings }, folds: foldOf, foldCount: folds.count, now: now)
            if let trained = training.corrector {
                let corrected = finalResult(.neighbors, weights, nearby, corrections: training.crossValidated)
                // Só fica com a correção se o resultado final melhorar.
                if corrected.metrics.score < bestNeighbors.metrics.score {
                    bestNeighbors = corrected
                    corrector = trained
                    equipment = training.insights
                }
            }
        }

        // 2. Modelo treinado: um para cada parte, sem as fotos dela.
        let models = (0..<folds.count).map { fold -> TrainedModel? in
            progress("Treinando o modelo", 0.6 + 0.25 * Double(fold) / Double(max(folds.count, 1)))
            let others = (0..<n).filter { foldOf[$0] != fold }.map { sample[$0] }
            return TrainedModel.train(examples: others, presets: presets, now: now, sampleWeight: { sampleWeight($0, context: evaluationContext, typicality: typicality) })
        }

        // 3. O resultado final de cada método.
        progress(folds.grouped ? "Medindo em eventos que ficaram fora do treino" : "Medindo o resultado", 0.86)
        var evaluations: [(method: PredictionMethod, evaluation: Evaluation)] = [(.neighbors, bestNeighbors)]
        if models.contains(where: { $0 != nil }) {
            evaluations.append((.model, finalResult(.model, weights, nearby, models: models)))
            evaluations.append((.combined, finalResult(.combined, weights, nearby, models: models)))
        }
        let results = evaluations.map { LearningReport.MethodResult(method: $0.method, metrics: $0.evaluation.metrics) }
        let (best, bestEvaluation) = evaluations.min { $0.evaluation.metrics.score < $1.evaluation.metrics.score } ?? (.neighbors, bestNeighbors)

        // Para comparar: só o preset padrão, sem aprendizado.
        var baselineSettings = evaluationSettings
        baselineSettings.harmonizeExposure = false
        baselineSettings.harmonizeWhiteBalance = false
        let baselinePlanner = EditPlanner(presets: presets, examples: [], settings: baselineSettings)
        var baseline = Evaluation(countMonochrome: hasBothColorKinds)
        for i in 0..<n {
            baseline.add(plan: baselinePlanner.planFromPreset(photos[i], batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)), actual: sample[i])
        }

        // 4. Modelo final com todos os exemplos.
        progress("Treinando o modelo final", 0.92)
        let finalTypicality = ExampleWeighting.typicality(usable)
        let finalModel = TrainedModel.train(examples: usable, presets: presets, now: now, sampleWeight: { sampleWeight($0, context: evaluationContext, typicality: finalTypicality) })

        let names = Dictionary(presets.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let perPreset = bestEvaluation.perPreset
            .map { LearningReport.PresetResult(presetID: $0.key, name: names[$0.key] ?? "Preset", count: $0.value.count, correct: $0.value.correct) }
            .sorted { ($1.count, $0.name, $0.presetID) < ($0.count, $1.name, $1.presetID) }
        let presetsByID = Dictionary(presets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let confusions = bestEvaluation.confusions
            .compactMap { pair, count -> LearningReport.PresetConfusion? in
                let parts = pair.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2, count >= 2 else { return nil }
                return LearningReport.PresetConfusion(
                    actualID: parts[0], actualName: names[parts[0]] ?? "Preset",
                    predictedID: parts[1], predictedName: names[parts[1]] ?? "Preset",
                    count: count,
                    nearlyEqual: PresetSimilarity.nearlyEqual(presetsByID[parts[0]], presetsByID[parts[1]])
                )
            }
            .sorted { ($1.count, $0.actualName, $0.predictedName) < ($0.count, $1.actualName, $1.predictedName) }
        let styleResults: [LearningReport.StyleResult] = context.styleBook.isActive
            ? context.styleBook.styles.compactMap { style in
                guard let tally = bestEvaluation.byStyle[style.id], tally.presetTotal + tally.exposureCount > 0 else { return nil }
                return LearningReport.StyleResult(styleID: style.id, name: style.name, metrics: tally.metrics)
            }
            : []

        var report = LearningReport(
            createdAt: now,
            exampleCount: allExamples.count,
            evaluatedCount: n,
            folds: folds.count,
            groupedByEvent: folds.grouped,
            eventCount: Set(sample.compactMap(\.source)).count,
            unrecognizedPresetCount: usable.filter { $0.presetID == nil }.count,
            baseline: baseline.metrics,
            results: results,
            bestMethod: best,
            perPreset: perPreset,
            weights: weights,
            modelTrained: finalModel != nil,
            deepExampleCount: usable.filter(\.hasDeepAnalysis).count,
            monochromeExampleCount: usable.filter(\.isMonochrome).count,
            corrections: corrector?.heads.map { LearningReport.CorrectionResult(key: $0.key, kind: $0.kind, errorBefore: $0.errorBefore, errorAfter: $0.errorAfter) },
            equipment: equipment.isEmpty ? nil : equipment,
            currentExampleCount: usable.filter(\.hasCurrentAnalysis).count
        )
        report.measurement = LearningReport.currentMeasurement
        report.styles = styleResults.isEmpty ? nil : styleResults
        report.confusions = confusions.isEmpty ? nil : Array(confusions.prefix(8))
        if recentFlags.eventCount > 0, let recent = bestEvaluation.recentTally, recent.exposureCount > 0 {
            report.recent = recent.metrics
            report.recentEventCount = recentFlags.eventCount
        }
        progress("Pronto", 1)
        return LearningOutcome(report: report, model: finalModel, weights: weights, corrector: corrector)
    }

    // MARK: - Partes da validação cruzada

    struct Folds {
        var assignment: [Int]
        var count: Int
        var grouped: Bool
    }

    /// As fotos de exemplo que se comparam entre si e com as fotos novas: as
    /// que têm a impressão digital que este Mac faz (em geral, todas). Se forem
    /// poucas, o maior grupo com a mesma conta.
    static func comparable(_ examples: [ExampleRecord], revision: Int = FeaturePrint.revision) -> [ExampleRecord] {
        let current = examples.filter { $0.hasPrint(revision: revision) }
        if current.count >= minimumExamples { return current }
        let kinds = examples.map { $0.featurePrint.isEmpty ? "" : "\($0.knownPrintRevision)/\($0.featurePrint.count)" }
        let counts = Dictionary(kinds.filter { !$0.isEmpty }.map { ($0, 1.0) }, uniquingKeysWith: +)
        guard let largest = counts.highest?.key else { return [] }
        return zip(examples, kinds).filter { $0.1 == largest }.map(\.0)
    }

    /// As cenas de cada evento (posições em `examples`), em ordem fixa.
    static func scenes(of examples: [ExampleRecord], photos: [PhotoAnalysis]) -> [(source: String, scenes: [[Int]])] {
        Dictionary(grouping: examples.indices, by: { examples[$0].source ?? "" })
            .sorted { $0.key < $1.key }
            .map { source, members in
                let shots = members.map { index -> PhotoAnalysis in
                    var photo = photos[index]
                    photo.id = String(index)
                    return photo
                }
                return (source, EditPlanner.sceneGroups(shots).map { $0.compactMap { Int($0) } })
            }
    }

    /// Até `limit` fotos, sorteando cenas inteiras: assim a medida também vale
    /// para o que o app alinha entre as fotos da mesma cena.
    static func pick(_ examples: [ExampleRecord], limit: Int) -> [ExampleRecord] {
        guard examples.count > limit else { return examples }
        var generator = SplitMix64(seed: 7)
        var chosen: [Int] = []
        for scene in scenes(of: examples, photos: examples.map(\.analysis)).flatMap(\.scenes).shuffled(using: &generator) {
            guard chosen.count < limit else { break }
            chosen += scene.prefix(limit - chosen.count)
        }
        return chosen.sorted().map { examples[$0] }
    }

    /// Separa as fotos em partes. Com 3 eventos ou mais (ou 2 com bastante
    /// foto), cada evento fica inteiro numa parte: o app é medido em eventos
    /// que não viu. Com um evento só, cada cena fica inteira numa parte, para
    /// uma foto não ser medida com a vizinha dela.
    static func makeFolds(_ examples: [ExampleRecord], scenes: [[Int]]? = nil, maximum: Int = 5) -> Folds {
        let sources = Dictionary(grouping: examples.indices, by: { examples[$0].source ?? "" })
        let events = sources.filter { !$0.key.isEmpty && $0.value.count >= 3 }
        let grouped = events.count >= 3 || (events.count == 2 && events.values.allSatisfy { $0.count >= minimumExamples })
        let foldCount = min(maximum, grouped ? events.count : max(2, examples.count / 4))

        var units: [[Int]]
        if grouped {
            // Maiores eventos primeiro, sempre na parte menor (equilibra).
            units = sources.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.value)
        } else {
            units = scenes ?? []
            // Poucas cenas, ou uma que é quase tudo: separa foto por foto.
            if units.count < foldCount * 2 || (units.map(\.count).max() ?? 0) * 2 > examples.count { units = examples.indices.map { [$0] } }
            var generator = SplitMix64(seed: 11)
            units.shuffle(using: &generator)
        }
        var assignment = [Int](repeating: 0, count: examples.count)
        var sizes = [Int](repeating: 0, count: foldCount)
        for unit in units {
            let fold = sizes.enumerated().min { $0.element < $1.element }!.offset
            for index in unit { assignment[index] = fold }
            sizes[fold] += unit.count
        }
        return Folds(assignment: assignment, count: foldCount, grouped: grouped)
    }

    /// Distâncias entre as "impressões digitais" de todas as fotos (n × n).
    static func featureDistances(_ examples: [ExampleRecord], progress: (Double) -> Void) -> [Float] {
        let n = examples.count
        var result = [Float](repeating: 0, count: n * n)
        for i in 0..<n {
            if i % 50 == 0 { progress(Double(i) / Double(n)) }
            for j in (i + 1)..<n {
                let distance = Float(Stats.euclideanDistance(examples[i].featurePrint, examples[j].featurePrint))
                result[i * n + j] = distance
                result[j * n + i] = distance
            }
        }
        return result
    }

    static func neighbors(_ i: Int, sample: [ExampleRecord], photos: [PhotoAnalysis], scenes: [SceneAssessment?], distances: [Float], foldOf: [Int], planner: EditPlanner) -> [Neighbor] {
        let n = sample.count
        var scored: [(ExampleRecord, Double)] = []
        scored.reserveCapacity(n)
        for j in 0..<n where foldOf[j] != foldOf[i] {
            scored.append((sample[j], planner.distance(photos[i], sample[j], featureDistance: Double(distances[i * n + j]), photoScene: scenes[i], exampleScene: scenes[j])))
        }
        return planner.weightedNearest(scored, photo: photos[i], k: planner.settings.neighborWeights.neighbors)
    }

    /// Peso de um exemplo no treino do modelo: recência × quão típico ele é.
    static func sampleWeight(_ example: ExampleRecord, context: PlanningContext, typicality: [String: Double]) -> Double {
        ExampleWeighting.recency(example, context: context) * (typicality[example.id] ?? 1)
    }

    /// Os eventos mais recentes (cerca de um quarto deles, pelo menos 1),
    /// quando há eventos suficientes para separar.
    static func recentEvents(_ examples: [ExampleRecord]) -> (flags: [Bool], eventCount: Int) {
        let bySource = Dictionary(grouping: examples.indices, by: { examples[$0].source ?? "" })
        let events = bySource.filter { !$0.key.isEmpty }
        guard events.count >= 4 else { return ([Bool](repeating: false, count: examples.count), 0) }
        let ordered = events.map { source, indices in (source, indices.map { examples[$0].editDate }.max() ?? .distantPast) }
            .sorted { ($1.1, $0.0) < ($0.1, $1.0) }
        let take = max(1, Int((Double(ordered.count) * 0.25).rounded()))
        let recent = Set(ordered.prefix(take).map(\.0))
        return (examples.map { recent.contains($0.source ?? "") }, take)
    }

    // MARK: - Acumulador de erros

    struct Evaluation {
        /// Conta acertos de P&B (só quando há exemplos dos dois tipos).
        var countMonochrome = false
        var monochromeCorrect = 0, monochromeCount = 0
        var presetCorrect = 0
        var presetTotal = 0
        var exposureSum = 0.0, exposureCount = 0
        var temperatureSum = 0.0, temperatureCount = 0
        var tintSum = 0.0, tintCount = 0
        var denoiseCorrect = 0, denoiseCount = 0
        var parameterSums: [String: Double] = [:]
        var parameterCounts: [String: Int] = [:]
        var perPreset: [String: (count: Int, correct: Int)] = [:]
        var miredSum = 0.0
        /// "usado|escolhido" → vezes.
        var confusions: [String: Int] = [:]
        var byStyle: [UUID: Tally] = [:]
        var recentTally: Tally?

        /// Acerto resumido de um grupo de fotos (um estilo, os eventos recentes).
        struct Tally {
            var presetCorrect = 0, presetTotal = 0
            var exposureSum = 0.0, exposureCount = 0
            var temperatureSum = 0.0, miredSum = 0.0, temperatureCount = 0

            mutating func add(presetCorrect correct: Bool?, exposure: Double, temperature: (kelvin: Double, mired: Double)?) {
                if let correct {
                    presetTotal += 1
                    if correct { presetCorrect += 1 }
                }
                exposureSum += exposure
                exposureCount += 1
                if let temperature {
                    temperatureSum += temperature.kelvin
                    miredSum += temperature.mired
                    temperatureCount += 1
                }
            }

            var metrics: LearningMetrics {
                var result = LearningMetrics()
                result.presetCompared = presetTotal
                if presetTotal > 0 { result.presetAccuracy = Double(presetCorrect) / Double(presetTotal) }
                if exposureCount > 0 { result.exposureError = exposureSum / Double(exposureCount) }
                if temperatureCount > 0 {
                    result.temperatureError = temperatureSum / Double(temperatureCount)
                    result.temperatureMiredError = miredSum / Double(temperatureCount)
                }
                return result
            }
        }

        mutating func add(plan: EditPlan, actual: ExampleRecord, style: UUID? = nil, recent: Bool = false) {
            var presetCorrect: Bool?
            if let actualPreset = actual.presetID {
                presetTotal += 1
                let correct = plan.presetID == actualPreset
                presetCorrect = correct
                if correct { presetCorrect = true; self.presetCorrect += 1 }
                var entry = perPreset[actualPreset] ?? (0, 0)
                entry.count += 1
                if correct { entry.correct += 1 }
                perPreset[actualPreset] = entry
                if !correct, let predicted = plan.presetID { confusions["\(actualPreset)|\(predicted)", default: 0] += 1 }
            }
            let exposureError = abs((plan.settings.double("Exposure2012") ?? 0) - (actual.settings.double("Exposure2012") ?? 0))
            exposureSum += exposureError
            exposureCount += 1
            // Temperatura só nas fotos coloridas (em P&B ela não aparece).
            var temperatureError: (kelvin: Double, mired: Double)?
            if !actual.isMonochrome, let target = actual.settings.double("Temperature"), let predicted = plan.settings.double("Temperature") ?? actual.asShotTemperature, target > 0, predicted > 0 {
                let error = (abs(predicted - target), abs(Stats.mired(predicted) - Stats.mired(target)))
                temperatureSum += error.0
                miredSum += error.1
                temperatureCount += 1
                temperatureError = error
            }
            if let style {
                var tally = byStyle[style] ?? Tally()
                tally.add(presetCorrect: presetCorrect, exposure: exposureError, temperature: temperatureError)
                byStyle[style] = tally
            }
            if recent {
                var tally = recentTally ?? Tally()
                tally.add(presetCorrect: presetCorrect, exposure: exposureError, temperature: temperatureError)
                recentTally = tally
            }
            if let target = actual.settings.double("Tint"), let predicted = plan.settings.double("Tint") ?? actual.asShotTint {
                tintSum += abs(predicted - target)
                tintCount += 1
            }
            if let used = actual.usedDenoise {
                denoiseCount += 1
                if (plan.denoiseSuggested ?? false) == used { denoiseCorrect += 1 }
            }
            if countMonochrome {
                monochromeCount += 1
                if plan.isMonochrome == actual.isMonochrome { monochromeCorrect += 1 }
            }
            for key in LearningTrainer.reportedParameters where actual.settings.values[key] != nil || plan.settings.values[key] != nil {
                parameterSums[key, default: 0] += abs((plan.settings.double(key) ?? 0) - (actual.settings.double(key) ?? 0))
                parameterCounts[key, default: 0] += 1
            }
        }

        var metrics: LearningMetrics {
            var result = LearningMetrics()
            result.presetCompared = presetTotal
            if presetTotal > 0 { result.presetAccuracy = Double(presetCorrect) / Double(presetTotal) }
            if exposureCount > 0 { result.exposureError = exposureSum / Double(exposureCount) }
            if temperatureCount > 0 {
                result.temperatureError = temperatureSum / Double(temperatureCount)
                result.temperatureMiredError = miredSum / Double(temperatureCount)
            }
            if tintCount > 0 { result.tintError = tintSum / Double(tintCount) }
            if denoiseCount > 0 { result.denoiseAccuracy = Double(denoiseCorrect) / Double(denoiseCount) }
            if monochromeCount > 0 { result.monochromeAccuracy = Double(monochromeCorrect) / Double(monochromeCount) }
            for (key, sum) in parameterSums { result.parameterErrors[key] = sum / Double(max(parameterCounts[key] ?? 1, 1)) }
            var score = 0.0
            if let accuracy = result.presetAccuracy { score += (1 - accuracy) }
            if let error = result.exposureError { score += error / 0.25 * 0.6 }
            if let error = result.temperatureMiredError { score += error / 15 * 0.6 }
            if let error = result.tintError { score += error / 8 * 0.2 }
            if let accuracy = result.monochromeAccuracy { score += (1 - accuracy) * 0.6 }
            // Os outros ajustes também contam (textura, contraste, realces...): 10 pontos de erro ≈ 0,06.
            // Sempre na mesma ordem: somar noutra muda a última casa da nota.
            for key in LearningTrainer.reportedParameters { score += (result.parameterErrors[key] ?? 0) / 10 * 0.06 }
            result.score = score
            return result
        }
    }
}
