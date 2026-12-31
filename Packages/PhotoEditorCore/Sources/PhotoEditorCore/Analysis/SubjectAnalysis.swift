import Foundation

/// Luz e nitidez do assunto principal e do fundo.
///
/// É o que permite expor "pelo rosto": num palco com canhão de luz e fundo
/// preto, a foto inteira é escura, mas o pregador está bem exposto. Medir só a
/// média da foto faz o app clarear demais e lavar os pretos.
public struct SubjectStats: Equatable, Hashable, Codable, Sendable {
    /// De onde veio o assunto.
    public enum Source: String, Codable, Sendable {
        /// Rostos.
        case faces
        /// Silhueta das pessoas (segmentação).
        case person
        /// O que chama atenção na foto (saliência).
        case salient
        /// Centro da foto (sem pistas melhores).
        case center
    }

    public var source: Source
    /// Retângulo que contém o assunto.
    public var bounds: NormalizedRect?
    /// Fração da foto ocupada pelo assunto.
    public var coverage: Double
    /// Luz média do assunto (0–1, gama sRGB).
    public var meanLuma: Double
    /// Percentil 95 da luz do assunto: as partes mais claras (testa, camisa branca).
    public var p95Luma: Double
    /// Fração do assunto estourada.
    public var highlightClip: Double
    /// Luz média da pele dos rostos principais, quando há rostos.
    public var faceLuma: Double?
    /// Luz média do fundo (tudo fora do assunto).
    public var backgroundLuma: Double
    /// Fração do fundo quase preta.
    public var backgroundShadowClip: Double
    /// Nitidez dentro do assunto.
    public var sharpness: Double?
    /// Nitidez das regiões de fundo mais nítidas.
    public var backgroundSharpness: Double?

    public init(source: Source, bounds: NormalizedRect? = nil, coverage: Double, meanLuma: Double, p95Luma: Double, highlightClip: Double = 0, faceLuma: Double? = nil, backgroundLuma: Double, backgroundShadowClip: Double = 0, sharpness: Double? = nil, backgroundSharpness: Double? = nil) {
        self.source = source
        self.bounds = bounds
        self.coverage = coverage
        self.meanLuma = meanLuma
        self.p95Luma = p95Luma
        self.highlightClip = highlightClip
        self.faceLuma = faceLuma
        self.backgroundLuma = backgroundLuma
        self.backgroundShadowClip = backgroundShadowClip
        self.sharpness = sharpness
        self.backgroundSharpness = backgroundSharpness
    }

    /// A luz que deve ficar correta (gama): principalmente a pele quando há rosto
    /// (roupa preta não deve fazer o app clarear a foto), senão o assunto inteiro.
    public var keyLuma: Double {
        guard let faceLuma else { return meanLuma }
        return 0.75 * faceLuma + 0.25 * meanLuma
    }

    public var keyLinear: Double { ExposureStats.linear(keyLuma) }
    public var p95Linear: Double { ExposureStats.linear(p95Luma) }

    /// Assunto bem mais claro que um fundo escuro (palco com canhão de luz,
    /// retrato em fundo preto). Nesses casos o escuro é intencional.
    public var isLowKey: Bool {
        backgroundLuma < 0.16 && keyLuma - backgroundLuma > 0.12
    }
}

/// Descobre o assunto da foto e mede a luz e a nitidez dele e do fundo.
public enum SubjectAnalyzer {
    public struct Input: Sendable {
        /// Imagem em tons de cinza (a mesma das outras medições).
        public var gray: GrayImage
        public var faces: [FaceInfo]
        /// Máscara das pessoas (qualquer tamanho; 255 = pessoa).
        public var personMask: GrayImage?
        /// Mapa de atenção (qualquer tamanho; mais claro = chama mais atenção).
        public var saliency: GrayImage?
        /// Objetos que chamam atenção (retângulos).
        public var salientRects: [NormalizedRect]

