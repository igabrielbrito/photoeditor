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
    /// De onde veio (nome do evento ou da pasta). Usado para avaliar a precisão
    /// sem misturar fotos do mesmo evento.
    public var source: String?
    /// Você usou Denoise nesta foto (nil = não dá para saber).
    public var usedDenoise: Bool?

    public init(id: String, fileName: String, featurePrint: [Float], iso: Double?, meanLuma: Double, asShotTemperature: Double?, asShotTint: Double?, cameraModel: String?, presetID: String?, settings: DevelopSettings, addedAt: Date = Date(), source: String? = nil, usedDenoise: Bool? = nil) {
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
        self.source = source
        self.usedDenoise = usedDenoise
    }

    /// A foto vista como uma análise (para prever os ajustes dela na avaliação).
    public var analysis: PhotoAnalysis {
        PhotoAnalysis(
            id: fileName,
            cameraModel: cameraModel,
            iso: iso,
            asShotTemperature: asShotTemperature,
            asShotTint: asShotTint,
            sharpness: 0,
            exposure: ExposureStats(meanLuma: meanLuma, highlightClip: 0, shadowClip: 0),
            featurePrint: featurePrint
        )
    }
}
