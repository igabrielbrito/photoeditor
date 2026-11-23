import Foundation

/// O que o aprendizado sabe sobre uma foto (vem da análise ou de um exemplo).
public struct LearningInput: Sendable {
    public var featurePrint: [Float]
    public var iso: Double?
    public var meanLuma: Double
    public var asShotTemperature: Double?
    public var asShotTint: Double?

    public init(featurePrint: [Float], iso: Double?, meanLuma: Double, asShotTemperature: Double?, asShotTint: Double?) {
        self.featurePrint = featurePrint
        self.iso = iso
        self.meanLuma = meanLuma
        self.asShotTemperature = asShotTemperature
        self.asShotTint = asShotTint
    }

    public init?(_ analysis: PhotoAnalysis) {
        guard let print = analysis.featurePrint else { return nil }
        self.init(featurePrint: print, iso: analysis.iso, meanLuma: analysis.exposure.meanLuma, asShotTemperature: analysis.asShotTemperature, asShotTint: analysis.asShotTint)
    }

    public init(_ example: ExampleRecord) {
        self.init(featurePrint: example.featurePrint, iso: example.iso, meanLuma: example.meanLuma, asShotTemperature: example.asShotTemperature, asShotTint: example.asShotTint)
    }
}

/// Transforma uma foto num vetor curto de números para o modelo:
/// componentes principais (PCA) da "impressão digital" da cena + dados da
/// câmera, todos padronizados.
public struct FeatureEncoder: Codable, Equatable, Sendable {
    public var printDimension: Int
    var printMean: [Double]
    /// k vetores de tamanho `printDimension`.
    var components: [[Double]]
    var metadataMeans: [Double]
    var scaleMeans: [Double]
    var scaleDeviations: [Double]

    public var dimension: Int { scaleMeans.count }

    static let metadataCount = 4

    /// Dados da câmera em escala parecida: ISO (stops), brilho, temperatura (mired/100), tint.
    static func rawMetadata(_ input: LearningInput, defaults: [Double]?) -> [Double] {
        let iso = input.iso.map { log2(max($0, 25) / 100) }
        let wb = input.asShotTemperature.map { Stats.mired($0) / 100 }
        let tint = input.asShotTint.map { $0 / 20 }
        return [
            iso ?? defaults?[0] ?? 3,
            input.meanLuma * 4,
            wb ?? defaults?[2] ?? 2.5,
            tint ?? defaults?[3] ?? 0
        ]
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

        var encoder = FeatureEncoder(
            printDimension: dimension,
            printMean: mean,
            components: components,
            metadataMeans: [],
            scaleMeans: [],
            scaleDeviations: []
        )

        // Médias dos dados da câmera (para preencher o que faltar)
        var sums = [Double](repeating: 0, count: metadataCount)
        var counts = [Double](repeating: 0, count: metadataCount)
        for input in rows {
            let raw = rawMetadata(input, defaults: nil)
            let present = [input.iso != nil, true, input.asShotTemperature != nil, input.asShotTint != nil]
            for index in 0..<metadataCount where present[index] {
                sums[index] += raw[index]
                counts[index] += 1
            }
        }
        encoder.metadataMeans = (0..<metadataCount).map { counts[$0] > 0 ? sums[$0] / counts[$0] : 0 }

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
        features.reserveCapacity(components.count + Self.metadataCount)
        input.featurePrint.withUnsafeBufferPointer { print in
            for component in components {
                var sum = 0.0
                for j in 0..<printDimension { sum += (Double(print[j]) - printMean[j]) * component[j] }
                features.append(sum)
            }
        }
        features += Self.rawMetadata(input, defaults: metadataMeans)
        return features
    }

    /// Vetor padronizado, ou nil se a "impressão digital" tiver outro tamanho
    /// (por exemplo, gerada por outra versão do macOS).
    public func encode(_ input: LearningInput) -> [Double]? {
        guard input.featurePrint.count == printDimension else { return nil }
        let raw = unscaledFeatures(input)
        return (0..<raw.count).map { (raw[$0] - scaleMeans[$0]) / scaleDeviations[$0] }
    }
}
