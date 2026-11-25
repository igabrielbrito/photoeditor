import Foundation

/// Previsão intermediária (antes de virar ajustes de revelação).
public struct EditPrediction: Equatable, Sendable {
    public var presetID: String?
    /// Pontuação de cada preset (0–1).
    public var presetScores: [String: Double]
    /// Valores absolutos previstos por parâmetro (ex.: Exposure2012 = 0.55).
    public var values: [String: Double]
    public var temperature: Double?
    public var tint: Double?
    /// Chance de você usar Denoise nesta foto (0–1), se houver dados.
    public var denoise: Double?
    /// Ajustes completos de uma foto de referência (quando nenhum preset combina).
    public var fallbackSettings: DevelopSettings?
    public var references: [String]
    /// Chance de você deixar esta foto em P&B (0–1), se houver dados.
    public var monochrome: Double?
    /// Observações (exposição pelo assunto, proteções).
    public var notes: [PlanNote]
    /// Somado aos Pretos pela proteção de fundo escuro.
    public var blacksShift: Double
    /// Ajustes que o preset não tem e as fotos parecidas usam (recursos novos).
    public var extras: DevelopSettings

    public init(presetID: String? = nil, presetScores: [String: Double] = [:], values: [String: Double] = [:], temperature: Double? = nil, tint: Double? = nil, denoise: Double? = nil, fallbackSettings: DevelopSettings? = nil, references: [String] = [], monochrome: Double? = nil, notes: [PlanNote] = [], blacksShift: Double = 0, extras: DevelopSettings = .empty) {
        self.extras = extras
        self.presetID = presetID
        self.presetScores = presetScores
        self.values = values
        self.temperature = temperature
        self.tint = tint
        self.denoise = denoise
        self.fallbackSettings = fallbackSettings
        self.references = references
        self.monochrome = monochrome
        self.notes = notes
        self.blacksShift = blacksShift
    }

    public var confidence: Double? {
        guard let presetID else { return nil }
        return presetScores[presetID]
    }

    /// Média de duas previsões (método "combinado").
    public static func blend(_ a: EditPrediction, _ b: EditPrediction) -> EditPrediction {
        var scores = a.presetScores
        for (key, value) in b.presetScores { scores[key] = (scores[key] ?? 0) / 2 + value / 2 }
        for key in a.presetScores.keys where b.presetScores[key] == nil { scores[key] = (scores[key] ?? 0) / 2 }
        let preset = scores.max(by: { $0.value < $1.value })?.key ?? a.presetID ?? b.presetID

        var values = a.values
        for (key, value) in b.values { values[key] = a.values[key].map { ($0 + value) / 2 } ?? value }

        func average(_ x: Double?, _ y: Double?) -> Double? {
            switch (x, y) {
            case let (x?, y?): return (x + y) / 2
            case let (x?, nil): return x
            case let (nil, y?): return y
            default: return nil
            }
        }
        var notes = a.notes
        for note in b.notes where !notes.contains(note) { notes.append(note) }
        return EditPrediction(
            presetID: preset,
            presetScores: scores,
            values: values,
            temperature: average(a.temperature, b.temperature),
            tint: average(a.tint, b.tint),
            denoise: average(a.denoise, b.denoise),
            fallbackSettings: a.fallbackSettings ?? b.fallbackSettings,
            references: a.references.isEmpty ? b.references : a.references,
            monochrome: average(a.monochrome, b.monochrome),
            notes: notes,
            blacksShift: (a.blacksShift + b.blacksShift) / 2,
            extras: a.extras.isEmpty ? b.extras : a.extras
        )
    }
}

