import Foundation

/// Estatísticas do evento inteiro, usadas para uniformizar as fotos.
public struct BatchStats: Equatable, Sendable {
    public var medianLinearLuma: Double
    public var medianAsShotMired: Double?

    public init(medianLinearLuma: Double, medianAsShotMired: Double?) {
        self.medianLinearLuma = medianLinearLuma
        self.medianAsShotMired = medianAsShotMired
    }

    public init(photos: [PhotoAnalysis]) {
        medianLinearLuma = Stats.median(photos.map(\.exposure.linearLuma))
        let mireds = photos.compactMap(\.asShotTemperature).map(Stats.mired)
        medianAsShotMired = mireds.isEmpty ? nil : Stats.median(mireds)
    }
}

/// Resultado da pré-edição de uma foto.
public struct EditPlan: Equatable, Codable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// Aprendido das fotos que você já editou.
        case examples
        /// Preset padrão do perfil + uniformização.
        case preset
        /// Pré-edição desligada ou sem preset.
        case none
    }

    public var presetID: String?
    public var settings: DevelopSettings
    public var source: Source
    /// Fotos de referência usadas (para mostrar "baseado em IMG_0042, IMG_0107...").
    public var referenceFiles: [String]
    /// Método usado quando a origem é "examples".
    public var method: PredictionMethod?
    /// Quão convicta foi a escolha do preset (0–1).
    public var confidence: Double?
    /// Você provavelmente usaria Denoise nesta foto.
    public var denoiseSuggested: Bool?

    public init(presetID: String?, settings: DevelopSettings, source: Source, referenceFiles: [String] = [], method: PredictionMethod? = nil, confidence: Double? = nil, denoiseSuggested: Bool? = nil) {
        self.presetID = presetID
        self.settings = settings
        self.source = source
        self.referenceFiles = referenceFiles
        self.method = method
        self.confidence = confidence
        self.denoiseSuggested = denoiseSuggested
    }
}

/// Uma foto de exemplo parecida com a foto nova, com o peso da semelhança.
public struct Neighbor: Sendable {
    public let example: ExampleRecord
    public let weight: Double

    public init(example: ExampleRecord, weight: Double) {
        self.example = example
        self.weight = weight
    }
}

/// Escolhe o preset e calcula os ajustes de cada foto.
///
/// Três maneiras de usar as fotos que você já editou:
/// - **semelhança**: procura as fotos mais parecidas e repete o que você fez nelas;
/// - **modelo**: um modelo treinado no Mac prevê preset e ajustes;
/// - **combinado**: a média dos dois.
/// No modo automático, usa o que acertou mais na última avaliação.
public struct EditPlanner {
    public let presets: [LightroomPreset]
    public let examples: [ExampleRecord]
    public let settings: EditingSettings
    public let model: TrainedModel?
    /// Melhor método segundo a última avaliação (usado no modo automático).
    public let preferredMethod: PredictionMethod?

    public init(presets: [LightroomPreset], examples: [ExampleRecord], settings: EditingSettings, model: TrainedModel? = nil, preferredMethod: PredictionMethod? = nil) {
        self.presets = presets
        self.examples = examples
        self.settings = settings
        self.model = model
        self.preferredMethod = preferredMethod
    }

    var defaultPreset: LightroomPreset? {
        if let id = settings.defaultPresetID, let preset = presets.first(where: { $0.id == id }) { return preset }
        return nil
    }

    public var canUseExamples: Bool {
        settings.learnFromExamples && examples.count >= max(1, settings.minimumExamples)
    }

    /// Método efetivo (resolvendo o automático e a falta de modelo).
    public var resolvedMethod: PredictionMethod {
        var method = settings.method
        if method == .automatic { method = preferredMethod ?? .neighbors }
        if method == .automatic { method = .neighbors }
        if (method == .model || method == .combined) && model == nil { method = .neighbors }
        return method
    }

    public func plan(for photo: PhotoAnalysis, batch: BatchStats) -> EditPlan {
        guard settings.enabled else { return EditPlan(presetID: nil, settings: .empty, source: .none) }
        if canUseExamples, photo.featurePrint != nil, let plan = planFromExamples(photo, method: resolvedMethod) {
            return plan
        }
        return planFromPreset(photo, batch: batch)
    }

    // MARK: - Modo preset (sem exemplos)

