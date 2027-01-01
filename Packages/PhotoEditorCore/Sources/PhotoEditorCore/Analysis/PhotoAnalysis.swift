import Foundation

/// Retângulo normalizado (0–1) com origem no canto superior esquerdo.
public struct NormalizedRect: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var area: Double { width * height }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    /// Expande o retângulo mantendo o centro, limitado à imagem.
    public func expanded(by factor: Double) -> NormalizedRect {
        let newWidth = width * factor
        let newHeight = height * factor
        let newX = max(0, x - (newWidth - width) / 2)
        let newY = max(0, y - (newHeight - height) / 2)
        return NormalizedRect(x: newX, y: newY, width: min(1 - newX, newWidth), height: min(1 - newY, newHeight))
    }

    /// Só a parte central (ex.: `inset(0.25)` deixa os 50% do meio). Bom para
    /// medir a pele do rosto sem pegar cabelo e fundo.
    public func inset(_ fraction: Double) -> NormalizedRect {
        let f = Stats.clamp(fraction, 0, 0.49)
        return NormalizedRect(x: x + width * f, y: y + height * f, width: width * (1 - 2 * f), height: height * (1 - 2 * f))
    }

    /// Recorta o retângulo para dentro da imagem.
    public func clamped() -> NormalizedRect {
        let left = Stats.clamp(x, 0, 1), top = Stats.clamp(y, 0, 1)
        let right = Stats.clamp(maxX, 0, 1), bottom = Stats.clamp(maxY, 0, 1)
        return NormalizedRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
    }

    public func union(_ other: NormalizedRect) -> NormalizedRect {
        let left = min(x, other.x), top = min(y, other.y)
        return NormalizedRect(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }

    /// Distância até a borda mais próxima da imagem (negativa se sair dela).
    public var edgeDistance: Double { min(x, y, 1 - maxX, 1 - maxY) }
}

/// Um ponto normalizado. Nos pontos do rosto vale a convenção do Vision:
/// relativo ao retângulo do rosto, com y para cima.
public struct NormalizedPoint: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Um rosto detectado na foto.
public struct FaceInfo: Equatable, Hashable, Codable, Sendable {
    public var bounds: NormalizedRect
    /// Qualidade de captura do rosto segundo o macOS (0–1): foco, pose, expressão.
    public var captureQuality: Double?
    /// Abertura dos olhos (altura/largura do contorno do olho). Olho fechado ≈ 0.
    public var leftEyeOpenness: Double?
    public var rightEyeOpenness: Double?
    /// Nitidez medida só na região do rosto.
    public var sharpness: Double?
    /// Sorriso (0–1), pelos cantos da boca em relação ao centro dos lábios.
    public var smile: Double?
    /// Abertura da boca: altura interna ÷ largura (fechada ≈ 0; falando ou cantando > 0,15).
    public var mouthOpenness: Double?
    /// Boca torta: ângulo entre a linha dos cantos da boca e a dos olhos (radianos).
    public var mouthAsymmetry: Double?
    /// Rotação da cabeça em graus: para os lados (yaw), para cima/baixo (pitch) e inclinação (roll).
    public var yaw: Double?
    public var pitch: Double?
    public var roll: Double?
    /// Brilho médio da pele (0–1, gama sRGB), medido no centro do rosto.
    public var luma: Double?
    /// Foco nos olhos (0–1, maior = mais nítido): o olho mais nítido, medido
    /// numa imagem de detalhe. Independe do contraste.
    public var eyeFocus: Double?
    /// Foco no rosto (0–1).
    public var faceFocus: Double?
    /// Onde estão os olhos na foto (para conferir em resolução máxima).
    public var leftEyeBounds: NormalizedRect?
    public var rightEyeBounds: NormalizedRect?
    /// Foco nos olhos medido em resolução máxima (segunda passada, nas
    /// rajadas). Só vale para comparar fotos da mesma rajada entre si.
    public var eyeFocusFull: Double?
    /// Para achar a mesma pessoa em outras fotos do evento.
    public var print: FacePrint?

