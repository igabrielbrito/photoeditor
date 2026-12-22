import Foundation

/// O que o aprendizado sabe sobre uma foto (vem da análise ou de um exemplo).
public struct LearningInput: Sendable {
    public var featurePrint: [Float]
    /// Conta que gerou a impressão digital (ver `FeaturePrint`).
    public var printRevision: Int?
    public var iso: Double?
    public var meanLuma: Double
    public var asShotTemperature: Double?
    public var asShotTint: Double?
    /// Luz do rosto/assunto (gama).
    public var subjectLuma: Double?
    /// Luz do fundo (gama).
    public var backgroundLuma: Double?
    /// Partes claras do assunto (percentil 95, gama).
    public var subjectHighlights: Double?
    /// Saturação média.
    public var saturation: Double?
    /// Chance de cor estranha.
    public var strangeColor: Double?
    /// Chance de bastidores.
    public var backstage: Double?
    /// Chance de palco.
    public var stage: Double?
    public var faceCount: Int?
    /// Largura do maior rosto (fração da foto).
    public var largestFace: Double?

    public init(featurePrint: [Float], iso: Double?, meanLuma: Double, asShotTemperature: Double?, asShotTint: Double?, subjectLuma: Double? = nil, backgroundLuma: Double? = nil, subjectHighlights: Double? = nil, saturation: Double? = nil, strangeColor: Double? = nil, backstage: Double? = nil, stage: Double? = nil, faceCount: Int? = nil, largestFace: Double? = nil) {
        self.featurePrint = featurePrint
        self.iso = iso
        self.meanLuma = meanLuma
        self.asShotTemperature = asShotTemperature
        self.asShotTint = asShotTint
        self.subjectLuma = subjectLuma
        self.backgroundLuma = backgroundLuma
        self.subjectHighlights = subjectHighlights
        self.saturation = saturation
        self.strangeColor = strangeColor
        self.backstage = backstage
        self.stage = stage
        self.faceCount = faceCount
        self.largestFace = largestFace
    }

    /// - Parameter deep: a análise tem as informações novas (exemplos antigos não têm).
    init(analysis: PhotoAnalysis, featurePrint: [Float], deep: Bool) {
        let scene: SceneAssessment? = analysis.sceneLabels != nil ? SceneClassifier.assess(analysis) : nil
        self.init(
            featurePrint: featurePrint,
            iso: analysis.iso,
            meanLuma: analysis.exposure.meanLuma,
            asShotTemperature: analysis.asShotTemperature,
            asShotTint: analysis.asShotTint,
            subjectLuma: analysis.subject?.keyLuma,
            backgroundLuma: analysis.subject?.backgroundLuma,
            subjectHighlights: analysis.subject?.p95Luma,
            saturation: analysis.color?.saturation,
            strangeColor: analysis.color?.strangeColorScore,
            backstage: scene?.backstage,
            stage: scene?.stage,
            faceCount: deep ? analysis.faces.count : nil,
            largestFace: deep ? (analysis.largestFace?.bounds.width ?? 0) : nil
        )
        printRevision = FeaturePrint.revision(stored: analysis.printRevision, count: featurePrint.count)
    }

    public init?(_ analysis: PhotoAnalysis) {
        guard let print = analysis.featurePrint else { return nil }
        self.init(analysis: analysis, featurePrint: print, deep: analysis.subject != nil || analysis.sceneLabels != nil)
    }

    public init(_ example: ExampleRecord) {
        self.init(analysis: example.analysis, featurePrint: example.featurePrint, deep: example.hasDeepAnalysis)
    }

    /// Tem as informações da análise nova.
    public var isDeep: Bool { subjectLuma != nil || saturation != nil || backstage != nil }
}

