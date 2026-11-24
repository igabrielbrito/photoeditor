import Foundation

/// Como a luz está distribuída na foto: contraste, névoa, luzes de palco.
///
/// São as medidas que explicam boa parte dos ajustes que você faz foto a
/// foto: contraste baixo de uma lente cremosa, névoa da máquina de fumaça,
/// painel de LED estourando atrás do pregador.
public struct ToneStats: Equatable, Hashable, Codable, Sendable {
    /// Percentis de luz (0–1, gama sRGB).
    public var p5: Double
    public var p50: Double
    public var p95: Double
    /// Contraste local médio (textura, microcontraste). Lentes cremosas e foco manual dão valores baixos.
    public var localContrast: Double
    /// Névoa (prior do canal escuro, 0–1): fumaça de palco, contraluz lavado.
    public var haze: Double
    /// Fração da foto com luz muito forte (≥ 95%): refletores, telões.
    public var brightLights: Double
    /// Fração com luz forte e colorida: painéis de LED.
    public var coloredLights: Double

    public init(p5: Double, p50: Double, p95: Double, localContrast: Double, haze: Double, brightLights: Double, coloredLights: Double) {
        self.p5 = p5
        self.p50 = p50
        self.p95 = p95
        self.localContrast = localContrast
        self.haze = haze
        self.brightLights = brightLights
        self.coloredLights = coloredLights
    }

    /// Amplitude de luz (p95 − p5): contraste global.
    public var contrast: Double { p95 - p5 }
}

public enum ToneAnalyzer {
    public static func analyze(gray: GrayImage, color: RGBImage?) -> ToneStats {
        let tones = gray.toneStats()
        var haze = 0.0
        var colored = 0.0
        if let color {
            haze = darkChannel(color)
            colored = coloredLightFraction(color)
        }
        return ToneStats(
            p5: tones.p5,
            p50: tones.p50,
            p95: tones.p95,
            localContrast: tones.localContrast,
            haze: haze,
            brightLights: tones.brightLights,
            coloredLights: colored
        )
    }

    /// Média do canal escuro (He et al.): em cada bloco, o menor valor entre
    /// R, G e B. Imagens limpas têm quase sempre algum canal escuro; névoa e
    /// fumaça levantam todos os canais juntos.
    static func darkChannel(_ image: RGBImage, block: Int = 8) -> Double {
        let columns = max(1, image.width / block), rows = max(1, image.height / block)
        var total = 0.0
        var counted = 0.0
        image.pixels.withUnsafeBufferPointer { p in
            for row in 0..<rows {
                for column in 0..<columns {
                    var minimum = 255
                    var brightest = 0
                    for y in (row * block)..<min(image.height, (row + 1) * block) {
                        for x in (column * block)..<min(image.width, (column + 1) * block) {
                            let index = (y * image.width + x) * 3
                            let r = Int(p[index]), g = Int(p[index + 1]), b = Int(p[index + 2])
                            minimum = min(minimum, r, g, b)
                            brightest = max(brightest, r, g, b)
                        }
                    }
                    // Blocos estourados (refletores) não são névoa.
                    guard brightest < 250 else { continue }
                    total += Double(minimum) / 255
                    counted += 1
                }
            }
        }
        return counted > 0 ? total / counted : 0
    }

    /// Fração de pixels claros e saturados (luz de LED colorida).
    static func coloredLightFraction(_ image: RGBImage) -> Double {
        let count = image.width * image.height
        guard count > 0 else { return 0 }
        var colored = 0
        image.pixels.withUnsafeBufferPointer { p in
            for index in 0..<count {
                let r = Double(p[index * 3]) / 255, g = Double(p[index * 3 + 1]) / 255, b = Double(p[index * 3 + 2]) / 255
                let maxValue = max(r, g, b)
                guard maxValue >= 0.8 else { continue }
                if (maxValue - min(r, g, b)) / maxValue >= 0.5 { colored += 1 }
            }
        }
        return Double(colored) / Double(count)
    }
}
