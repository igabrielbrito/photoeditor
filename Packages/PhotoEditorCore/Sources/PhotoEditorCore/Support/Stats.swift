import Foundation

public enum Stats {
    public static func median(_ values: [Double]) -> Double {
        percentile(values, 0.5)
    }

    /// Percentil com interpolação linear (`p` entre 0 e 1).
    public static func percentile(_ values: [Double], _ p: Double) -> Double {
        let sorted = values.filter { $0.isFinite }.sorted()
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let position = min(max(p, 0), 1) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let fraction = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }

    /// Mediana ponderada (valor, peso).
    public static func weightedMedian(_ items: [(Double, Double)]) -> Double {
        let sorted = items.filter { $0.0.isFinite && $0.1 > 0 }.sorted { $0.0 < $1.0 }
        guard !sorted.isEmpty else { return 0 }
        let total = sorted.reduce(0.0) { $0 + $1.1 }
        var running = 0.0
        for (value, weight) in sorted {
            running += weight
            if running >= total / 2 { return value }
        }
        return sorted[sorted.count - 1].0
    }

    /// Desvio absoluto mediano, escalado para equivaler ao desvio padrão numa normal.
    public static func robustSpread(_ values: [Double]) -> Double {
        let center = median(values)
        return median(values.map { abs($0 - center) }) * 1.4826
    }

    public static func euclideanDistance(_ a: [Float], _ b: [Float]) -> Double {
        // Tamanhos diferentes são contas diferentes: não se comparam.
        let count = a.count
        guard count > 0, count == b.count else { return .infinity }
        var sum: Float = 0
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                for index in 0..<count {
                    let d = pa[index] - pb[index]
                    sum += d * d
                }
            }
        }
        return Double(sum).squareRoot()
    }

    public static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }

    /// Kelvin → mired (escala em que diferenças de cor são mais uniformes).
    public static func mired(_ kelvin: Double) -> Double { 1_000_000 / max(kelvin, 1) }
    public static func kelvin(fromMired mired: Double) -> Double { 1_000_000 / max(mired, 1) }
}
