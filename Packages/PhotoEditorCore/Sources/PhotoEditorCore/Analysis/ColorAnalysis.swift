import Foundation

/// Imagem colorida pequena (RGB, 8 bits por canal), usada para medir as cores.
public struct RGBImage: Sendable {
    public let width: Int
    public let height: Int
    /// R, G, B intercalados (3 bytes por pixel).
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width > 0 && height > 0 && pixels.count >= width * height * 3, "dimensões inválidas")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// A partir de pixels RGBA (o quarto byte é ignorado).
    public init(width: Int, height: Int, rgba: [UInt8]) {
        precondition(rgba.count >= width * height * 4, "dimensões inválidas")
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for index in 0..<(width * height) {
            rgb[index * 3] = rgba[index * 4]
            rgb[index * 3 + 1] = rgba[index * 4 + 1]
            rgb[index * 3 + 2] = rgba[index * 4 + 2]
        }
        self.init(width: width, height: height, pixels: rgb)
    }
}

/// Como estão as cores da foto.
public struct ColorStats: Equatable, Hashable, Codable, Sendable {
    /// Croma médio (0–1): 0 = cinza, perto de 1 = cores puras.
    public var saturation: Double
    /// Colorido geral (Hasler–Süsstrunk, normalizado para 0–1).
    public var colorfulness: Double
    /// Fração da foto com cor muito forte (luz de LED colorida, por exemplo).
    public var strongColorFraction: Double
    /// Matiz (0–360°) das cores fortes, quando existem.
    public var dominantHue: Double?
    /// Quanto das cores fortes está nesse matiz (0–1).
    public var dominantShare: Double
    /// Dominante de cor da foto inteira (saturação da cor média, 0–1).
    public var castStrength: Double
    /// Matiz da dominante (0–360°).
    public var castHue: Double?
    /// Matiz médio da pele dos rostos (0–360°). Pele normal fica entre 0° e 50°.
    public var skinHue: Double?
    /// Saturação média da pele (0–1).
    public var skinSaturation: Double?

    public init(saturation: Double, colorfulness: Double, strongColorFraction: Double, dominantHue: Double? = nil, dominantShare: Double = 0, castStrength: Double = 0, castHue: Double? = nil, skinHue: Double? = nil, skinSaturation: Double? = nil) {
        self.saturation = saturation
        self.colorfulness = colorfulness
        self.strongColorFraction = strongColorFraction
        self.dominantHue = dominantHue
        self.dominantShare = dominantShare
        self.castStrength = castStrength
        self.castHue = castHue
        self.skinHue = skinHue
        self.skinSaturation = skinSaturation
    }

    /// Matiz típico de pele (laranja-avermelhado).
    public static let typicalSkinHue = 22.0

    /// Quanto o tom de pele foge do normal, em graus.
    public var skinHueDeviation: Double? {
        guard let skinHue, (skinSaturation ?? 0) >= 0.1 else { return nil }
        return ColorAnalyzer.angularDistance(skinHue, Self.typicalSkinHue)
    }

    /// Chance (0–1) de a cor estar "estranha": pele roxa, azul ou verde, luz de
    /// LED muito forte tomando a foto, dominante pesada. São as fotos em que
    /// você costuma desistir da cor e deixar em preto e branco.
    public var strangeColorScore: Double {
        var score = 0.0
        if let deviation = skinHueDeviation {
            score = max(score, Stats.clamp((deviation - 25) / 40, 0, 1))
        }
        if let skinSaturation {
            // Pele vermelha/laranja demais (luz vermelha no rosto).
            score = max(score, Stats.clamp((skinSaturation - 0.62) / 0.25, 0, 1))
        }
        if let hue = dominantHue {
            // Luz de palco azul, roxa ou magenta tomando a foto.
            let stageHue = (195...345).contains(hue) || hue >= 352 || hue <= 4
            let amount = Stats.clamp((strongColorFraction - 0.12) / 0.3, 0, 1) * Stats.clamp(dominantShare / 0.6, 0, 1)
            score = max(score, amount * (stageHue ? 0.9 : 0.5))
        }
        score = max(score, Stats.clamp((castStrength - 0.18) / 0.25, 0, 1) * 0.75)
        return score
    }

    /// Praticamente sem cor (já é P&B ou quase).
    public var isNearlyMonochrome: Bool { saturation < 0.04 && strongColorFraction < 0.01 }
}

