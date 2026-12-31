import Foundation

/// Câmeras e lentes que aparecem nos seus exemplos o bastante para aprender com elas.
public struct EquipmentVocabulary: Codable, Equatable, Sendable {
    public var cameras: [String]
    public var lenses: [String]

    public init(cameras: [String] = [], lenses: [String] = []) {
        self.cameras = cameras
        self.lenses = lenses
    }

    public static func build(from photos: [PhotoAnalysis], minimumCount: Int = 5) -> EquipmentVocabulary {
        func frequent(_ names: [String?]) -> [String] {
            var counts: [String: Int] = [:]
            for case let name? in names.map(Equipment.normalize) { counts[name, default: 0] += 1 }
            return counts.filter { $0.value >= minimumCount }.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
        }
        return EquipmentVocabulary(cameras: frequent(photos.map(\.cameraModel)), lenses: frequent(photos.map(\.lensModel)))
    }
}

/// Os dados de uma foto que explicam os ajustes que você faz nela além do
/// que as fotos parecidas sugerem: equipamento, configurações, luz, cor.
public enum CorrectionFeatures {
    static let baseNames = [
        "abertura", "distância focal", "ISO", "velocidade",
        "luz do assunto", "luz do fundo", "realces do assunto", "luz média", "áreas estouradas", "áreas pretas",
        "contraste", "contraste local", "névoa", "luzes fortes", "LED colorido",
        "saturação", "dominante", "dominante (matiz A)", "dominante (matiz B)", "pele (matiz A)", "pele (matiz B)", "cor estranha",
        "pessoas", "tamanho do rosto", "nitidez", "foco no olho", "bastidores", "palco",
        "temperatura da câmera", "tint da câmera"
    ]

    public static func names(_ vocabulary: EquipmentVocabulary) -> [String] {
        vocabulary.cameras.map { "câmera: \($0)" } + vocabulary.lenses.map { "lente: \($0)" } + baseNames
    }

    /// Valores brutos; nil onde não se sabe (preenchido com a média no corretor).
    public static func raw(_ photo: PhotoAnalysis, vocabulary: EquipmentVocabulary, scene: SceneAssessment? = nil) -> [Double?] {
        let camera = Equipment.normalize(photo.cameraModel)
        let lens = Equipment.normalize(photo.lensModel)
        var values: [Double?] = vocabulary.cameras.map { $0 == camera ? 1 : 0 }
        values += vocabulary.lenses.map { $0 == lens ? 1 : 0 }

        let subject = photo.subject
        let color = photo.color
        let tone = photo.tone
        let castAngle = (color?.castHue ?? 0) * .pi / 180
        let castStrength = color?.castStrength
        let skinAngle = (color?.skinHue ?? 0) * .pi / 180
        let skinSaturation = color?.skinHue != nil ? color?.skinSaturation : nil
        let scene = scene ?? (photo.sceneLabels != nil ? SceneClassifier.assess(photo) : nil)

        // Equipamento e configurações.
        let aperture: Double? = photo.aperture.map { log2(max($0, 0.7)) }
        let focal: Double? = photo.focalLength.map { log2(max($0, 1)) }
        let iso: Double? = photo.iso.map { log2(max($0, 25) / 100) }
        let shutter: Double? = photo.shutterSeconds.map { log2(max($0, 1.0 / 16000)) }
        values.append(contentsOf: [aperture, focal, iso, shutter])

        // Luz.
        values.append(contentsOf: [subject?.keyLuma, subject?.backgroundLuma, subject?.p95Luma])
        values.append(contentsOf: [photo.exposure.meanLuma, photo.exposure.highlightClip, photo.exposure.shadowClip] as [Double?])
        values.append(contentsOf: [tone?.contrast, tone?.localContrast, tone?.haze, tone?.brightLights, tone?.coloredLights])

        // Cor.
        let castSine: Double? = castStrength.map { sin(castAngle) * $0 }
        let castCosine: Double? = castStrength.map { cos(castAngle) * $0 }
        let skinSine: Double? = skinSaturation.map { sin(skinAngle) * $0 }
        let skinCosine: Double? = skinSaturation.map { cos(skinAngle) * $0 }
        values.append(contentsOf: [color?.saturation, castStrength, castSine, castCosine, skinSine, skinCosine, color?.strangeColorScore])

        // Pessoas, foco e cena.
        let people: Double? = photo.peopleCount.map { log2(1 + Double($0)) }
        let sharpness: Double? = photo.sharpness > 0 ? log(photo.sharpness) : nil
        values.append(contentsOf: [people, photo.largestFace?.bounds.width, sharpness, photo.focusScore(.eyes), scene?.backstage, scene?.stage])

        // Balanço de branco da câmera.
        let mired: Double? = photo.asShotTemperature.map { Stats.mired($0) / 100 }
        let tint: Double? = photo.asShotTint.map { $0 / 20 }
        values.append(contentsOf: [mired, tint])
        return values
    }
}

