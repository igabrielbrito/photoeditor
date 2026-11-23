import Foundation

/// Uma foto que você já editou, usada como referência para a pré-edição.
public struct ExampleRecord: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var fileName: String
    public var featurePrint: [Float]
    public var iso: Double?
    public var meanLuma: Double
    public var asShotTemperature: Double?
    public var asShotTint: Double?
    public var cameraModel: String?
    /// Preset reconhecido nos ajustes desta foto (se algum combinar).
    public var presetID: String?
    /// Ajustes finais que você deixou nesta foto.
    public var settings: DevelopSettings
    public var addedAt: Date

    public init(id: String, fileName: String, featurePrint: [Float], iso: Double?, meanLuma: Double, asShotTemperature: Double?, asShotTint: Double?, cameraModel: String?, presetID: String?, settings: DevelopSettings, addedAt: Date = Date()) {
        self.id = id
        self.fileName = fileName
        self.featurePrint = featurePrint
        self.iso = iso
        self.meanLuma = meanLuma
        self.asShotTemperature = asShotTemperature
        self.asShotTint = asShotTint
        self.cameraModel = cameraModel
        self.presetID = presetID
        self.settings = settings
        self.addedAt = addedAt
    }
}

/// Descobre qual preset foi aplicado numa foto editada, comparando os ajustes.
///
/// O XMP não guarda o nome do preset usado. Mas cada preset tem uma
/// "assinatura" (curvas, HSL, color grading, perfil...) que costuma ficar
/// intacta mesmo depois dos retoques de exposição e temperatura.
public enum PresetMatcher {
    /// Ajustes que você costuma mexer foto a foto: não entram na assinatura.
    public static let perPhotoKeys: Set<String> = [
        "Version", "ProcessVersion", "HasSettings", "AlreadyApplied", "HasCrop", "WhiteBalance",
        "Temperature", "Tint", "IncrementalTemperature", "IncrementalTint", "Exposure2012", "Exposure",
        "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012", "Clarity2012",
        "Texture", "Dehaze", "Vibrance", "Saturation", "CropTop", "CropLeft", "CropBottom", "CropRight",
        "CropAngle", "CropConstrainToWarp", "Orientation", "RawFileName", "AutoLateralCA",
        "LensProfileEnable", "LensProfileSetup", "LensProfileName", "LensProfileFilename",
        "LensProfileDigest", "LensProfileIsEmbedded", "LensManualDistortionAmount", "LensProfileDistortionScale",
        "LensProfileVignettingScale", "PerspectiveUpright", "UprightVersion", "UprightCenterMode",
        "UprightCenterNormX", "UprightCenterNormY", "UprightFocalMode", "UprightFocalLength35mm",
        "UprightPreview", "UprightTransformCount", "UprightFourSegmentsCount", "UprightDependentDigest",
        "UprightGuidedDependentDigest", "UprightTransform_0", "UprightTransform_1", "UprightTransform_2",
        "UprightTransform_3", "UprightTransform_4", "UprightTransform_5", "UprightFourSegments_0",
        "UprightFourSegments_1", "UprightFourSegments_2", "UprightFourSegments_3"
    ]

    /// Elementos que mudam foto a foto (máscaras, retoques) e não identificam preset.
    public static let perPhotoElements: Set<String> = [
        "MaskGroupBasedCorrections", "RetouchAreas", "CircularGradientBasedCorrections",
        "GradientBasedCorrections", "PaintBasedCorrections", "History"
    ]

    public static func signatureMatch(of preset: LightroomPreset, in settings: DevelopSettings) -> (score: Double, compared: Int) {
        var compared = 0
        var matched = 0.0
        for (key, presetValue) in preset.settings.values where !perPhotoKeys.contains(key) {
            compared += 1
            guard let value = settings.values[key] else { continue }
            if value == presetValue {
                matched += 1
            } else if let a = DevelopSettings.parseNumber(value), let b = DevelopSettings.parseNumber(presetValue) {
                let tolerance = max(0.5, abs(b) * 0.02)
                if abs(a - b) <= tolerance { matched += 1 }
            }
        }
        for element in preset.settings.elements where !perPhotoElements.contains(element.localName) {
            compared += 1
            if settings.elements.contains(element) { matched += 1 }
        }
        guard compared > 0 else { return (0, 0) }
        return (matched / Double(compared), compared)
    }

    /// O preset que melhor explica os ajustes, se a semelhança for convincente.
    public static func bestMatch(for settings: DevelopSettings, among presets: [LightroomPreset], minimumScore: Double = 0.7, minimumCompared: Int = 3) -> LightroomPreset? {
        var best: (preset: LightroomPreset, score: Double, compared: Int)?
        for preset in presets {
            let result = signatureMatch(of: preset, in: settings)
            guard result.compared >= minimumCompared, result.score >= minimumScore else { continue }
            if best == nil || result.score > best!.score || (result.score == best!.score && result.compared > best!.compared) {
                best = (preset, result.score, result.compared)
            }
        }
        return best?.preset
    }
}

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

    public init(presetID: String?, settings: DevelopSettings, source: Source, referenceFiles: [String] = []) {
        self.presetID = presetID
        self.settings = settings
        self.source = source
        self.referenceFiles = referenceFiles
    }
}

/// Escolhe o preset e calcula os ajustes de cada foto.
public struct EditPlanner {
    public let presets: [LightroomPreset]
    public let examples: [ExampleRecord]
    public let settings: EditingSettings

    public init(presets: [LightroomPreset], examples: [ExampleRecord], settings: EditingSettings) {
        self.presets = presets
        self.examples = examples
        self.settings = settings
    }

