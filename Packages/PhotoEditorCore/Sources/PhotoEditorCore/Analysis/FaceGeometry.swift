import Foundation

/// Medidas do rosto a partir dos pontos de referência (contorno dos olhos e
/// dos lábios), no sistema do Vision: coordenadas relativas ao retângulo do
/// rosto, com y para cima.
public enum FaceGeometry {
    /// Abertura do olho: altura ÷ largura do contorno. Aberto ≈ 0,3; fechado ≈ 0,1 ou menos.
    public static func eyeOpenness(_ points: [NormalizedPoint]) -> Double? {
        guard points.count >= 4 else { return nil }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(), maxX - minX > 0 else { return nil }
        return (maxY - minY) / (maxX - minX)
    }

    public struct Mouth: Equatable, Sendable {
        /// Sorriso (0–1).
        public var smile: Double
        /// Altura interna ÷ largura (0 = fechada).
        public var openness: Double
        /// Ângulo entre a linha dos cantos e a dos olhos, em radianos (boca torta).
        public var asymmetry: Double
    }

    /// Mede a boca. Os pontos são girados para a linha dos olhos ficar
    /// horizontal, assim cabeça inclinada não parece sorriso nem boca torta.
    public static func mouth(outer: [NormalizedPoint], inner: [NormalizedPoint]?, leftEye: [NormalizedPoint]? = nil, rightEye: [NormalizedPoint]? = nil) -> Mouth? {
        guard outer.count >= 6 else { return nil }
        let eyeAngle: Double = {
            guard let leftEye, let rightEye, !leftEye.isEmpty, !rightEye.isEmpty else { return 0 }
            let l = centroid(leftEye), r = centroid(rightEye)
            // Garante esquerda → direita na imagem.
            let (a, b) = l.x <= r.x ? (l, r) : (r, l)
            return atan2(b.y - a.y, b.x - a.x)
        }()
        let center = centroid(outer)
        let rotatedOuter = outer.map { rotate($0, around: center, by: -eyeAngle) }
        guard let left = rotatedOuter.min(by: { $0.x < $1.x }), let right = rotatedOuter.max(by: { $0.x < $1.x }) else { return nil }
        let width = right.x - left.x
        guard width > 0.01 else { return nil }

        // Cantos acima do centro dos lábios = sorriso.
        let cornersY = (left.y + right.y) / 2
        let lipsCenterY = rotatedOuter.map(\.y).reduce(0, +) / Double(rotatedOuter.count)
        let raw = (cornersY - lipsCenterY) / width
        let smile = Stats.clamp(raw / 0.1, 0, 1)

        var openness = 0.0
        if let inner, inner.count >= 4 {
            let rotatedInner = inner.map { rotate($0, around: center, by: -eyeAngle) }
            let ys = rotatedInner.map(\.y)
            openness = max(0, (ys.max()! - ys.min()!) / width)
        }

        // Ângulo dos cantos já descontado o dos olhos (os pontos foram girados).
        let asymmetry = abs(atan2(right.y - left.y, right.x - left.x))
        return Mouth(smile: smile, openness: openness, asymmetry: asymmetry)
    }

    static func centroid(_ points: [NormalizedPoint]) -> NormalizedPoint {
        let n = Double(max(points.count, 1))
        return NormalizedPoint(x: points.map(\.x).reduce(0, +) / n, y: points.map(\.y).reduce(0, +) / n)
    }

    static func rotate(_ point: NormalizedPoint, around center: NormalizedPoint, by angle: Double) -> NormalizedPoint {
        let dx = point.x - center.x, dy = point.y - center.y
        let c = cos(angle), s = sin(angle)
        return NormalizedPoint(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c)
    }
}

/// Avaliação da expressão de um rosto.
public struct ExpressionAssessment: Equatable, Sendable {
    /// Nota da expressão (0–1). Maior = melhor.
    public var score: Double
    public var smiling: Bool
    /// Olhos semicerrados (piscando).
    public var halfBlink: Bool
    /// Boca no meio de uma palavra, torta.
    public var awkwardMouth: Bool
    /// O macOS deu nota muito baixa para o rosto.
    public var lowQuality: Bool

    /// Careta: expressão que você provavelmente rejeitaria.
    public var isAwkward: Bool
}

/// Dá nota para a expressão: olhos abertos, sorriso, boca, qualidade do rosto.
public enum ExpressionScorer {
    /// Abertura típica dos olhos quando não há dados do evento.
    public static let defaultTypicalOpenness = 0.28

    public static func assess(_ face: FaceInfo, typicalOpenness: Double?, thresholds: CullingThresholds) -> ExpressionAssessment {
        let typical = max(typicalOpenness ?? defaultTypicalOpenness, 0.12)
        let quality = face.captureQuality ?? 0.5
        let smile = face.smile ?? 0
        let profile = face.isProfile

        var eyes = 0.6
        var halfBlink = false
        if let openness = face.eyeOpenness {
            let ratio = openness / typical
            eyes = Stats.clamp((ratio - 0.35) / 0.55, 0, 1)
            halfBlink = !profile && openness >= thresholds.closedEyeOpenness && ratio < thresholds.halfBlinkRatio
        }
        if profile { eyes = max(eyes, 0.6) }

        let mouthOpen = face.mouthOpenness ?? 0
        let crooked = (face.mouthAsymmetry ?? 0) > thresholds.mouthAsymmetry
        // Conferência dupla: a nota do macOS para o rosto também precisa estar baixa.
        let awkwardMouth = !profile && mouthOpen > 0.18 && smile < 0.35 && crooked && quality < 0.55
        let mouthPenalty: Double = awkwardMouth ? 1 : (mouthOpen > 0.35 && smile < 0.3 ? 0.4 : 0)

        let lowQuality = face.captureQuality.map { $0 < thresholds.minFaceQuality } ?? false

        let score = Stats.clamp(0.40 * quality + 0.35 * eyes + 0.15 * smile + 0.10 * (1 - mouthPenalty), 0, 1)
        let isAwkward = (halfBlink && quality < 0.45) || awkwardMouth || (lowQuality && !profile)
        return ExpressionAssessment(score: score, smiling: smile >= 0.5, halfBlink: halfBlink, awkwardMouth: awkwardMouth, lowQuality: lowQuality, isAwkward: isAwkward)
    }
}
