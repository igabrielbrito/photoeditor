import Foundation

/// Erros médios de um método de pré-edição, medidos nas suas próprias fotos.
public struct LearningMetrics: Codable, Equatable, Sendable {
    /// Fração das fotos em que o preset escolhido foi o mesmo que você usou.
    public var presetAccuracy: Double?
    public var presetCompared: Int
    /// Erro médio de exposição, em EV.
    public var exposureError: Double?
    /// Erro médio de temperatura, em Kelvin.
    public var temperatureError: Double?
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
        progress: (String, Double) -> Void = { _, _ in }
    ) -> LearningOutcome? {
        let dimension = allExamples.first?.featurePrint.count ?? 0
        let usable = allExamples.filter { !$0.featurePrint.isEmpty && $0.featurePrint.count == dimension }
        guard usable.count >= minimumExamples else { return nil }

        // Amostra para a avaliação (o modelo final usa tudo).
        var generator = SplitMix64(seed: 7)
        let sample: [ExampleRecord] = usable.count > maxEvaluationExamples
            ? Array(usable.shuffled(using: &generator).prefix(maxEvaluationExamples))
            : usable
        let n = sample.count
        let folds = makeFolds(sample)
        let foldOf = folds.assignment

        progress("Comparando suas fotos", 0.05)
        let distances = featureDistances(sample) { fraction in progress("Comparando suas fotos", 0.05 + 0.25 * fraction) }

        var evaluationSettings = settings
        evaluationSettings.enabled = true
        evaluationSettings.learnFromExamples = true
        evaluationSettings.minimumExamples = 1
        evaluationSettings.suggestDenoise = true
        // A avaliação mede só a previsão (sem sugestões nem regras de cena).
        evaluationSettings.doubleCheck = false
        let hasBothColorKinds = sample.contains(where: \.isMonochrome) && sample.contains(where: { !$0.isMonochrome })
        let deepShare = Double(sample.filter(\.hasDeepAnalysis).count) / Double(max(n, 1))

        let photos = sample.map(\.analysis)
        // Cenas calculadas uma vez (a calibração compara todas as fotos muitas vezes).
        let scenes = photos.map { $0.sceneLabels != nil ? SceneClassifier.assess($0) : nil }

        // Previsão por semelhança com distâncias pré-calculadas (sem olhar a resposta).
        func neighborPlans(_ weights: NeighborWeights) -> [EditPlan?] {
            var plannerSettings = evaluationSettings
            plannerSettings.neighborWeights = weights
            plannerSettings.method = .neighbors
            let planner = EditPlanner(presets: presets, examples: [], settings: plannerSettings)
            return (0..<n).map { i in
                let nearby = neighbors(i, sample: sample, photos: photos, scenes: scenes, distances: distances, foldOf: foldOf, planner: planner)
                return planner.planFromExamples(photos[i], method: .neighbors, neighbors: nearby)
            }
        }
        func evaluate(_ plans: [EditPlan?]) -> Evaluation {
            var evaluation = Evaluation(countMonochrome: hasBothColorKinds)
            for (i, plan) in plans.enumerated() {
                if let plan { evaluation.add(plan: plan, actual: sample[i]) }
            }
            return evaluation
        }
        func evaluateNeighbors(_ weights: NeighborWeights) -> Evaluation {
            evaluate(neighborPlans(weights))
        }

        // 1. Calibração dos pesos da semelhança (descida coordenada).
        var weights = settings.neighborWeights
        var bestNeighbors = evaluateNeighbors(weights)
        if calibrate && n >= 40 {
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
                        let result = evaluateNeighbors(candidate)
                        if result.metrics.score < bestNeighbors.metrics.score - 1e-9 {
                            weights = candidate
                            bestNeighbors = result
                        }
                    }
                }
            }
        }

        // 1b. Correção por câmera, lente e luz, treinada nas diferenças entre a
        // previsão das fotos parecidas e o que você fez.
        var corrector: ResidualCorrector?
        var equipment: [EquipmentInsight] = []
        if n >= CorrectorTrainer.minimumExamples {
            progress("Aprendendo câmeras e lentes", 0.6)
            var plans = neighborPlans(weights)
            let training = CorrectorTrainer.train(examples: sample, predictions: plans.map { $0?.settings }, folds: foldOf, foldCount: folds.count, now: now)
            if let trained = training.corrector {
                for i in plans.indices {
                    guard var plan = plans[i] else { continue }
                    EditPlanner.apply(training.crossValidated[i], to: &plan, photo: photos[i])
                    plans[i] = plan
                }
                let corrected = evaluate(plans)
                // Só fica com a correção se o resultado geral melhorar.
                if corrected.metrics.score < bestNeighbors.metrics.score {
                    bestNeighbors = corrected
                    corrector = trained
                    equipment = training.insights
                }
            }
        }

        var results = [LearningReport.MethodResult(method: .neighbors, metrics: bestNeighbors.metrics)]
        var evaluations: [PredictionMethod: Evaluation] = [.neighbors: bestNeighbors]

        // 2. Modelo treinado, avaliado por evento/parte.
        var plannerSettings = evaluationSettings
        plannerSettings.neighborWeights = weights
        var modelEvaluation = Evaluation(countMonochrome: hasBothColorKinds)
        var combinedEvaluation = Evaluation(countMonochrome: hasBothColorKinds)
        var anyModel = false
        for fold in 0..<folds.count {
            progress("Treinando o modelo", 0.6 + 0.3 * Double(fold) / Double(max(folds.count, 1)))
            let trainExamples = (0..<n).filter { foldOf[$0] != fold }.map { sample[$0] }
            let model = TrainedModel.train(examples: trainExamples, presets: presets, now: now)
            if model != nil { anyModel = true }
            let planner = EditPlanner(presets: presets, examples: [], settings: plannerSettings, model: model)
            for i in 0..<n where foldOf[i] == fold {
                let nearby = neighbors(i, sample: sample, photos: photos, scenes: scenes, distances: distances, foldOf: foldOf, planner: planner)
                if let plan = planner.planFromExamples(photos[i], method: .model, neighbors: nearby) {
                    modelEvaluation.add(plan: plan, actual: sample[i])
                }
                if let plan = planner.planFromExamples(photos[i], method: .combined, neighbors: nearby) {
                    combinedEvaluation.add(plan: plan, actual: sample[i])
                }
            }
        }
        if anyModel {
            results.append(.init(method: .model, metrics: modelEvaluation.metrics))
            results.append(.init(method: .combined, metrics: combinedEvaluation.metrics))
            evaluations[.model] = modelEvaluation
            evaluations[.combined] = combinedEvaluation
        }

        // 3. Comparação: só o preset padrão.
        var baselineSettings = evaluationSettings
        baselineSettings.harmonizeExposure = false
        baselineSettings.harmonizeWhiteBalance = false
        let baselinePlanner = EditPlanner(presets: presets, examples: [], settings: baselineSettings)
        var baseline = Evaluation(countMonochrome: hasBothColorKinds)
        for i in 0..<n {
            baseline.add(plan: baselinePlanner.planFromPreset(photos[i], batch: BatchStats(medianLinearLuma: 0, medianAsShotMired: nil)), actual: sample[i])
        }

        let best = results.min(by: { $0.metrics.score < $1.metrics.score })?.method ?? .neighbors

        // 4. Modelo final com todos os exemplos.
        progress("Treinando o modelo final", 0.92)
        let finalModel = TrainedModel.train(examples: usable, presets: presets, now: now)

        let names = Dictionary(presets.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let perPreset = (evaluations[best] ?? bestNeighbors).perPreset
            .map { LearningReport.PresetResult(presetID: $0.key, name: names[$0.key] ?? "Preset", count: $0.value.count, correct: $0.value.correct) }
            .sorted { $0.count > $1.count }

        let report = LearningReport(
            createdAt: now,
            exampleCount: usable.count,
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
        progress("Pronto", 1)
        return LearningOutcome(report: report, model: finalModel, weights: weights, corrector: corrector)
    }

    // MARK: - Partes da validação cruzada

    struct Folds {
        var assignment: [Int]
        var count: Int
        var grouped: Bool
    }

    /// Separa as fotos em partes. Se houver pelo menos 3 eventos, cada evento
    /// fica inteiro numa parte (assim fotos da mesma sequência não "colam").
    static func makeFolds(_ examples: [ExampleRecord], maximum: Int = 5) -> Folds {
        let sources = Dictionary(grouping: examples.indices, by: { examples[$0].source ?? "" })
        let validSources = sources.filter { !$0.key.isEmpty && $0.value.count >= 3 }
        if validSources.count >= 3 {
            let foldCount = min(maximum, validSources.count)
            var assignment = [Int](repeating: 0, count: examples.count)
            var sizes = [Int](repeating: 0, count: foldCount)
            // Maiores eventos primeiro, sempre na parte menor (equilibra).
            for (_, indices) in sources.sorted(by: { $0.value.count > $1.value.count }) {
                let fold = sizes.enumerated().min(by: { $0.element < $1.element })!.offset
                for index in indices { assignment[index] = fold }
                sizes[fold] += indices.count
            }
            return Folds(assignment: assignment, count: foldCount, grouped: true)
        }
        var generator = SplitMix64(seed: 11)
        let order = Array(examples.indices).shuffled(using: &generator)
        let foldCount = min(maximum, max(2, examples.count / 4))
        var assignment = [Int](repeating: 0, count: examples.count)
        for (position, index) in order.enumerated() { assignment[index] = position % foldCount }
        return Folds(assignment: assignment, count: foldCount, grouped: false)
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
        return EditPlanner.nearest(scored, k: planner.settings.neighborWeights.neighbors)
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

        mutating func add(plan: EditPlan, actual: ExampleRecord) {
            if let actualPreset = actual.presetID {
                presetTotal += 1
                let correct = plan.presetID == actualPreset
                if correct { presetCorrect += 1 }
                var entry = perPreset[actualPreset] ?? (0, 0)
                entry.count += 1
                if correct { entry.correct += 1 }
                perPreset[actualPreset] = entry
            }
            exposureSum += abs((plan.settings.double("Exposure2012") ?? 0) - (actual.settings.double("Exposure2012") ?? 0))
            exposureCount += 1
            if let target = actual.settings.double("Temperature"), let predicted = plan.settings.double("Temperature") ?? actual.asShotTemperature {
                temperatureSum += abs(predicted - target)
                temperatureCount += 1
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
            if temperatureCount > 0 { result.temperatureError = temperatureSum / Double(temperatureCount) }
            if tintCount > 0 { result.tintError = tintSum / Double(tintCount) }
            if denoiseCount > 0 { result.denoiseAccuracy = Double(denoiseCorrect) / Double(denoiseCount) }
            if monochromeCount > 0 { result.monochromeAccuracy = Double(monochromeCorrect) / Double(monochromeCount) }
            for (key, sum) in parameterSums { result.parameterErrors[key] = sum / Double(max(parameterCounts[key] ?? 1, 1)) }
            var score = 0.0
            if let accuracy = result.presetAccuracy { score += (1 - accuracy) }
            if let error = result.exposureError { score += error / 0.25 * 0.6 }
            if let error = result.temperatureError { score += error / 250 * 0.6 }
            if let error = result.tintError { score += error / 8 * 0.2 }
            if let accuracy = result.monochromeAccuracy { score += (1 - accuracy) * 0.6 }
            // Os outros ajustes também contam (textura, contraste, realces...): 10 pontos de erro ≈ 0,06.
            for (_, error) in result.parameterErrors { score += error / 10 * 0.06 }
            result.score = score
            return result
        }
    }
}