    public init(
        bounds: NormalizedRect,
        captureQuality: Double? = nil,
        leftEyeOpenness: Double? = nil,
        rightEyeOpenness: Double? = nil,
        sharpness: Double? = nil,
        smile: Double? = nil,
        mouthOpenness: Double? = nil,
        mouthAsymmetry: Double? = nil,
        yaw: Double? = nil,
        pitch: Double? = nil,
        roll: Double? = nil,
        luma: Double? = nil,
        eyeFocus: Double? = nil,
        faceFocus: Double? = nil,
        leftEyeBounds: NormalizedRect? = nil,
        rightEyeBounds: NormalizedRect? = nil,
        eyeFocusFull: Double? = nil,
        print: FacePrint? = nil
    ) {
        self.bounds = bounds
        self.captureQuality = captureQuality
        self.leftEyeOpenness = leftEyeOpenness
        self.rightEyeOpenness = rightEyeOpenness
        self.sharpness = sharpness
        self.smile = smile
        self.mouthOpenness = mouthOpenness
        self.mouthAsymmetry = mouthAsymmetry
        self.yaw = yaw
        self.pitch = pitch
        self.roll = roll
        self.luma = luma
        self.eyeFocus = eyeFocus
        self.faceFocus = faceFocus
        self.leftEyeBounds = leftEyeBounds
        self.rightEyeBounds = rightEyeBounds
        self.eyeFocusFull = eyeFocusFull
        self.print = print
    }

    /// Abertura do olho mais aberto (um olho de perfil costuma sair mal medido).
    public var eyeOpenness: Double? {
        switch (leftEyeOpenness, rightEyeOpenness) {
        case let (left?, right?): return max(left, right)
        case let (left?, nil): return left
        case let (nil, right?): return right
        default: return nil
        }
    }

    /// Rosto virado de lado (perfil): olhos e boca saem mal medidos.
    public var isProfile: Bool { abs(yaw ?? 0) > 40 }

    /// O rosto encosta na borda da foto (provavelmente cortado).
    public var touchesFrameEdge: Bool { bounds.edgeDistance < 0.004 }

    /// Rostos grandes o bastante para serem o assunto da foto.
    public static func prominent(_ faces: [FaceInfo], minimumWidth: Double = 0.07) -> [FaceInfo] {
        let large = faces.filter { $0.bounds.width >= minimumWidth }
        if !large.isEmpty { return large }
        // Sem rostos grandes: considera o maior, se não for minúsculo.
        if let biggest = faces.max(by: { $0.bounds.area < $1.bounds.area }), biggest.bounds.width >= minimumWidth * 0.6 {
            return [biggest]
        }
        return []
    }
}

public struct ExposureStats: Equatable, Hashable, Codable, Sendable {
    /// Luminância média da prévia (0–1, gama sRGB).
    public var meanLuma: Double
    /// Fração de pixels estourados (≥ 250/255).
    public var highlightClip: Double
    /// Fração de pixels quase pretos (≤ 5/255).
    public var shadowClip: Double

    public init(meanLuma: Double, highlightClip: Double, shadowClip: Double) {
        self.meanLuma = meanLuma
        self.highlightClip = highlightClip
        self.shadowClip = shadowClip
    }

    /// Luminância linear aproximada (para cálculos em EV).
    public var linearLuma: Double { ExposureStats.linear(meanLuma) }

    /// Converte um valor em gama sRGB (0–1) para luz linear aproximada.
    public static func linear(_ gamma: Double) -> Double { pow(max(gamma, 0.0001), 2.2) }
}

/// Tudo o que o app sabe sobre uma foto depois da análise.
///
/// Os campos novos são opcionais: análises gravadas por versões antigas do
/// app continuam abrindo (só ficam sem as informações novas).
public struct PhotoAnalysis: Identifiable, Equatable, Codable, Sendable {
    /// Nome do arquivo dentro da pasta do evento (único).
    public var id: String
    public var captureDate: Date?
    public var cameraModel: String?
    public var lensModel: String?
    public var iso: Double?
    public var shutterSeconds: Double?
    public var aperture: Double?
    public var focalLength: Double?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    /// Balanço de branco "como fotografado", em Kelvin e tint.
    public var asShotTemperature: Double?
    public var asShotTint: Double?
    /// Nitidez geral: percentil alto da variância do Laplaciano por região.
    public var sharpness: Double
    public var exposure: ExposureStats
    public var faces: [FaceInfo]
    /// Vetor de características da imagem (para achar fotos parecidas).
    public var featurePrint: [Float]?
    /// Versão da conta do macOS que gerou o vetor. Vetores de versões
    /// diferentes não se comparam (ver `FeaturePrint`).
    public var printRevision: Int? = nil
    /// Nota estética do macOS (−1 a 1), quando disponível (macOS 15+).
    public var aestheticScore: Double?
    /// O macOS considera a imagem "utilitária" (documento, print, foto acidental).
    public var isUtility: Bool?
    /// Luz e nitidez do assunto principal (pessoa, rosto ou o que chama atenção) e do fundo.
    public var subject: SubjectStats?
    /// Cores: saturação, luz colorida, tom de pele.
    public var color: ColorStats?
    /// O que o macOS reconheceu na foto (identificadores em inglês, com a confiança).
    public var sceneLabels: [SceneLabel]?
    /// Pessoas encontradas, inclusive de costas ou sem rosto visível.
    public var peopleCount: Int?
    /// Pessoas com pelo menos uma mão acima do ombro (adoração, palmas).
    public var handsRaised: Int?
    /// Contraste, névoa e luzes fortes.
    public var tone: ToneStats?
    /// Número de série do corpo e dono gravado na câmera (para saber de quem é a foto).
    public var cameraSerial: String? = nil
    public var cameraOwner: String? = nil
    /// Como a luz foi medida: 2 = no RAW (versões antigas mediam na prévia JPEG).
    public var meteringVersion: Int? = nil
    /// Orientação EXIF (1 = normal, 6/8 = em pé), para recortar no lugar certo.
    public var orientation: Int? = nil
    /// Inclinação das linhas da cena (versão 0.7). Não é mais usada: o app
    /// não endireita fotos. Fica só para ler análises antigas.
    public var horizonAngle: Double? = nil