        public init(gray: GrayImage, faces: [FaceInfo] = [], personMask: GrayImage? = nil, saliency: GrayImage? = nil, salientRects: [NormalizedRect] = []) {
            self.gray = gray
            self.faces = faces
            self.personMask = personMask
            self.saliency = saliency
            self.salientRects = salientRects
        }
    }

    /// Pessoas ocupando menos que isso da foto não contam como assunto.
    static let minimumPersonCoverage = 0.01

    public static func analyze(_ input: Input) -> SubjectStats {
        let gray = input.gray
        let prominent = FaceInfo.prominent(input.faces)

        // 1. Máscara do assunto, da pista mais confiável para a menos.
        var source = SubjectStats.Source.center
        var mask: GrayImage?
        if let person = input.personMask {
            let resized = person.resampled(width: gray.width, height: gray.height)
            if resized.coverage() >= minimumPersonCoverage {
                mask = resized
                source = .person
            }
        }
        if mask == nil, !prominent.isEmpty {
            // Rosto, cabelo e um pouco dos ombros.
            mask = GrayImage.mask(width: gray.width, height: gray.height, rects: prominent.map { $0.bounds.expanded(by: 1.5) })
            source = .faces
        }
        if mask == nil, let saliency = input.saliency {
            let resized = saliency.resampled(width: gray.width, height: gray.height)
            let values = resized.pixels.map(Double.init)
            let peak = values.max() ?? 0
            if peak >= 40 {
                // O que chama mais atenção: acima de metade do pico e do percentil 80.
                let threshold = UInt8(Stats.clamp(max(peak * 0.5, Stats.percentile(values, 0.8)), 1, 255))
                if resized.coverage(threshold: threshold) >= 0.02 {
                    mask = binarized(resized, threshold: threshold)
                    source = .salient
                }
            }
        }
        if mask == nil, !input.salientRects.isEmpty {
            mask = GrayImage.mask(width: gray.width, height: gray.height, rects: input.salientRects)
            source = .salient
        }
        let subjectMask = mask ?? GrayImage.mask(width: gray.width, height: gray.height, rects: [NormalizedRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)])

        // 2. Luz dentro e fora.
        let frame = gray.exposureStats()
        let inside = gray.regionLuma(mask: subjectMask, inside: true)
        let outside = gray.regionLuma(mask: subjectMask, inside: false)

        // 3. Pele: só o miolo dos rostos principais (sem cabelo e fundo).
        var faceLuma: Double?
        var weightSum = 0.0, lumaSum = 0.0
        for face in prominent {
            guard let region = gray.regionLuma(in: face.bounds.inset(0.25)), region.count >= 16 else { continue }
            let weight = face.bounds.area
            lumaSum += region.mean * weight
            weightSum += weight
        }
        if weightSum > 0 { faceLuma = lumaSum / weightSum }

        // 4. Nitidez do assunto e do fundo.
        let sharpness = gray.laplacianVariance(mask: subjectMask, inside: true)
        let backgroundSharpness = gray.regionalSharpness(excluding: subjectMask)

        return SubjectStats(
            source: source,
            bounds: subjectMask.boundingBox(),
            coverage: subjectMask.coverage(),
            meanLuma: inside?.mean ?? frame.meanLuma,
            p95Luma: inside?.p95 ?? frame.meanLuma,
            highlightClip: inside?.highlightClip ?? frame.highlightClip,
            faceLuma: faceLuma,
            backgroundLuma: outside?.mean ?? inside?.mean ?? frame.meanLuma,
            backgroundShadowClip: outside?.shadowClip ?? 0,
            sharpness: sharpness,
            backgroundSharpness: backgroundSharpness
        )
    }

    static func binarized(_ image: GrayImage, threshold: UInt8) -> GrayImage {
        GrayImage(width: image.width, height: image.height, pixels: image.pixels.map { $0 >= threshold ? 255 : 0 })
    }
}