/// Transforma uma foto num vetor curto de números para o modelo:
/// componentes principais (PCA) da "impressão digital" da cena + dados da
/// câmera, todos padronizados.
public struct FeatureEncoder: Codable, Equatable, Sendable {
    public var printDimension: Int
    /// Conta das impressões digitais com que ele aprendeu.
    var printRevision: Int?
    var printMean: [Double]
    /// k vetores de tamanho `printDimension`.
    var components: [[Double]]
    var metadataMeans: [Double]
    var scaleMeans: [Double]
    var scaleDeviations: [Double]
    /// 1 (ou nil): só dados da câmera. 2: também assunto, cor, cena e rostos.
    var metadataVersion: Int?

    public var dimension: Int { scaleMeans.count }

    /// Usa os dados novos da análise.
    public var usesDeepFeatures: Bool { (metadataVersion ?? 1) >= 2 }

    var metadataCount: Int { Self.metadataCount(version: metadataVersion ?? 1) }

    static func metadataCount(version: Int) -> Int { version >= 2 ? 13 : 4 }

    /// Dados da foto em escala parecida. Versão 1: ISO (stops), brilho,
    /// temperatura (mired/100), tint. Versão 2 acrescenta luz do assunto e do
    /// fundo, partes claras, saturação, cor estranha, bastidores, palco e rostos.
    static func rawMetadata(_ input: LearningInput, defaults: [Double]?, version: Int = 1) -> [Double] {
        let values = optionalMetadata(input, version: version)
        let fallback: [Double] = [3, input.meanLuma * 4, 2.5, 0, input.meanLuma * 4, input.meanLuma * 4, 1.6, 0.6, 0, 0, 0, 0, 0]
        return values.enumerated().map { index, value in value ?? defaults?[index] ?? fallback[index] }
    }

    /// Cada dado, ou nil quando não se sabe.
    static func optionalMetadata(_ input: LearningInput, version: Int) -> [Double?] {
        var values: [Double?] = [
            input.iso.map { log2(max($0, 25) / 100) },
            input.meanLuma * 4,
            input.asShotTemperature.map { Stats.mired($0) / 100 },
            input.asShotTint.map { $0 / 20 }
        ]
        guard version >= 2 else { return values }
        values += [
            input.subjectLuma.map { $0 * 4 },
            input.backgroundLuma.map { $0 * 4 },
            input.subjectHighlights.map { $0 * 2 },
            input.saturation.map { $0 * 4 },
            input.strangeColor.map { $0 * 2 },
            input.backstage.map { $0 * 2 },
            input.stage.map { $0 * 2 },
            input.faceCount.map { log2(1 + Double($0)) },
            input.largestFace.map { $0 * 5 }
        ]
        return values
    }