/// Correção aprendida sobre a previsão das fotos parecidas.
///
/// As fotos parecidas dizem "o que você costuma fazer numa cena assim". O
/// corretor aprende o que você faz **além** disso, conforme a câmera, a
/// lente e a luz: mais textura na 6D com a 50 mm 1.4, mais contraste na
/// 70-200, realces mais baixos quando há LED estourando atrás. Ele é
/// treinado nas diferenças entre o que as fotos parecidas previram (sem
/// olhar a resposta) e o que você realmente fez.
public struct ResidualCorrector: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Regressão linear (cada dado soma um pouco).
        case linear
        /// Árvores (combinações de dados).
        case trees
    }

    public struct Head: Codable, Equatable, Sendable {
        public var key: String
        public var kind: Kind
        var weights: [Double]?
        var trees: TreeEnsemble?
        /// Erro médio antes e depois da correção, na validação cruzada (na unidade do ajuste; temperatura em mired).
        public var errorBefore: Double
        public var errorAfter: Double

        public var improvement: Double { errorBefore > 0 ? 1 - errorAfter / errorBefore : 0 }
    }

    public var vocabulary: EquipmentVocabulary
    var means: [Double]
    var deviations: [Double]
    public var heads: [Head]
    public var exampleCount: Int
    public var trainedAt: Date

    /// Ajustes que o corretor pode mexer ("Temperature" em mired, "Tint" em pontos).
    public static let candidateKeys = [
        "Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012",
        "Clarity2012", "Texture", "Dehaze", "Vibrance", "Saturation", "Sharpness", "Temperature", "Tint"
    ]

    /// Valor padrão do Lightroom quando o ajuste não está no XMP.
    static func defaultValue(_ key: String) -> Double { key == "Sharpness" ? 40 : 0 }

    func encode(_ photo: PhotoAnalysis, scene: SceneAssessment? = nil) -> [Double] {
        let raw = CorrectionFeatures.raw(photo, vocabulary: vocabulary, scene: scene)
        return raw.enumerated().map { index, value in
            guard index < means.count else { return 0 }
            return ((value ?? means[index]) - means[index]) / deviations[index]
        }
    }

    /// Correção prevista para cada ajuste.
    public func corrections(for photo: PhotoAnalysis) -> [String: Double] {
        guard !heads.isEmpty else { return [:] }
        let x = encode(photo)
        var result: [String: Double] = [:]
        for head in heads {
            let value: Double
            switch head.kind {
            case .linear:
                guard let weights = head.weights, weights.count == x.count + 1 else { continue }
                value = LinearAlgebra.dot(weights, x + [1])
            case .trees:
                guard let trees = head.trees else { continue }
                value = trees.predict(x)
            }
            if value.isFinite { result[head.key] = Self.limit(head.key, value) }
        }
        return result
    }

    /// Correções muito grandes são mais provavelmente erro que estilo.
    static func limit(_ key: String, _ value: Double) -> Double {
        switch key {
        case "Exposure2012": return Stats.clamp(value, -1.5, 1.5)
        case "Temperature": return Stats.clamp(value, -60, 60)
        case "Tint": return Stats.clamp(value, -25, 25)
        default: return Stats.clamp(value, -40, 40)
        }
    }

    /// Diferença entre o que você fez e o que foi previsto, num ajuste.
    static func residual(key: String, actual: ExampleRecord, predicted: DevelopSettings) -> Double? {
        switch key {
        case "Temperature":
            guard let final = actual.settings.double("Temperature"),
                  let guess = predicted.double("Temperature") ?? actual.asShotTemperature else { return nil }
            return Stats.clamp(Stats.mired(final) - Stats.mired(guess), -150, 150)
        case "Tint":
            guard let final = actual.settings.double("Tint"), let guess = predicted.double("Tint") ?? actual.asShotTint else { return nil }
            return Stats.clamp(final - guess, -60, 60)
        default:
            let final = actual.settings.double(key)
            let guess = predicted.double(key)
            guard final != nil || guess != nil else { return nil }
            let difference = (final ?? defaultValue(key)) - (guess ?? defaultValue(key))
            return key == "Exposure2012" ? Stats.clamp(difference, -3, 3) : Stats.clamp(difference, -100, 100)
        }
    }
}