    func planFromPreset(_ photo: PhotoAnalysis, batch: BatchStats) -> EditPlan {
        let preset = defaultPreset
        var result = preset?.settings ?? .empty

        if settings.harmonizeExposure, batch.medianLinearLuma > 0 {
            let ev = log2(batch.medianLinearLuma / photo.exposure.linearLuma)
            let shift = Stats.clamp(ev * settings.exposureStrength, -settings.maxExposureShift, settings.maxExposureShift)
            let base = result.double("Exposure2012") ?? 0
            let rounded = ((base + shift) * 20).rounded() / 20 // passos de 0,05 EV
            if abs(rounded - base) >= 0.05 { result.setNumber("Exposure2012", rounded) }
        }

        let presetFixesWhiteBalance = result.values["WhiteBalance"] == "Custom" && result.values["Temperature"] != nil
        if settings.harmonizeWhiteBalance, !presetFixesWhiteBalance,
           let target = batch.medianAsShotMired, let asShot = photo.asShotTemperature {
            let current = Stats.mired(asShot)
            let mired = current + (target - current) * Stats.clamp(settings.whiteBalanceStrength, 0, 1)
            result.values["WhiteBalance"] = "Custom"
            result.setNumber("Temperature", (Stats.kelvin(fromMired: mired) / 50).rounded() * 50)
            if let tint = photo.asShotTint { result.setNumber("Tint", tint.rounded()) }
        }

        finalize(&result)
        let source: EditPlan.Source = result.isEmpty ? .none : .preset
        return EditPlan(presetID: preset?.id, settings: result, source: source)
    }

    // MARK: - Aprendizado

    func planFromExamples(_ photo: PhotoAnalysis, method: PredictionMethod, neighbors injected: [Neighbor]? = nil) -> EditPlan? {
        let prediction: EditPrediction?
        switch method {
        case .model:
            prediction = modelPrediction(photo) ?? neighborPrediction(photo, neighbors: injected ?? neighbors(of: photo))
        case .combined:
            let fromNeighbors = neighborPrediction(photo, neighbors: injected ?? neighbors(of: photo))
            let fromModel = modelPrediction(photo)
            switch (fromNeighbors, fromModel) {
            case let (a?, b?): prediction = EditPrediction.blend(a, b)
            case let (a?, nil): prediction = a
            case let (nil, b?): prediction = b
            default: prediction = nil
            }
        case .neighbors, .automatic:
            prediction = neighborPrediction(photo, neighbors: injected ?? neighbors(of: photo))
        }
        guard let prediction else { return nil }
        return compose(prediction, method: method, photo: photo)
    }

    // MARK: Semelhança (vizinhos mais próximos)

    public func distance(_ photo: PhotoAnalysis, _ example: ExampleRecord, featureDistance: Double? = nil) -> Double {
        let weights = settings.neighborWeights
        var distance = featureDistance ?? photo.featurePrint.map { Stats.euclideanDistance($0, example.featurePrint) } ?? .infinity
        if let iso = photo.iso, let exampleISO = example.iso, iso > 0, exampleISO > 0 {
            distance += weights.iso * abs(log2(iso / exampleISO))
        }
        distance += weights.luma * abs(photo.exposure.meanLuma - example.meanLuma)
        if let a = photo.asShotTemperature, let b = example.asShotTemperature {
            distance += weights.whiteBalance * abs(Stats.mired(a) - Stats.mired(b))
        }
        return distance
    }

    public func neighbors(of photo: PhotoAnalysis) -> [Neighbor] {
        guard photo.featurePrint != nil else { return [] }
        let scored = examples.map { ($0, distance(photo, $0)) }
        return Self.nearest(scored, k: settings.neighborWeights.neighbors)
    }

    static func nearest(_ scored: [(ExampleRecord, Double)], k: Int) -> [Neighbor] {
        let count = max(1, k)
        return scored
            .filter { $0.1.isFinite }
            .sorted { $0.1 < $1.1 }
            .prefix(count)
            .map { Neighbor(example: $0.0, weight: 1 / ($0.1 + 0.05)) }
    }