    /// Ajusta o codificador aos exemplos (PCA aleatorizado + padronização).
    public static func fit(_ inputs: [LearningInput], components wanted: Int, seed: UInt64 = 42) -> FeatureEncoder? {
        guard let dimension = inputs.first?.featurePrint.count, dimension > 0 else { return nil }
        let rows = inputs.filter { $0.featurePrint.count == dimension }
        let n = rows.count
        guard n >= 4 else { return nil }
        let k = max(1, min(wanted, n - 1, dimension))

        // Média e dados centralizados
        var mean = [Double](repeating: 0, count: dimension)
        for row in rows {
            for (index, value) in row.featurePrint.enumerated() { mean[index] += Double(value) }
        }
        mean = mean.map { $0 / Double(n) }
        var centered = Matrix(rows: n, columns: dimension)
        for (i, row) in rows.enumerated() {
            for j in 0..<dimension { centered[i, j] = Double(row.featurePrint[j]) - mean[j] }
        }

        // PCA aleatorizado: Y = X·Ω, Q = base de Y, B = Qᵀ·X, autovetores de B·Bᵀ.
        let sketch = min(k + 8, n, dimension)
        var generator = SplitMix64(seed: seed)
        var omega = Matrix(rows: dimension, columns: sketch)
        for index in omega.values.indices { omega.values[index] = generator.nextGaussian() }
        var y = centered.multiplied(by: omega)
        // Uma iteração de potência melhora a precisão: Y = X·(Xᵀ·Y)
        y = LinearAlgebra.orthonormalizeColumns(y)
        y = centered.multiplied(by: centered.transposed.multiplied(by: y))
        let q = LinearAlgebra.orthonormalizeColumns(y)
        let b = q.transposed.multiplied(by: centered) // sketch × dimension
        let gram = b.multiplied(by: b.transposed)     // sketch × sketch
        let eigen = LinearAlgebra.symmetricEigen(gram)

        var components: [[Double]] = []
        for column in 0..<min(k, eigen.values.count) {
            let lambda = eigen.values[column]
            guard lambda > 1e-10 else { break }
            let sigma = lambda.squareRoot()
            var direction = [Double](repeating: 0, count: dimension)
            for r in 0..<b.rows {
                let u = eigen.vectors[r, column] / sigma
                if u == 0 { continue }
                for j in 0..<dimension { direction[j] += b[r, j] * u }
            }
            components.append(direction)
        }
        guard !components.isEmpty else { return nil }

        // Dados novos só quando uma parte boa dos exemplos tem a análise nova.
        let deepShare = Double(rows.filter(\.isDeep).count) / Double(n)
        let version = deepShare >= 0.2 ? 2 : 1
        let count = metadataCount(version: version)

        var encoder = FeatureEncoder(
            printDimension: dimension,
            printMean: mean,
            components: components,
            metadataMeans: [],
            scaleMeans: [],
            scaleDeviations: [],
            metadataVersion: version
        )
        encoder.printRevision = rows[0].printRevision

        // Médias dos dados (para preencher o que faltar)
        var sums = [Double](repeating: 0, count: count)
        var counts = [Double](repeating: 0, count: count)
        for input in rows {
            for (index, value) in optionalMetadata(input, version: version).enumerated() {
                guard let value else { continue }
                sums[index] += value
                counts[index] += 1
            }
        }
        encoder.metadataMeans = (0..<count).map { counts[$0] > 0 ? sums[$0] / counts[$0] : 0 }

        // Padronização
        let unscaled = rows.map { encoder.unscaledFeatures($0) }
        let d = unscaled[0].count
        var means = [Double](repeating: 0, count: d)
        for vector in unscaled { for j in 0..<d { means[j] += vector[j] } }
        means = means.map { $0 / Double(n) }
        var deviations = [Double](repeating: 0, count: d)
        for vector in unscaled { for j in 0..<d { deviations[j] += (vector[j] - means[j]) * (vector[j] - means[j]) } }
        deviations = deviations.map { max(($0 / Double(n)).squareRoot(), 1e-6) }
        encoder.scaleMeans = means
        encoder.scaleDeviations = deviations
        return encoder
    }

    func unscaledFeatures(_ input: LearningInput) -> [Double] {
        var features: [Double] = []
        features.reserveCapacity(components.count + metadataCount)
        input.featurePrint.withUnsafeBufferPointer { print in
            for component in components {
                var sum = 0.0
                for j in 0..<printDimension { sum += (Double(print[j]) - printMean[j]) * component[j] }
                features.append(sum)
            }
        }
        features += Self.rawMetadata(input, defaults: metadataMeans, version: metadataVersion ?? 1)
        return features
    }

    /// Vetor padronizado, ou nil se a "impressão digital" veio de outra conta
    /// (por exemplo, de outra versão do macOS).
    public func encode(_ input: LearningInput) -> [Double]? {
        guard input.featurePrint.count == printDimension,
              FeaturePrint.revision(stored: input.printRevision, count: printDimension) == FeaturePrint.revision(stored: printRevision, count: printDimension) else { return nil }
        let raw = unscaledFeatures(input)
        return (0..<raw.count).map { (raw[$0] - scaleMeans[$0]) / scaleDeviations[$0] }
    }
}