    var defaultPreset: LightroomPreset? {
        if let id = settings.defaultPresetID, let preset = presets.first(where: { $0.id == id }) { return preset }
        return nil
    }

    public var canUseExamples: Bool {
        settings.learnFromExamples && examples.count >= max(1, settings.minimumExamples)
    }

    public func plan(for photo: PhotoAnalysis, batch: BatchStats) -> EditPlan {
        guard settings.enabled else { return EditPlan(presetID: nil, settings: .empty, source: .none) }
        if canUseExamples, photo.featurePrint != nil, let plan = planFromExamples(photo) {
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

    // MARK: - Modo aprendizado (vizinhos mais parecidos)

    struct Neighbor {
        let example: ExampleRecord
        let weight: Double
    }

    func neighbors(of photo: PhotoAnalysis) -> [Neighbor] {
        guard let print = photo.featurePrint else { return [] }
        let scored: [(ExampleRecord, Double)] = examples.map { example in
            var distance = Stats.euclideanDistance(print, example.featurePrint)
            if let iso = photo.iso, let exampleISO = example.iso, iso > 0, exampleISO > 0 {
                distance += 0.08 * abs(log2(iso / exampleISO))
            }
            distance += 1.2 * abs(photo.exposure.meanLuma - example.meanLuma)
            if let a = photo.asShotTemperature, let b = example.asShotTemperature {
                distance += abs(Stats.mired(a) - Stats.mired(b)) / 150
            }
            return (example, distance)
        }
        let k = max(1, settings.neighbors)
        return scored.sorted { $0.1 < $1.1 }.prefix(k).map { Neighbor(example: $0.0, weight: 1 / ($0.1 + 0.05)) }
    }

    func planFromExamples(_ photo: PhotoAnalysis) -> EditPlan? {
        let nearby = neighbors(of: photo)
        guard !nearby.isEmpty else { return nil }
        let totalWeight = nearby.reduce(0.0) { $0 + $1.weight }

        // 1. Preset: voto ponderado dos vizinhos.
        var votes: [String: Double] = [:]
        for neighbor in nearby {
            if let id = neighbor.example.presetID { votes[id, default: 0] += neighbor.weight }
        }
        let winner = votes.max(by: { $0.value < $1.value })
        var preset: LightroomPreset?
        if let winner, winner.value / totalWeight >= 0.4 {
            preset = presets.first(where: { $0.id == winner.key })
        }
        if preset == nil { preset = defaultPreset }

        // Vizinhos que usaram o mesmo preset descrevem melhor os retoques.
        let relevant: [Neighbor] = {
            guard let id = preset?.id else { return nearby }
            let same = nearby.filter { $0.example.presetID == id }
            return same.count >= 2 ? same : nearby
        }()

        // 2. Base: o preset, ou os ajustes completos do vizinho mais próximo.
        var result = preset?.settings ?? relevant[0].example.settings.removingPresetMetadata()

        // 3. Ajustes numéricos: média ponderada do que você fez nas fotos parecidas.
        let skip: Set<String> = ["Version", "ProcessVersion", "Temperature", "Tint", "HasSettings"]
        var keys = Set<String>()
        for neighbor in relevant {
            for (key, value) in neighbor.example.settings.values where !skip.contains(key) && DevelopSettings.parseNumber(value) != nil {
                keys.insert(key)
            }
        }
        let relevantWeight = relevant.reduce(0.0) { $0 + $1.weight }
        for key in keys where !key.hasPrefix("Crop") {
            let base = result.double(key) ?? 0
            var sum = 0.0
            for neighbor in relevant {
                sum += (neighbor.example.settings.double(key) ?? base) * neighbor.weight
            }
            let predicted = sum / relevantWeight
            let epsilon = key.hasPrefix("Exposure") ? 0.03 : 0.5
            if abs(predicted - base) >= epsilon {
                result.setNumber(key, key.hasPrefix("Exposure") ? (predicted * 20).rounded() / 20 : predicted.rounded())
            }
        }

        // 4. Balanço de branco relativo ao "como fotografado" de cada foto.
        let wbNeighbors = relevant.filter { $0.example.settings.double("Temperature") != nil && $0.example.asShotTemperature != nil }
        if let photoAsShot = photo.asShotTemperature, !wbNeighbors.isEmpty {
            let weight = wbNeighbors.reduce(0.0) { $0 + $1.weight }
            let miredShift = wbNeighbors.reduce(0.0) { partial, neighbor in
                let finalMired = Stats.mired(neighbor.example.settings.double("Temperature")!)
                let asShotMired = Stats.mired(neighbor.example.asShotTemperature!)
                return partial + (finalMired - asShotMired) * neighbor.weight
            } / weight
            let kelvin = Stats.kelvin(fromMired: Stats.mired(photoAsShot) + miredShift)
            result.values["WhiteBalance"] = "Custom"
            result.setNumber("Temperature", (kelvin / 50).rounded() * 50)

            let tintNeighbors = wbNeighbors.filter { $0.example.settings.double("Tint") != nil && $0.example.asShotTint != nil }
            if let photoTint = photo.asShotTint, !tintNeighbors.isEmpty {
                let tintWeight = tintNeighbors.reduce(0.0) { $0 + $1.weight }
                let tintShift = tintNeighbors.reduce(0.0) { partial, neighbor in
                    partial + (neighbor.example.settings.double("Tint")! - neighbor.example.asShotTint!) * neighbor.weight
                } / tintWeight
                result.setNumber("Tint", (photoTint + tintShift).rounded())
            }
        }

        finalize(&result)
        return EditPlan(
            presetID: preset?.id,
            settings: result,
            source: .examples,
            referenceFiles: relevant.prefix(3).map(\.example.fileName)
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