    func neighborPrediction(_ photo: PhotoAnalysis, neighbors nearby: [Neighbor]) -> EditPrediction? {
        guard !nearby.isEmpty else { return nil }
        let totalWeight = nearby.reduce(0.0) { $0 + $1.weight }

        // 1. Preset: voto ponderado dos vizinhos.
        var votes: [String: Double] = [:]
        for neighbor in nearby {
            if let id = neighbor.example.presetID { votes[id, default: 0] += neighbor.weight }
        }
        var scores: [String: Double] = [:]
        for (id, vote) in votes { scores[id] = vote / totalWeight }
        var presetID: String?
        if let winner = scores.max(by: { $0.value < $1.value }), winner.value >= 0.4, presets.contains(where: { $0.id == winner.key }) {
            presetID = winner.key
        }
        if presetID == nil { presetID = defaultPreset?.id }
        let preset = presets.first(where: { $0.id == presetID })

        // Vizinhos que usaram o mesmo preset descrevem melhor os retoques.
        let relevant: [Neighbor] = {
            guard let id = preset?.id else { return nearby }
            let same = nearby.filter { $0.example.presetID == id }
            return same.count >= 2 ? same : nearby
        }()
        let base = preset?.settings ?? relevant[0].example.settings.removingPresetMetadata()

        // 2. Ajustes numéricos: média ponderada do que você fez nas fotos parecidas.
        let skip: Set<String> = ["Version", "ProcessVersion", "Temperature", "Tint", "HasSettings"]
        var keys = Set<String>()
        for neighbor in relevant {
            for (key, value) in neighbor.example.settings.values where !skip.contains(key) && !key.hasPrefix("Crop") && DevelopSettings.parseNumber(value) != nil {
                keys.insert(key)
            }
        }
        let relevantWeight = relevant.reduce(0.0) { $0 + $1.weight }
        var values: [String: Double] = [:]
        for key in keys {
            let baseValue = base.double(key) ?? 0
            var sum = 0.0
            for neighbor in relevant {
                sum += (neighbor.example.settings.double(key) ?? baseValue) * neighbor.weight
            }
            values[key] = sum / relevantWeight
        }

        // 3. Balanço de branco relativo ao "como fotografado" de cada foto.
        var temperature: Double?
        var tint: Double?
        let wbNeighbors = relevant.filter { $0.example.settings.double("Temperature") != nil && $0.example.asShotTemperature != nil }
        if let photoAsShot = photo.asShotTemperature, !wbNeighbors.isEmpty {
            let weight = wbNeighbors.reduce(0.0) { $0 + $1.weight }
            let miredShift = wbNeighbors.reduce(0.0) { partial, neighbor in
                let finalMired = Stats.mired(neighbor.example.settings.double("Temperature")!)
                let asShotMired = Stats.mired(neighbor.example.asShotTemperature!)
                return partial + (finalMired - asShotMired) * neighbor.weight
            } / weight
            temperature = Stats.kelvin(fromMired: Stats.mired(photoAsShot) + miredShift)

            let tintNeighbors = wbNeighbors.filter { $0.example.settings.double("Tint") != nil && $0.example.asShotTint != nil }
            if let photoTint = photo.asShotTint, !tintNeighbors.isEmpty {
                let tintWeight = tintNeighbors.reduce(0.0) { $0 + $1.weight }
                let tintShift = tintNeighbors.reduce(0.0) { partial, neighbor in
                    partial + (neighbor.example.settings.double("Tint")! - neighbor.example.asShotTint!) * neighbor.weight
                } / tintWeight
                tint = photoTint + tintShift
            }
        }

        // 4. Denoise: voto dos vizinhos em que dá para saber.
        var denoise: Double?
        let denoiseKnown = nearby.filter { $0.example.usedDenoise != nil }
        if !denoiseKnown.isEmpty {
            let knownWeight = denoiseKnown.reduce(0.0) { $0 + $1.weight }
            denoise = denoiseKnown.reduce(0.0) { $0 + ($1.example.usedDenoise == true ? $1.weight : 0) } / knownWeight
        }

        return EditPrediction(
            presetID: preset?.id,
            presetScores: scores,
            values: values,
            temperature: temperature,
            tint: tint,
            denoise: denoise,
            fallbackSettings: preset == nil ? base : nil,
            references: relevant.prefix(3).map(\.example.fileName)
        )
    }

    // MARK: Modelo treinado

    func modelPrediction(_ photo: PhotoAnalysis) -> EditPrediction? {
        guard let model, let input = LearningInput(photo) else { return nil }
        return model.predict(input, presets: presets)
    }

    // MARK: Previsão → ajustes

    func compose(_ prediction: EditPrediction, method: PredictionMethod, photo: PhotoAnalysis) -> EditPlan {
        let preset = presets.first(where: { $0.id == prediction.presetID })
        var result = preset?.settings ?? prediction.fallbackSettings ?? defaultPreset?.settings ?? .empty

        for (key, predicted) in prediction.values {
            guard predicted.isFinite else { continue }
            let base = result.double(key) ?? 0
            let epsilon = key.hasPrefix("Exposure") ? 0.03 : 0.5
            guard abs(predicted - base) >= epsilon else { continue }
            if key.hasPrefix("Exposure") {
                result.setNumber(key, Stats.clamp((predicted * 20).rounded() / 20, -5, 5))
            } else {
                let decimals = DevelopSettings.decimals(for: key, previous: result[key])
                result.setNumber(key, decimals == 0 ? predicted.rounded() : predicted)
            }
        }
        if let temperature = prediction.temperature, temperature.isFinite {
            result.values["WhiteBalance"] = "Custom"
            result.setNumber("Temperature", Stats.clamp((temperature / 50).rounded() * 50, 2000, 50000))
            if let tint = prediction.tint, tint.isFinite {
                result.setNumber("Tint", Stats.clamp(tint.rounded(), -150, 150))
            }
        }

        finalize(&result)
        let suggestDenoise = settings.suggestDenoise ? prediction.denoise.map { $0 >= 0.5 } : nil
        return EditPlan(
            presetID: preset?.id,
            settings: result,
            source: .examples,
            referenceFiles: prediction.references,
            method: method,
            confidence: prediction.confidence,
            denoiseSuggested: suggestDenoise
        )
    }

    func finalize(_ settings: inout DevelopSettings) {
        guard !settings.isEmpty else { return }
        if settings.values["ProcessVersion"] == nil {
            settings.values["ProcessVersion"] = self.settings.fallbackProcessVersion
        }
        if settings.values["AlreadyApplied"] == nil {
            settings.values["AlreadyApplied"] = "False"
        }
    }
}
