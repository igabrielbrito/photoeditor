import Foundation

/// Uma foto que você já editou, usada como referência para a pré-edição.
public struct ExampleRecord: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var fileName: String
    public var featurePrint: [Float]
    /// Versão da conta do macOS que gerou o vetor (ver `FeaturePrint`).
    public var printRevision: Int?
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
    /// Para quem vale a correção (nil = para o perfil).
    public var scope: LearningScope?
    /// Como a luz foi medida (2 = no RAW).
    public var meteringVersion: Int?
    /// Tamanho e orientação (para repetir o seu recorte).
    public var orientation: Int?
    public var horizonAngle: Double?
    /// Intensidade escolhida no evento de onde veio a edição (nil = inteira).
    public var intensity: StyleIntensity?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    /// Onde estava o original (para refazer a impressão digital, se um dia precisar).
    public var originalPath: String?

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
        printRevision = analysis.printRevision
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

    enum CodingKeys: String, CodingKey {
        case id, fileName, featurePrint, printRevision, iso, meanLuma, asShotTemperature, asShotTint, cameraModel, presetID, settings, addedAt
        case source, usedDenoise, subject, color, sceneLabels, faces, peopleCount, handsRaised, lensModel, aperture, focalLength
        case shutterSeconds, tone, sharpness, highlightClip, shadowClip, appSettings, appPresetID, capturedAt, editedAt
        case cameraSerial, cameraOwner, sessionID, scope, meteringVersion, orientation, horizonAngle, intensity, pixelWidth, pixelHeight, originalPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        self.init(
            id: id,
            fileName: c.value(.fileName, or: id),
            featurePrint: c.floats(.featurePrint) ?? [],
            iso: c.optional(.iso),
            meanLuma: c.value(.meanLuma, or: 0.4),
            asShotTemperature: c.optional(.asShotTemperature),
            asShotTint: c.optional(.asShotTint),
            cameraModel: c.optional(.cameraModel),
            presetID: c.optional(.presetID),
            // Sem os ajustes não há o que aprender com a foto.
            settings: try c.decode(DevelopSettings.self, forKey: .settings),
            addedAt: c.value(.addedAt, or: Date()),
            source: c.optional(.source),
            usedDenoise: c.optional(.usedDenoise),
            subject: c.optional(.subject),
            color: c.optional(.color),
            sceneLabels: c.optional(.sceneLabels),
            faces: c.optional(.faces),
            peopleCount: c.optional(.peopleCount),
            handsRaised: c.optional(.handsRaised)
        )
        printRevision = c.optional(.printRevision)
        lensModel = c.optional(.lensModel)
        aperture = c.optional(.aperture)
        focalLength = c.optional(.focalLength)
        shutterSeconds = c.optional(.shutterSeconds)
        tone = c.optional(.tone)
        sharpness = c.optional(.sharpness)
        highlightClip = c.optional(.highlightClip)
        shadowClip = c.optional(.shadowClip)
        appSettings = c.optional(.appSettings)
        appPresetID = c.optional(.appPresetID)
        capturedAt = c.optional(.capturedAt)
        editedAt = c.optional(.editedAt)
        cameraSerial = c.optional(.cameraSerial)
        cameraOwner = c.optional(.cameraOwner)
        sessionID = c.optional(.sessionID)
        scope = c.optional(.scope)
        meteringVersion = c.optional(.meteringVersion)
        orientation = c.optional(.orientation)
        horizonAngle = c.optional(.horizonAngle)
        intensity = c.optional(.intensity)
        pixelWidth = c.optional(.pixelWidth)
        pixelHeight = c.optional(.pixelHeight)
        originalPath = c.optional(.originalPath)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(fileName, forKey: .fileName)
        try c.encodeFloats(featurePrint, forKey: .featurePrint)
        try c.encodeIfPresent(printRevision, forKey: .printRevision)
        try c.encodeIfPresent(iso, forKey: .iso)
        try c.encode(meanLuma, forKey: .meanLuma)
        try c.encodeIfPresent(asShotTemperature, forKey: .asShotTemperature)
        try c.encodeIfPresent(asShotTint, forKey: .asShotTint)
        try c.encodeIfPresent(cameraModel, forKey: .cameraModel)
        try c.encodeIfPresent(presetID, forKey: .presetID)
        try c.encode(settings, forKey: .settings)
        try c.encode(addedAt, forKey: .addedAt)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(usedDenoise, forKey: .usedDenoise)
        try c.encodeIfPresent(subject, forKey: .subject)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(sceneLabels, forKey: .sceneLabels)
        try c.encodeIfPresent(faces, forKey: .faces)
        try c.encodeIfPresent(peopleCount, forKey: .peopleCount)
        try c.encodeIfPresent(handsRaised, forKey: .handsRaised)
        try c.encodeIfPresent(lensModel, forKey: .lensModel)
        try c.encodeIfPresent(aperture, forKey: .aperture)
        try c.encodeIfPresent(focalLength, forKey: .focalLength)
        try c.encodeIfPresent(shutterSeconds, forKey: .shutterSeconds)
        try c.encodeIfPresent(tone, forKey: .tone)
        try c.encodeIfPresent(sharpness, forKey: .sharpness)
        try c.encodeIfPresent(highlightClip, forKey: .highlightClip)
        try c.encodeIfPresent(shadowClip, forKey: .shadowClip)
        try c.encodeIfPresent(appSettings, forKey: .appSettings)
        try c.encodeIfPresent(appPresetID, forKey: .appPresetID)
        try c.encodeIfPresent(capturedAt, forKey: .capturedAt)
        try c.encodeIfPresent(editedAt, forKey: .editedAt)
        try c.encodeIfPresent(cameraSerial, forKey: .cameraSerial)
        try c.encodeIfPresent(cameraOwner, forKey: .cameraOwner)
        try c.encodeIfPresent(sessionID, forKey: .sessionID)
        try c.encodeIfPresent(scope, forKey: .scope)
        try c.encodeIfPresent(meteringVersion, forKey: .meteringVersion)
        try c.encodeIfPresent(orientation, forKey: .orientation)
        try c.encodeIfPresent(horizonAngle, forKey: .horizonAngle)
        try c.encodeIfPresent(intensity, forKey: .intensity)
        try c.encodeIfPresent(pixelWidth, forKey: .pixelWidth)
        try c.encodeIfPresent(pixelHeight, forKey: .pixelHeight)
        try c.encodeIfPresent(originalPath, forKey: .originalPath)
    }

    /// Vale para os próximos eventos do perfil (senão, só para o dele).
    public var teachesProfile: Bool { (scope ?? .profile) == .profile }

    /// A conta que gerou a impressão digital (0 = não se sabe).
    var knownPrintRevision: Int { FeaturePrint.revision(stored: printRevision, count: featurePrint.count) ?? 0 }

    /// A impressão digital foi feita com esta conta?
    public func hasPrint(revision: Int) -> Bool { !featurePrint.isEmpty && knownPrintRevision == revision }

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
        result.printRevision = printRevision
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

public extension Array where Element == ExampleRecord {
    /// Os exemplos que valem para um evento: os que ensinam o perfil, mais as
    /// correções dele. Sem evento, só os que ensinam o perfil.
    func teaching(_ event: UUID?) -> [ExampleRecord] {
        filter { $0.teachesProfile || (event != nil && $0.sessionID == event) }
    }
}
