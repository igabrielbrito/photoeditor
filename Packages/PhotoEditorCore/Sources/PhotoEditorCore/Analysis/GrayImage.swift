import Foundation

/// Imagem em tons de cinza, 8 bits, usada para as medições de nitidez e exposição.
public struct GrayImage: Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width > 0 && height > 0 && pixels.count >= width * height, "dimensões inválidas")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    // MARK: - Exposição

    public func exposureStats() -> ExposureStats {
        var histogram = [Int](repeating: 0, count: 256)
        let count = width * height
        pixels.withUnsafeBufferPointer { buffer in
            for index in 0..<count { histogram[Int(buffer[index])] += 1 }
        }
        var sum = 0
        for (value, amount) in histogram.enumerated() { sum += value * amount }
        let highlights = histogram[250...].reduce(0, +)
        let shadows = histogram[0...5].reduce(0, +)
        let total = Double(count)
        return ExposureStats(
            meanLuma: Double(sum) / total / 255.0,
            highlightClip: Double(highlights) / total,
            shadowClip: Double(shadows) / total
        )
    }

    // MARK: - Nitidez

    /// Variância do Laplaciano (3×3) numa região, em pixels. Alto = nítido.
    public func laplacianVariance(x0: Int, y0: Int, x1: Int, y1: Int) -> Double {
        let left = max(1, x0), top = max(1, y0)
        let right = min(width - 1, x1), bottom = min(height - 1, y1)
        guard right > left, bottom > top else { return 0 }
        var sum = 0.0
        var sumSquares = 0.0
        var count = 0.0
        pixels.withUnsafeBufferPointer { p in
            for y in top..<bottom {
                let row = y * width
                for x in left..<right {
                    let center = Int(p[row + x])
                    let value = Int(p[row + x - 1]) + Int(p[row + x + 1]) + Int(p[row - width + x]) + Int(p[row + width + x]) - 4 * center
                    let v = Double(value)
                    sum += v
                    sumSquares += v * v
                    count += 1
                }
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / count
        return max(0, sumSquares / count - mean * mean)
    }

    public func laplacianVariance(in rect: NormalizedRect) -> Double {
        let x0 = Int(rect.x * Double(width))
        let y0 = Int(rect.y * Double(height))
        let x1 = Int((rect.x + rect.width) * Double(width))
        let y1 = Int((rect.y + rect.height) * Double(height))
        return laplacianVariance(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    /// Nitidez geral: divide a imagem em `grid`×`grid` regiões e devolve o
    /// percentil `percentile` da nitidez delas. Assim uma foto com fundo
    /// desfocado (de propósito) mas assunto nítido continua sendo "nítida",
    /// enquanto uma foto tremida (tudo borrado) fica com nota baixa.
    public func regionalSharpness(grid: Int = 6, percentile: Double = 0.9) -> Double {
        var values: [Double] = []
        values.reserveCapacity(grid * grid)
        for row in 0..<grid {
            for column in 0..<grid {
                let x0 = column * width / grid
                let x1 = (column + 1) * width / grid
                let y0 = row * height / grid
                let y1 = (row + 1) * height / grid
                values.append(laplacianVariance(x0: x0, y0: y0, x1: x1, y1: y1))
            }
        }
        return Stats.percentile(values, percentile)
    }
}
