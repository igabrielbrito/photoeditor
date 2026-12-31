import Foundation

/// Álgebra linear pequena e sem dependências (roda igual em macOS e Linux).
/// Matrizes são guardadas linha a linha num vetor só.
struct Matrix: Equatable {
    var rows: Int
    var columns: Int
    var values: [Double]

    init(rows: Int, columns: Int, repeating value: Double = 0) {
        self.rows = rows
        self.columns = columns
        self.values = [Double](repeating: value, count: rows * columns)
    }

    init(rows: Int, columns: Int, values: [Double]) {
        precondition(values.count == rows * columns)
        self.rows = rows
        self.columns = columns
        self.values = values
    }

    subscript(row: Int, column: Int) -> Double {
        get { values[row * columns + column] }
        set { values[row * columns + column] = newValue }
    }

    func row(_ index: Int) -> ArraySlice<Double> {
        values[(index * columns)..<((index + 1) * columns)]
    }

    func column(_ index: Int) -> [Double] {
        (0..<rows).map { self[$0, index] }
    }

    /// self × other
    func multiplied(by other: Matrix) -> Matrix {
        precondition(columns == other.rows)
        var result = Matrix(rows: rows, columns: other.columns)
        values.withUnsafeBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in
                result.values.withUnsafeMutableBufferPointer { r in
                    for i in 0..<rows {
                        for k in 0..<columns {
                            let aik = a[i * columns + k]
                            if aik == 0 { continue }
                            let bRow = k * other.columns
                            let rRow = i * other.columns
                            for j in 0..<other.columns {
                                r[rRow + j] += aik * b[bRow + j]
                            }
                        }
                    }
                }
            }
        }
        return result
    }

    var transposed: Matrix {
        var result = Matrix(rows: columns, columns: rows)
        for i in 0..<rows {
            for j in 0..<columns {
                result[j, i] = self[i, j]
            }
        }
        return result
    }
}

enum LinearAlgebra {
    static func dot(_ a: [Double], _ b: [Double]) -> Double {
        var sum = 0.0
        let count = min(a.count, b.count)
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                for index in 0..<count { sum += pa[index] * pb[index] }
            }
        }
        return sum
    }

    /// Resolve A·x = b para A simétrica positiva definida (Cholesky).
    /// Acrescenta um pouco à diagonal se a matriz for quase singular.
    static func solveSymmetric(_ a: Matrix, _ b: [Double]) -> [Double]? {
        let n = a.rows
        guard n == a.columns, b.count == n, n > 0 else { return nil }
        var jitter = 0.0
        for _ in 0..<6 {
            var l = Matrix(rows: n, columns: n)
            var ok = true
            for i in 0..<n {
                for j in 0...i {
                    var sum = a[i, j] + (i == j ? jitter : 0)
                    for k in 0..<j { sum -= l[i, k] * l[j, k] }
                    if i == j {
                        if sum <= 1e-12 { ok = false; break }
                        l[i, i] = sum.squareRoot()
                    } else {
                        l[i, j] = sum / l[j, j]
                    }
                }
                if !ok { break }
            }
            if ok {
                // L·y = b
                var y = [Double](repeating: 0, count: n)
                for i in 0..<n {
                    var sum = b[i]
                    for k in 0..<i { sum -= l[i, k] * y[k] }
                    y[i] = sum / l[i, i]
                }
                // Lᵀ·x = y
                var x = [Double](repeating: 0, count: n)
                for i in stride(from: n - 1, through: 0, by: -1) {
                    var sum = y[i]
                    for k in (i + 1)..<n { sum -= l[k, i] * x[k] }
                    x[i] = sum / l[i, i]
                }
                return x
            }
            jitter = jitter == 0 ? 1e-8 : jitter * 100
        }
        return nil
    }

    /// Autovalores e autovetores de uma matriz simétrica pequena (método de Jacobi).
    /// Devolve os pares em ordem decrescente de autovalor; cada autovetor é uma coluna.
    static func symmetricEigen(_ input: Matrix, sweeps: Int = 60) -> (values: [Double], vectors: Matrix) {
        let n = input.rows
        var a = input
        var v = Matrix(rows: n, columns: n)
        for i in 0..<n { v[i, i] = 1 }
        for _ in 0..<sweeps {
            var offDiagonal = 0.0
            for i in 0..<n { for j in (i + 1)..<n { offDiagonal += a[i, j] * a[i, j] } }
            if offDiagonal < 1e-18 { break }
            for p in 0..<n {
                for q in (p + 1)..<n {
                    let apq = a[p, q]
                    if abs(apq) < 1e-300 { continue }
                    let theta = (a[q, q] - a[p, p]) / (2 * apq)
                    let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let c = 1 / (t * t + 1).squareRoot()
                    let s = t * c
                    for k in 0..<n {
                        let akp = a[k, p], akq = a[k, q]
                        a[k, p] = c * akp - s * akq
                        a[k, q] = s * akp + c * akq
                    }
                    for k in 0..<n {
                        let apk = a[p, k], aqk = a[q, k]
                        a[p, k] = c * apk - s * aqk
                        a[q, k] = s * apk + c * aqk
                    }
                    for k in 0..<n {
                        let vkp = v[k, p], vkq = v[k, q]
                        v[k, p] = c * vkp - s * vkq
                        v[k, q] = s * vkp + c * vkq
                    }
                }
            }
        }
        let order = (0..<n).sorted { a[$0, $0] > a[$1, $1] }
        var sortedVectors = Matrix(rows: n, columns: n)
        for (newColumn, oldColumn) in order.enumerated() {
            for row in 0..<n { sortedVectors[row, newColumn] = v[row, oldColumn] }
        }
        return (order.map { a[$0, $0] }, sortedVectors)
    }

    /// Ortonormaliza as colunas (Gram-Schmidt modificado). Colunas nulas viram zero.
    static func orthonormalizeColumns(_ m: Matrix) -> Matrix {
        var result = m
        for j in 0..<m.columns {
            for previous in 0..<j {
                var projection = 0.0
                for i in 0..<m.rows { projection += result[i, j] * result[i, previous] }
                for i in 0..<m.rows { result[i, j] -= projection * result[i, previous] }
            }
            var norm = 0.0
            for i in 0..<m.rows { norm += result[i, j] * result[i, j] }
            norm = norm.squareRoot()
            for i in 0..<m.rows { result[i, j] = norm > 1e-12 ? result[i, j] / norm : 0 }
        }
        return result
    }

    static func softmax(_ logits: [Double]) -> [Double] {
        guard let maximum = logits.max() else { return [] }
        let exps = logits.map { exp($0 - maximum) }
        let sum = exps.reduce(0, +)
        return exps.map { $0 / sum }
    }

    static func sigmoid(_ value: Double) -> Double {
        1 / (1 + exp(-value))
    }
}

/// Gerador pseudoaleatório determinístico (os treinos dão sempre o mesmo resultado).
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Normal padrão (Box-Muller).
    mutating func nextGaussian() -> Double {
        let u1 = max(Double.random(in: 0..<1, using: &self), 1e-12)
        let u2 = Double.random(in: 0..<1, using: &self)
        return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}