/// O que o app aprendeu sobre uma câmera ou lente.
public struct EquipmentInsight: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case camera, lens }

    public struct Adjustment: Codable, Equatable, Sendable {
        public var key: String
        public var value: Double
    }

    public var kind: Kind
    public var name: String
    public var count: Int
    public var adjustments: [Adjustment]
}

/// Treina o corretor com validação cruzada: para cada ajuste, compara não
/// corrigir, a correção linear e as árvores nas fotos separadas, e só fica
/// com a correção se ela realmente diminuir o erro.
public enum CorrectorTrainer {
    public struct Result {
        public var corrector: ResidualCorrector?
        /// Correção prevista sem olhar a resposta, para cada exemplo (para avaliar o método).
        public var crossValidated: [[String: Double]]
        public var insights: [EquipmentInsight]
    }

    public static let minimumExamples = 40

    /// - Parameters:
    ///   - examples: as fotos de exemplo.
    ///   - predictions: o que as fotos parecidas previram para cada uma (sem olhar a resposta).
    ///   - folds: parte de cada exemplo na validação cruzada.
    public static func train(
        examples: [ExampleRecord],
        predictions: [DevelopSettings?],
        folds: [Int],
        foldCount: Int,
        minimumImprovement: Double = 0.03,
        trees: TreeEnsemble.Parameters = TreeEnsemble.Parameters(),
        now: Date = Date()
    ) -> Result {
        let n = examples.count
        var crossValidated = [[String: Double]](repeating: [:], count: n)
        guard n >= minimumExamples, predictions.count == n, folds.count == n, foldCount >= 2 else {
            return Result(corrector: nil, crossValidated: crossValidated, insights: [])
        }

        let analyses = examples.map(\.analysis)
        let vocabulary = EquipmentVocabulary.build(from: analyses)
        let scenes = analyses.map { $0.sceneLabels != nil ? SceneClassifier.assess($0) : nil }
        let raw = analyses.enumerated().map { CorrectionFeatures.raw($1, vocabulary: vocabulary, scene: scenes[$0]) }
        let width = raw.first?.count ?? 0

        // Padronização (média e desvio de cada dado; o que falta vira a média).
        var means = [Double](repeating: 0, count: width)
        var deviations = [Double](repeating: 1, count: width)
        for feature in 0..<width {
            let present = raw.compactMap { $0[feature] }
            guard !present.isEmpty else { continue }
            let mean = present.reduce(0, +) / Double(present.count)
            let variance = present.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(present.count)
            means[feature] = mean
            deviations[feature] = max(variance.squareRoot(), 1e-6)
        }
        let rows: [[Double]] = raw.map { values in
            values.enumerated().map { index, value in ((value ?? means[index]) - means[index]) / deviations[index] }
        }

        var heads: [ResidualCorrector.Head] = []
        for key in ResidualCorrector.candidateKeys {
            var indices: [Int] = []
            var targets: [Double] = []
            for i in 0..<n {
                guard let predicted = predictions[i], let r = ResidualCorrector.residual(key: key, actual: examples[i], predicted: predicted) else { continue }
                indices.append(i)
                targets.append(r)
            }
            guard indices.count >= minimumExamples else { continue }
            // Nada a corrigir se você nunca mexe neste ajuste além do previsto.
            let meanAbs = targets.reduce(0) { $0 + abs($1) } / Double(targets.count)
            guard meanAbs > (key == "Exposure2012" ? 0.02 : 0.5) else { continue }

            var linearPredictions = [Double](repeating: 0, count: indices.count)
            var treePredictions = [Double](repeating: 0, count: indices.count)
            for fold in 0..<foldCount {
                let train = indices.indices.filter { folds[indices[$0]] != fold }
                let test = indices.indices.filter { folds[indices[$0]] == fold }
                guard train.count >= 20, !test.isEmpty else { continue }
                let trainRows = train.map { rows[indices[$0]] }
                let trainTargets = train.map { targets[$0] }
                if let weights = ridge(trainRows, trainTargets) {
                    for t in test { linearPredictions[t] = LinearAlgebra.dot(weights, rows[indices[t]] + [1]) }
                }
                let ensemble = TreeEnsemble.fit(rows: trainRows, targets: trainTargets, parameters: trees, seed: UInt64(fold + 1))
                for t in test { treePredictions[t] = ensemble.predict(rows[indices[t]]) }
            }
            func error(_ guesses: [Double]?) -> Double {
                var sum = 0.0
                for (index, target) in targets.enumerated() {
                    let guess = guesses.map { ResidualCorrector.limit(key, $0[index]) } ?? 0
                    sum += abs(target - guess)
                }
                return sum / Double(targets.count)
            }
            let before = error(nil)
            let linearError = error(linearPredictions)
            let treeError = error(treePredictions)
            let bestKind: ResidualCorrector.Kind = treeError < linearError ? .trees : .linear
            let after = min(linearError, treeError)
            guard before > 0, 1 - after / before >= minimumImprovement else { continue }

            let chosen = bestKind == .trees ? treePredictions : linearPredictions
            for (position, i) in indices.enumerated() {
                crossValidated[i][key] = ResidualCorrector.limit(key, chosen[position])
            }
            let allRows = indices.map { rows[$0] }
            switch bestKind {
            case .linear:
                if let weights = ridge(allRows, targets) {
                    heads.append(ResidualCorrector.Head(key: key, kind: .linear, weights: weights, trees: nil, errorBefore: before, errorAfter: after))
                }
            case .trees:
                let ensemble = TreeEnsemble.fit(rows: allRows, targets: targets, parameters: trees, seed: 99)
                heads.append(ResidualCorrector.Head(key: key, kind: .trees, weights: nil, trees: ensemble, errorBefore: before, errorAfter: after))
            }
        }

        guard !heads.isEmpty else {
            return Result(corrector: nil, crossValidated: crossValidated, insights: [])
        }
        let corrector = ResidualCorrector(vocabulary: vocabulary, means: means, deviations: deviations, heads: heads, exampleCount: n, trainedAt: now)
        return Result(corrector: corrector, crossValidated: crossValidated, insights: insights(corrector, analyses: analyses))
    }

