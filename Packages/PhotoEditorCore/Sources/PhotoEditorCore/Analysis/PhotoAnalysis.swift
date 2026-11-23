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

    /// Expande o retângulo mantendo o centro, limitado à imagem.
    public func expanded(by factor: Double) -> NormalizedRect {
        let newWidth = width * factor
        let newHeight = height * factor
        let newX = max(0, x - (newWidth - width) / 2)
        let newY = max(0, y - (newHeight - height) / 2)
        return NormalizedRect(x: newX, y: newY, width: min(1 - newX, newWidth), height: min(1 - newY, newHeight))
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

    public init(bounds: NormalizedRect, captureQuality: Double? = nil, leftEyeOpenness: Double? = nil, rightEyeOpenness: Double? = nil, sharpness: Double? = nil) {
        self.bounds = bounds
        self.captureQuality = captureQuality
        self.leftEyeOpenness = leftEyeOpenness
        self.rightEyeOpenness = rightEyeOpenness
        self.sharpness = sharpness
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
    public var linearLuma: Double { pow(max(meanLuma, 0.0001), 2.2) }
}

/// Tudo o que o app sabe sobre uma foto depois da análise.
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
    /// Nota estética do macOS (−1 a 1), quando disponível (macOS 15+).
    public var aestheticScore: Double?
    /// O macOS considera a imagem "utilitária" (documento, print, foto acidental).
    public var isUtility: Bool?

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
        isUtility: Bool? = nil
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
    }

    /// Rostos grandes o bastante para serem o assunto da foto.
    public func prominentFaces(minimumWidth: Double = 0.07) -> [FaceInfo] {
        let large = faces.filter { $0.bounds.width >= minimumWidth }
        if !large.isEmpty { return large }
        // Sem rostos grandes: considera o maior, se não for minúsculo.
        if let biggest = faces.max(by: { $0.bounds.area < $1.bounds.area }), biggest.bounds.width >= minimumWidth * 0.6 {
            return [biggest]
        }
        return []
    }

    /// Nitidez que importa: a do rosto principal quando existe, senão a geral.
    public var subjectSharpness: Double {
        let faceValues = prominentFaces().compactMap(\.sharpness)
        guard let best = faceValues.max() else { return sharpness }
        return max(sharpness, best)
    }
}
