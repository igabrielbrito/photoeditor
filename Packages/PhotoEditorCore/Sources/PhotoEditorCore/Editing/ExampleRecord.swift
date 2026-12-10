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
    /// Luz do assunto e do fundo (exemplos antigos não têm).
    public var subject: SubjectStats?
    /// Cores da foto original.
    public var color: ColorStats?
    /// O que o macOS reconheceu na foto.
    public var sceneLabels: [SceneLabel]?
    /// Rostos (posição, expressão).
    public var faces: [FaceInfo]?
    public var peopleCount: Int?
    public var handsRaised: Int?
    /// Lente e configurações (o ajuste muda de lente para lente).
    public var lensModel: String?
    public var aperture: Double?
    public var focalLength: Double?
    public var shutterSeconds: Double?
    /// Contraste, névoa e luzes fortes da foto original.
    public var tone: ToneStats?
    /// Nitidez geral e áreas estouradas/pretas da foto original.
    public var sharpness: Double?
    public var highlightClip: Double?
    public var shadowClip: Double?
    /// O que o app tinha gravado nesta foto antes de você corrigir no Lightroom.
    public var appSettings: DevelopSettings?
    public var appPresetID: String?
    /// Quando a foto foi tirada e quando você a editou (para dar mais peso ao recente).
    public var capturedAt: Date?
    public var editedAt: Date?
    /// De quem é a foto (para os estilos do perfil).
    public var cameraSerial: String?
    public var cameraOwner: String?
    /// Evento do app de onde veio (as correções do mesmo evento valem mais).
    public var sessionID: UUID?
    /// Como a luz foi medida (2 = no RAW).
    public var meteringVersion: Int?
    /// Tamanho e orientação (para repetir o seu recorte).
    public var orientation: Int?
    public var horizonAngle: Double?
    /// Intensidade escolhida no evento de onde veio a edição (nil = inteira).
    public var intensity: StyleIntensity?
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init(id: String, fileName: String, featurePrint: [Float], iso: Double?, meanLuma: Double, asShotTemperature: Double?, asShotTint: Double?, cameraModel: String?, presetID: String?, settings: DevelopSettings, addedAt: Date = Date(), source: String? = nil, usedDenoise: Bool? = nil, subject: SubjectStats? = nil, color: ColorStats? = nil, sceneLabels: [SceneLabel]? = nil, faces: [FaceInfo]? = nil, peopleCount: Int? = nil, handsRaised: Int? = nil) {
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
        self.subject = subject
        self.color = color
        self.sceneLabels = sceneLabels
        self.faces = faces
        self.peopleCount = peopleCount
        self.handsRaised = handsRaised
    }

    /// Cria o exemplo a partir da análise da foto original e dos ajustes que você deixou nela.
    public init(id: String, analysis: PhotoAnalysis, featurePrint: [Float], presetID: String?, settings: DevelopSettings, addedAt: Date = Date(), source: String? = nil, usedDenoise: Bool? = nil) {
        self.init(
            id: id,
            fileName: analysis.id,
            featurePrint: featurePrint,
            iso: analysis.iso,
            meanLuma: analysis.exposure.meanLuma,
            asShotTemperature: analysis.asShotTemperature,
            asShotTint: analysis.asShotTint,
            cameraModel: analysis.cameraModel,
            presetID: presetID,
            settings: settings,
            addedAt: addedAt,
            source: source,
            usedDenoise: usedDenoise,
            subject: analysis.subject,
            color: analysis.color,
            sceneLabels: analysis.sceneLabels.map { Array($0.prefix(12)) },
            faces: analysis.faces.isEmpty ? nil : analysis.faces,
            peopleCount: analysis.peopleCount,
            handsRaised: analysis.handsRaised
        )
        lensModel = analysis.lensModel
        aperture = analysis.aperture
        focalLength = analysis.focalLength
        shutterSeconds = analysis.shutterSeconds
        tone = analysis.tone
        sharpness = analysis.sharpness
        highlightClip = analysis.exposure.highlightClip
        shadowClip = analysis.exposure.shadowClip
        capturedAt = analysis.captureDate
        cameraSerial = analysis.cameraSerial
        cameraOwner = analysis.cameraOwner
        meteringVersion = analysis.meteringVersion
        orientation = analysis.orientation
        horizonAngle = analysis.horizonAngle
        pixelWidth = analysis.pixelWidth
        pixelHeight = analysis.pixelHeight
    }

    /// Você deixou esta foto em preto e branco.
    public var isMonochrome: Bool { Monochrome.isMonochrome(settings) }

    /// Tem as informações da análise nova (assunto, cor e cena).
    public var hasDeepAnalysis: Bool { subject != nil || color != nil || sceneLabels != nil }

    /// Analisada pela versão atual (com as medidas de luz da 0.4, que vêm junto
    /// com lente e abertura).
    public var hasCurrentAnalysis: Bool { hasDeepAnalysis && tone != nil && (meteringVersion ?? 0) >= 2 }

    /// A foto vista como uma análise (para prever os ajustes dela na avaliação).
    public var analysis: PhotoAnalysis {
        var result = PhotoAnalysis(
            id: fileName,
            captureDate: capturedAt,
            cameraModel: cameraModel,
            lensModel: lensModel,
            iso: iso,
            shutterSeconds: shutterSeconds,
            aperture: aperture,
            focalLength: focalLength,
            asShotTemperature: asShotTemperature,
            asShotTint: asShotTint,
            sharpness: sharpness ?? 0,
            exposure: ExposureStats(meanLuma: meanLuma, highlightClip: highlightClip ?? 0, shadowClip: shadowClip ?? 0),
            faces: faces ?? [],
            featurePrint: featurePrint,
            subject: subject,
            color: color,
            sceneLabels: sceneLabels,
            peopleCount: peopleCount,
            handsRaised: handsRaised,
            tone: tone
        )
        result.cameraSerial = cameraSerial
        result.cameraOwner = cameraOwner
        result.meteringVersion = meteringVersion
        result.orientation = orientation
        result.horizonAngle = horizonAngle
        result.pixelWidth = pixelWidth
        result.pixelHeight = pixelHeight
        return result
    }
}