    /// Regressão ridge com os dados padronizados (o viés não é regularizado).
    static func ridge(_ rows: [[Double]], _ targets: [Double], lambda: Double = 8) -> [Double]? {
        let design = rows.map { $0 + [1] }
        guard let width = design.first?.count else { return nil }
        var a = Matrix(rows: width, columns: width)
        var b = [Double](repeating: 0, count: width)
        for (row, y) in zip(design, targets) {
            for i in 0..<width {
                let ri = row[i]
                if ri == 0 { continue }
                b[i] += ri * y
                for j in 0..<width { a[i, j] += ri * row[j] }
            }
        }
        for i in 0..<(width - 1) { a[i, i] += lambda }
        a[width - 1, width - 1] += 1e-6
        guard let weights = LinearAlgebra.solveSymmetric(a, b), weights.allSatisfy(\.isFinite) else { return nil }
        return weights
    }

    /// Correção média nas fotos de cada câmera e de cada lente.
    static func insights(_ corrector: ResidualCorrector, analyses: [PhotoAnalysis], minimumCount: Int = 8) -> [EquipmentInsight] {
        let corrections = analyses.map { corrector.corrections(for: $0) }
        var result: [EquipmentInsight] = []
        func insight(kind: EquipmentInsight.Kind, name: String, members: [Int]) {
            guard members.count >= minimumCount else { return }
            var adjustments: [EquipmentInsight.Adjustment] = []
            for head in corrector.heads {
                let values = members.compactMap { corrections[$0][head.key] }
                guard !values.isEmpty else { continue }
                let mean = values.reduce(0, +) / Double(values.count)
                let minimum: Double = head.key == "Exposure2012" ? 0.08 : (head.key == "Temperature" ? 6 : 2.5)
                if abs(mean) >= minimum { adjustments.append(.init(key: head.key, value: mean)) }
            }
            adjustments.sort { abs($0.value) / scale($0.key) > abs($1.value) / scale($1.key) }
            if !adjustments.isEmpty {
                result.append(EquipmentInsight(kind: kind, name: name, count: members.count, adjustments: Array(adjustments.prefix(3))))
            }
        }
        for camera in corrector.vocabulary.cameras {
            insight(kind: .camera, name: camera, members: analyses.indices.filter { Equipment.normalize(analyses[$0].cameraModel) == camera })
        }
        for lens in corrector.vocabulary.lenses {
            insight(kind: .lens, name: lens, members: analyses.indices.filter { Equipment.normalize(analyses[$0].lensModel) == lens })
        }
        return result
    }

    /// Escala típica de cada ajuste (para comparar mudanças de ajustes diferentes).
    static func scale(_ key: String) -> Double {
        switch key {
        case "Exposure2012": return 0.25
        case "Temperature": return 10
        case "TemperatureKelvin": return 200
        case "Tint": return 5
        default: return 8
        }
    }
}