    public init(
        id: String,
        captureDate: Date? = nil,
        cameraModel: String? = nil,
        lensModel: String? = nil,
        iso: Double? = nil,
        shutterSeconds: Double? = nil,
        aperture: Double? = nil,
        focalLength: Double? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        asShotTemperature: Double? = nil,
        asShotTint: Double? = nil,
        sharpness: Double,
        exposure: ExposureStats,
        faces: [FaceInfo] = [],
        featurePrint: [Float]? = nil,
        aestheticScore: Double? = nil,
        isUtility: Bool? = nil,
        subject: SubjectStats? = nil,
        color: ColorStats? = nil,
        sceneLabels: [SceneLabel]? = nil,
        peopleCount: Int? = nil,
        handsRaised: Int? = nil,
        tone: ToneStats? = nil
    ) {
        self.id = id
        self.captureDate = captureDate
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.iso = iso
        self.shutterSeconds = shutterSeconds
        self.aperture = aperture
        self.focalLength = focalLength
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.asShotTemperature = asShotTemperature
        self.asShotTint = asShotTint
        self.sharpness = sharpness
        self.exposure = exposure
        self.faces = faces
        self.featurePrint = featurePrint
        self.aestheticScore = aestheticScore
        self.isUtility = isUtility
        self.subject = subject
        self.color = color
        self.sceneLabels = sceneLabels
        self.peopleCount = peopleCount
        self.handsRaised = handsRaised
        self.tone = tone
    }