/// Mede as cores numa imagem pequena.
public enum ColorAnalyzer {
    public static func analyze(_ image: RGBImage, faces: [NormalizedRect] = []) -> ColorStats {
        let count = image.width * image.height
        var valid = 0
        var chromaSum = 0.0
        var strong = 0
        var hueBins = [Double](repeating: 0, count: 36)
        var rgSum = 0.0, ybSum = 0.0, rgSquares = 0.0, ybSquares = 0.0
        var rSum = 0.0, gSum = 0.0, bSum = 0.0

        image.pixels.withUnsafeBufferPointer { p in
            for index in 0..<count {
                let r = Double(p[index * 3]) / 255, g = Double(p[index * 3 + 1]) / 255, b = Double(p[index * 3 + 2]) / 255
                let maxValue = max(r, g, b), minValue = min(r, g, b)
                // Muito escuro é ruído; branco estourado não tem cor.
                guard maxValue >= 0.08, !(maxValue > 0.98 && maxValue - minValue < 0.05) else { continue }
                valid += 1
                let chroma = maxValue - minValue
                chromaSum += chroma
                rSum += r; gSum += g; bSum += b
                let rg = r - g, yb = 0.5 * (r + g) - b
                rgSum += rg; ybSum += yb
                rgSquares += rg * rg; ybSquares += yb * yb
                let saturation = chroma / maxValue
                if chroma > 0.35, saturation > 0.55 {
                    strong += 1
                    let hue = Self.hue(r, g, b, maxValue: maxValue, chroma: chroma)
                    hueBins[min(35, Int(hue / 10))] += chroma
                }
            }
        }

        guard valid > 0 else {
            return ColorStats(saturation: 0, colorfulness: 0, strongColorFraction: 0)
        }
        let n = Double(valid)
        let rgMean = rgSum / n, ybMean = ybSum / n
        let rgDeviation = max(0, rgSquares / n - rgMean * rgMean).squareRoot()
        let ybDeviation = max(0, ybSquares / n - ybMean * ybMean).squareRoot()
        let colorfulness = (rgDeviation * rgDeviation + ybDeviation * ybDeviation).squareRoot()
            + 0.3 * (rgMean * rgMean + ybMean * ybMean).squareRoot()

        // Matiz dominante das cores fortes (somando os vizinhos, que é um círculo).
        var dominantHue: Double?
        var dominantShare = 0.0
        let strongMass = hueBins.reduce(0, +)
        if strongMass > 0 {
            var bestIndex = 0, bestMass = -1.0
            for index in 0..<36 {
                let mass = hueBins[(index + 35) % 36] + hueBins[index] + hueBins[(index + 1) % 36]
                if mass > bestMass { bestMass = mass; bestIndex = index }
            }
            dominantHue = Double(bestIndex) * 10 + 5
            dominantShare = bestMass / strongMass
        }

        // Dominante: a cor da média.
        let meanR = rSum / n, meanG = gSum / n, meanB = bSum / n
        let meanMax = max(meanR, meanG, meanB), meanMin = min(meanR, meanG, meanB)
        let castStrength = meanMax > 0 ? (meanMax - meanMin) / meanMax : 0
        let castHue = meanMax - meanMin > 0.01 ? Self.hue(meanR, meanG, meanB, maxValue: meanMax, chroma: meanMax - meanMin) : nil

        let skin = skinTone(image, faces: faces)

        return ColorStats(
            saturation: chromaSum / n,
            colorfulness: colorfulness,
            strongColorFraction: Double(strong) / n,
            dominantHue: dominantHue,
            dominantShare: dominantShare,
            castStrength: castStrength,
            castHue: castHue,
            skinHue: skin?.hue,
            skinSaturation: skin?.saturation
        )
    }

    /// Matiz médio (circular) e saturação média da pele nos rostos.
    static func skinTone(_ image: RGBImage, faces: [NormalizedRect]) -> (hue: Double, saturation: Double)? {
        var sinSum = 0.0, cosSum = 0.0, saturationSum = 0.0, count = 0.0
        for face in faces {
            let region = face.inset(0.28).clamped()
            let x0 = Int(region.x * Double(image.width)), x1 = Int(region.maxX * Double(image.width))
            let y0 = Int(region.y * Double(image.height)), y1 = Int(region.maxY * Double(image.height))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<min(y1, image.height) {
                for x in x0..<min(x1, image.width) {
                    let index = (y * image.width + x) * 3
                    let r = Double(image.pixels[index]) / 255, g = Double(image.pixels[index + 1]) / 255, b = Double(image.pixels[index + 2]) / 255
                    let maxValue = max(r, g, b), chroma = maxValue - min(r, g, b)
                    guard maxValue >= 0.12, maxValue <= 0.98, chroma > 0.02 else { continue }
                    let saturation = chroma / maxValue
                    let angle = hue(r, g, b, maxValue: maxValue, chroma: chroma) * .pi / 180
                    // Pesa pela saturação: pixels quase cinza dizem pouco sobre o matiz.
                    sinSum += sin(angle) * saturation
                    cosSum += cos(angle) * saturation
                    saturationSum += saturation
                    count += 1
                }
            }
        }
        guard count >= 12 else { return nil }
        var hue = atan2(sinSum, cosSum) * 180 / .pi
        if hue < 0 { hue += 360 }
        return (hue, saturationSum / count)
    }

    /// Matiz HSV em graus (0–360).
    static func hue(_ r: Double, _ g: Double, _ b: Double, maxValue: Double, chroma: Double) -> Double {
        guard chroma > 0 else { return 0 }
        var hue: Double
        if maxValue == r {
            hue = ((g - b) / chroma).truncatingRemainder(dividingBy: 6)
        } else if maxValue == g {
            hue = (b - r) / chroma + 2
        } else {
            hue = (r - g) / chroma + 4
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        return hue
    }

    /// Distância entre dois ângulos, em graus (0–180).
    public static func angularDistance(_ a: Double, _ b: Double) -> Double {
        let difference = abs(a - b).truncatingRemainder(dividingBy: 360)
        return difference > 180 ? 360 - difference : difference
    }
}