/// Modelo treinado no próprio Mac com as suas fotos editadas:
/// - classificador de preset (regressão logística multiclasse);
/// - uma regressão (ridge) por ajuste: quanto você costuma mudar em relação
///   ao preset, e quanto muda a temperatura/tint em relação à câmera;
/// - chance de usar Denoise.
public struct TrainedModel: Codable, Equatable, Sendable {
    public struct Target: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// Diferença em relação ao valor do preset.
            case presetDelta
            /// Diferença em mired em relação à temperatura da câmera.
            case miredShift
            /// Diferença em relação ao tint da câmera.
            case tintShift
        }

        public var key: String
        public var kind: Kind
        /// Pesos: [características…, preset (one-hot)…, viés].
        var weights: [Double]
    }

    public var version: Int
    public var trainedAt: Date
    public var exampleCount: Int
    public var encoder: FeatureEncoder
    /// IDs dos presets que o modelo sabe escolher.
    public var classes: [String]
    var classifier: [[Double]]
    public var targets: [Target]
    var denoiseWeights: [Double]?
    /// Regressão logística para "você deixaria em P&B?" (só com exemplos dos dois tipos).
    var monochromeWeights: [Double]?
    /// IDs das classes que são presets P&B.
    var monochromeClasses: [String]?

    /// Versão atual do formato. Modelos mais antigos continuam funcionando,
    /// mas não usam as informações novas da análise (assunto, cor, cena).
    public static let currentVersion = 2
    public var isOutdated: Bool { version < Self.currentVersion }

    public var targetKeys: [String] { targets.map(\.key) }

    // MARK: - Previsão

    public func predict(_ input: LearningInput, presets: [LightroomPreset], forcedPresetID: String? = nil, forcedMonochrome: Bool? = nil) -> EditPrediction? {
        guard let x = encoder.encode(input), !classes.isEmpty else { return nil }
        let probabilities = Self.classProbabilities(x, classifier)
        var scores: [String: Double] = [:]
        for (index, id) in classes.enumerated() { scores[id] = probabilities[index] }

        // P&B primeiro; depois o preset entre os do mesmo tipo.
        var monochrome: Double?
        if let weights = monochromeWeights, weights.count == x.count + 1 {
            monochrome = LinearAlgebra.sigmoid(LinearAlgebra.dot(weights, x + [1]))
        } else if let monoClasses = monochromeClasses, !monoClasses.isEmpty {
            monochrome = monoClasses.reduce(0.0) { $0 + (scores[$1] ?? 0) }
        }
        let monoSet = Set(monochromeClasses ?? [])
        var candidates = scores
        if let wantMono = forcedMonochrome ?? monochrome.map({ $0 >= 0.5 }) {
            let filtered = scores.filter { monoSet.contains($0.key) == wantMono }
            if !filtered.isEmpty { candidates = filtered }
        }
        let bestID: String
        if let forcedPresetID, presets.contains(where: { $0.id == forcedPresetID }) {
            bestID = forcedPresetID
        } else if let best = candidates.max(by: { $0.value < $1.value }) {
            bestID = best.key
        } else {
            return nil
        }
        let best = (key: bestID, value: scores[bestID] ?? 0)
        let base = presets.first(where: { $0.id == best.key })?.settings ?? .empty

        var z = x
        z += probabilities
        z.append(1)
        var values: [String: Double] = [:]
        var temperature: Double?
        var tint: Double?
        for target in targets where target.weights.count == z.count {
            let delta = LinearAlgebra.dot(target.weights, z)
            switch target.kind {
            case .presetDelta:
                values[target.key] = (base.double(target.key) ?? 0) + delta
            case .miredShift:
                if let asShot = input.asShotTemperature {
                    temperature = Stats.kelvin(fromMired: Stats.mired(asShot) + delta)
                }
            case .tintShift:
                if let asShot = input.asShotTint { tint = asShot + delta }
            }
        }
        var denoise: Double?
        if let weights = denoiseWeights, weights.count == x.count + 1 {
            denoise = LinearAlgebra.sigmoid(LinearAlgebra.dot(weights, x + [1]))
        }
        return EditPrediction(presetID: best.key, presetScores: scores, values: values, temperature: temperature, tint: tint, denoise: denoise, monochrome: monochrome)
    }

    static func classProbabilities(_ x: [Double], _ classifier: [[Double]]) -> [Double] {
        let input = x + [1]
        return LinearAlgebra.softmax(classifier.map { LinearAlgebra.dot($0, input) })
    }

    // MARK: - Treino

    /// Ajustes que nunca são previstos (técnicos ou específicos de cada foto).
    static let excludedKeys: Set<String> = PresetMatcher.perPhotoKeys
        .subtracting(["Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012",
                      "Clarity2012", "Texture", "Dehaze", "Vibrance", "Saturation"])
        .union(["Temperature", "Tint", "Version", "ProcessVersion"])

    /// Treina com os exemplos que têm preset reconhecido. Devolve nil se não houver dados suficientes.
    /// - Parameter sampleWeight: quanto cada exemplo conta (recência, quão típico é).
    public static func train(examples: [ExampleRecord], presets: [LightroomPreset], components: Int = 16, now: Date = Date(), sampleWeight: (ExampleRecord) -> Double = { _ in 1 }) -> TrainedModel? {
        let presetIDs = Set(presets.map(\.id))
        let labeled = examples.filter { example in
            guard let id = example.presetID else { return false }
            return presetIDs.contains(id)
        }
        guard labeled.count >= 12 else { return nil }
        let wanted = min(components, max(2, labeled.count / 8))
        guard let encoder = FeatureEncoder.fit(labeled.map(LearningInput.init), components: wanted) else { return nil }

        var rows: [[Double]] = []
        var used: [ExampleRecord] = []
        for example in labeled {
            if let x = encoder.encode(LearningInput(example)) {
                rows.append(x)
                used.append(example)
            }
        }
        guard rows.count >= 12 else { return nil }
        let weights = used.map { max(0.01, sampleWeight($0)) }

        // Classes (presets com pelo menos 2 exemplos)
        var counts: [String: Int] = [:]
        for example in used { counts[example.presetID!, default: 0] += 1 }
        let classes = counts.filter { $0.value >= 2 }.map(\.key).sorted()
        guard !classes.isEmpty else { return nil }
        let classIndex = Dictionary(uniqueKeysWithValues: classes.enumerated().map { ($1, $0) })

        let classifier = trainSoftmax(rows: rows, labels: used.map { classIndex[$0.presetID!] }, classes: classes.count, sampleWeights: weights)
        let presetsByID = Dictionary(presets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Matriz com probabilidades (em vez de one-hot) e viés, igual à usada na previsão
        let design: [[Double]] = rows.map { x in
            x + classProbabilities(x, classifier) + [1]
        }

        var targets: [Target] = []
        // Exposição e outros ajustes em relação ao preset
        for key in candidateKeys(used, presetsByID: presetsByID) {
            var ys: [Double] = []
            var zs: [[Double]] = []
            for (index, example) in used.enumerated() {
                let base = presetsByID[example.presetID!]?.settings.double(key) ?? 0
                let value = example.settings.double(key) ?? base
                ys.append(value - base)
                zs.append(design[index])
            }
            if let weights = ridge(zs, ys, lambda: 2.0, sampleWeights: weights) {
                targets.append(Target(key: key, kind: .presetDelta, weights: weights))
            }
        }
        // Temperatura e tint em relação à câmera
        // (só fotos coloridas: em P&B a temperatura não diz nada)
        var miredRows: [[Double]] = [], miredYs: [Double] = [], miredWeights: [Double] = []
        var tintRows: [[Double]] = [], tintYs: [Double] = [], tintWeights: [Double] = []
        for (index, example) in used.enumerated() where !example.isMonochrome {
            if let final = example.settings.double("Temperature"), let asShot = example.asShotTemperature {
                miredRows.append(design[index])
                miredYs.append(Stats.mired(final) - Stats.mired(asShot))
                miredWeights.append(weights[index])
            }
            if let final = example.settings.double("Tint"), let asShot = example.asShotTint {
                tintRows.append(design[index])
                tintYs.append(final - asShot)
                tintWeights.append(weights[index])
            }
        }
        if miredRows.count >= 8, let weights = ridge(miredRows, miredYs, lambda: 2.0, sampleWeights: miredWeights) {
            targets.append(Target(key: "Temperature", kind: .miredShift, weights: weights))
        }
        if tintRows.count >= 8, let weights = ridge(tintRows, tintYs, lambda: 2.0, sampleWeights: tintWeights) {
            targets.append(Target(key: "Tint", kind: .tintShift, weights: weights))
        }

        // Denoise (só se houver os dois casos)
        var denoiseWeights: [Double]?
        let denoiseLabeled = used.enumerated().compactMap { index, example in example.usedDenoise.map { (rows[index], $0) } }
        if denoiseLabeled.count >= 12, denoiseLabeled.contains(where: { $0.1 }), denoiseLabeled.contains(where: { !$0.1 }) {
            denoiseWeights = trainLogistic(rows: denoiseLabeled.map(\.0), labels: denoiseLabeled.map(\.1))
        }

        // Preto e branco (só se houver os dois casos, com pelo menos 3 de cada)
        var monochromeWeights: [Double]?
        let monoLabels = used.map(\.isMonochrome)
        if monoLabels.filter({ $0 }).count >= 3, monoLabels.filter({ !$0 }).count >= 3 {
            monochromeWeights = trainLogistic(rows: rows, labels: monoLabels)
        }
        let monochromeClasses = classes.filter { id in presetsByID[id].map(Monochrome.isMonochrome) ?? false }

        let allFinite = classifier.allSatisfy { $0.allSatisfy(\.isFinite) }
            && targets.allSatisfy { $0.weights.allSatisfy(\.isFinite) }
            && (denoiseWeights?.allSatisfy(\.isFinite) ?? true)
            && (monochromeWeights?.allSatisfy(\.isFinite) ?? true)
            && encoder.components.allSatisfy { $0.allSatisfy(\.isFinite) }
        guard allFinite else { return nil }

        return TrainedModel(
            version: currentVersion,
            trainedAt: now,
            exampleCount: used.count,
            encoder: encoder,
            classes: classes,
            classifier: classifier,
            targets: targets,
            denoiseWeights: denoiseWeights,
            monochromeWeights: monochromeWeights,
            monochromeClasses: monochromeClasses
        )
    }

    /// Ajustes que variam nos seus exemplos (em relação ao preset de cada um).
    static func candidateKeys(_ examples: [ExampleRecord], presetsByID: [String: LightroomPreset], limit: Int = 24) -> [String] {
        var variance: [String: (changed: Int, sum: Double, sumSquares: Double)] = [:]
        for example in examples {
            let base = presetsByID[example.presetID ?? ""]?.settings ?? .empty
            for (key, raw) in example.settings.values where !excludedKeys.contains(key) && !key.hasPrefix("Crop") {
                guard let value = DevelopSettings.parseNumber(raw) else { continue }
                let delta = value - (base.double(key) ?? 0)
                var entry = variance[key] ?? (0, 0, 0)
                if abs(delta) > 1e-6 { entry.changed += 1 }
                entry.sum += delta
                entry.sumSquares += delta * delta
                variance[key] = entry
            }
        }
        let n = Double(max(examples.count, 1))
        var keys = variance
            .filter { Double($0.value.changed) / n >= 0.1 }
            .map { key, entry -> (String, Double) in
                let mean = entry.sum / n
                return (key, entry.sumSquares / n - mean * mean)
            }
            .filter { $0.1 > 1e-8 }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
        if !keys.contains("Exposure2012") { keys.insert("Exposure2012", at: 0) }
        return keys
    }

    static func ridge(_ rows: [[Double]], _ ys: [Double], lambda: Double, sampleWeights: [Double]? = nil) -> [Double]? {
        guard let width = rows.first?.count, rows.count == ys.count, !rows.isEmpty else { return nil }
        var a = Matrix(rows: width, columns: width)
        var b = [Double](repeating: 0, count: width)
        // Pesos normalizados para a média 1 (a regularização continua na mesma escala).
        let raw = sampleWeights.flatMap { $0.count == rows.count ? $0 : nil } ?? [Double](repeating: 1, count: rows.count)
        let mean = raw.reduce(0, +) / Double(max(raw.count, 1))
        for (index, (row, y)) in zip(rows, ys).enumerated() {
            let w = mean > 0 ? raw[index] / mean : 1
            for i in 0..<width {
                let ri = row[i] * w
                if ri == 0 { continue }
                b[i] += ri * y
                for j in 0..<width { a[i, j] += ri * row[j] }
            }
        }
        // Regulariza tudo menos o viés (última coluna)
        for i in 0..<(width - 1) { a[i, i] += lambda }
        a[width - 1, width - 1] += 1e-6
        return LinearAlgebra.solveSymmetric(a, b)
    }

    static func trainSoftmax(rows: [[Double]], labels: [Int?], classes: Int, iterations: Int = 400, learningRate: Double = 0.5, lambda: Double = 0.01, sampleWeights: [Double]? = nil) -> [[Double]] {
        let rawWeights = sampleWeights.flatMap { $0.count == rows.count ? $0 : nil } ?? [Double](repeating: 1, count: rows.count)
        let data = zip(zip(rows, labels), rawWeights).compactMap { pair, w in pair.1.map { (pair.0 + [1], $0, w) } }
        guard let width = data.first?.0.count, classes > 0 else { return [] }
        var weights = [[Double]](repeating: [Double](repeating: 0, count: width), count: classes)
        guard classes > 1 else { return weights }
        let n = max(data.reduce(0.0) { $0 + $1.2 }, 1e-9)
        for _ in 0..<iterations {
            var gradient = [[Double]](repeating: [Double](repeating: 0, count: width), count: classes)
            for (x, label, sampleWeight) in data {
                let probabilities = LinearAlgebra.softmax(weights.map { LinearAlgebra.dot($0, x) })
                for c in 0..<classes {
                    let error = (probabilities[c] - (c == label ? 1 : 0)) * sampleWeight
                    if abs(error) < 1e-9 { continue }
                    for j in 0..<width { gradient[c][j] += error * x[j] }
                }
            }
            for c in 0..<classes {
                for j in 0..<width {
                    let regularization = j == width - 1 ? 0 : lambda * weights[c][j]
                    weights[c][j] -= learningRate * (gradient[c][j] / n + regularization)
                }
            }
        }
        return weights
    }

    static func trainLogistic(rows: [[Double]], labels: [Bool], iterations: Int = 400, learningRate: Double = 0.5, lambda: Double = 0.01) -> [Double] {
        let data = zip(rows, labels).map { ($0 + [1], $1 ? 1.0 : 0.0) }
        guard let width = data.first?.0.count else { return [] }
        var weights = [Double](repeating: 0, count: width)
        let n = Double(data.count)
        for _ in 0..<iterations {
            var gradient = [Double](repeating: 0, count: width)
            for (x, y) in data {
                let error = LinearAlgebra.sigmoid(LinearAlgebra.dot(weights, x)) - y
                for j in 0..<width { gradient[j] += error * x[j] }
            }
            for j in 0..<width {
                let regularization = j == width - 1 ? 0 : lambda * weights[j]
                weights[j] -= learningRate * (gradient[j] / n + regularization)
            }
        }
        return weights
    }
}