    enum CodingKeys: String, CodingKey {
        case id, captureDate, cameraModel, lensModel, iso, shutterSeconds, aperture, focalLength, pixelWidth, pixelHeight
        case asShotTemperature, asShotTint, sharpness, exposure, faces, featurePrint, printRevision, aestheticScore, isUtility
        case subject, color, sceneLabels, peopleCount, handsRaised, tone, cameraSerial, cameraOwner, meteringVersion, orientation, horizonAngle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Sem estes três não há análise; o resto que faltar só fica vazio.
        self.init(
            id: try c.decode(String.self, forKey: .id),
            sharpness: try c.decode(Double.self, forKey: .sharpness),
            exposure: try c.decode(ExposureStats.self, forKey: .exposure)
        )
        captureDate = c.optional(.captureDate)
        cameraModel = c.optional(.cameraModel)
        lensModel = c.optional(.lensModel)
        iso = c.optional(.iso)
        shutterSeconds = c.optional(.shutterSeconds)
        aperture = c.optional(.aperture)
        focalLength = c.optional(.focalLength)
        pixelWidth = c.optional(.pixelWidth)
        pixelHeight = c.optional(.pixelHeight)
        asShotTemperature = c.optional(.asShotTemperature)
        asShotTint = c.optional(.asShotTint)
        faces = c.value(.faces, or: [])
        featurePrint = c.floats(.featurePrint)
        printRevision = c.optional(.printRevision)
        aestheticScore = c.optional(.aestheticScore)
        isUtility = c.optional(.isUtility)
        subject = c.optional(.subject)
        color = c.optional(.color)
        sceneLabels = c.optional(.sceneLabels)
        peopleCount = c.optional(.peopleCount)
        handsRaised = c.optional(.handsRaised)
        tone = c.optional(.tone)
        cameraSerial = c.optional(.cameraSerial)
        cameraOwner = c.optional(.cameraOwner)
        meteringVersion = c.optional(.meteringVersion)
        orientation = c.optional(.orientation)
        horizonAngle = c.optional(.horizonAngle)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(captureDate, forKey: .captureDate)
        try c.encodeIfPresent(cameraModel, forKey: .cameraModel)
        try c.encodeIfPresent(lensModel, forKey: .lensModel)
        try c.encodeIfPresent(iso, forKey: .iso)
        try c.encodeIfPresent(shutterSeconds, forKey: .shutterSeconds)
        try c.encodeIfPresent(aperture, forKey: .aperture)
        try c.encodeIfPresent(focalLength, forKey: .focalLength)
        try c.encodeIfPresent(pixelWidth, forKey: .pixelWidth)
        try c.encodeIfPresent(pixelHeight, forKey: .pixelHeight)
        try c.encodeIfPresent(asShotTemperature, forKey: .asShotTemperature)
        try c.encodeIfPresent(asShotTint, forKey: .asShotTint)
        try c.encode(sharpness, forKey: .sharpness)
        try c.encode(exposure, forKey: .exposure)
        try c.encode(faces, forKey: .faces)
        try c.encodeFloats(featurePrint, forKey: .featurePrint)
        try c.encodeIfPresent(printRevision, forKey: .printRevision)
        try c.encodeIfPresent(aestheticScore, forKey: .aestheticScore)
        try c.encodeIfPresent(isUtility, forKey: .isUtility)
        try c.encodeIfPresent(subject, forKey: .subject)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(sceneLabels, forKey: .sceneLabels)
        try c.encodeIfPresent(peopleCount, forKey: .peopleCount)
        try c.encodeIfPresent(handsRaised, forKey: .handsRaised)
        try c.encodeIfPresent(tone, forKey: .tone)
        try c.encodeIfPresent(cameraSerial, forKey: .cameraSerial)
        try c.encodeIfPresent(cameraOwner, forKey: .cameraOwner)
        try c.encodeIfPresent(meteringVersion, forKey: .meteringVersion)
        try c.encodeIfPresent(orientation, forKey: .orientation)
        try c.encodeIfPresent(horizonAngle, forKey: .horizonAngle)
    }

    /// Rostos grandes o bastante para serem o assunto da foto.
    public func prominentFaces(minimumWidth: Double = 0.07) -> [FaceInfo] {
        FaceInfo.prominent(faces, minimumWidth: minimumWidth)
    }

    /// Nitidez que importa para "está tremida?": a do rosto principal quando
    /// existe, senão a geral (a maior das duas, porque pele lisa tem pouca textura).
    public var subjectSharpness: Double {
        let faceValues = prominentFaces().compactMap(\.sharpness)
        guard let best = faceValues.max() else { return sharpness }
        return max(sharpness, best)
    }

    /// Nitidez onde o foco deveria estar: o rosto principal, senão o assunto.
    /// Comparada com o fundo, mostra quando o foco foi parar no lugar errado.
    public var focusSharpness: Double? {
        if let face = prominentFaces().compactMap(\.sharpness).max() { return face }
        return subject?.sharpness
    }

    /// Luz que deve ficar correta, em gama (0–1): rosto/assunto quando conhecido.
    public var keyLuma: Double { subject?.keyLuma ?? exposure.meanLuma }

    /// Maior rosto da foto, se houver.
    public var largestFace: FaceInfo? { faces.max(by: { $0.bounds.area < $1.bounds.area }) }

    /// Qualidade de foco (0–1) onde ele precisa estar: no olho mais nítido dos
    /// rostos principais, no rosto ou na foto inteira. nil = não dá para medir
    /// (sem rostos, ou análise antiga).
    public func focusScore(_ target: FocusTarget) -> Double? {
        let faces = prominentFaces()
        switch target {
        case .eyes:
            return faces.compactMap(\.eyeFocus).max() ?? faces.compactMap(\.faceFocus).max()
        case .face:
            return faces.compactMap(\.faceFocus).max() ?? faces.compactMap(\.eyeFocus).max()
        case .photo:
            return nil
        }
    }

    /// Foco nos olhos em resolução máxima (rajadas), quando foi medido.
    public var fullFocus: Double? { prominentFaces().compactMap(\.eyeFocusFull).max() }

    /// Câmera + lente, para comparar fotos do mesmo equipamento.
    public var equipmentKey: String { Equipment.key(camera: cameraModel, lens: lensModel) }
}

/// Nomes de câmera e lente normalizados.
public enum Equipment {
    public static func normalize(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func key(camera: String?, lens: String?) -> String {
        [normalize(camera) ?? "?", normalize(lens) ?? "?"].joined(separator: " · ")
    }
}
