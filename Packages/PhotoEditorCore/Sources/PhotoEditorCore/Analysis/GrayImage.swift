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

    // MARK: - Regiões e máscaras

    /// Luz de uma região da foto.
    public struct RegionLuma: Equatable, Sendable {
        /// Pixels medidos.
        public var count: Int
        /// Média (0–1, gama sRGB).
        public var mean: Double
        /// Percentil 95 (0–1): onde estão as partes mais claras.
        public var p95: Double
        /// Fração estourada (≥ 250/255).
        public var highlightClip: Double
        /// Fração quase preta (≤ 5/255).
        public var shadowClip: Double

        init?(histogram: [Int]) {
            let count = histogram.reduce(0, +)
            guard count > 0 else { return nil }
            var sum = 0
            for (value, amount) in histogram.enumerated() { sum += value * amount }
            var cumulative = 0
            var p95 = 255
            let limit = Int((Double(count) * 0.95).rounded(.up))
            for (value, amount) in histogram.enumerated() {
                cumulative += amount
                if cumulative >= limit { p95 = value; break }
            }
            self.count = count
            mean = Double(sum) / Double(count) / 255
            self.p95 = Double(p95) / 255
            highlightClip = Double(histogram[250...].reduce(0, +)) / Double(count)
            shadowClip = Double(histogram[0...5].reduce(0, +)) / Double(count)
        }
    }

    /// Luz dentro (ou fora) de uma máscara do mesmo tamanho da imagem.
    /// Pixels da máscara com valor ≥ `threshold` contam como "dentro".
    public func regionLuma(mask: GrayImage, threshold: UInt8 = 128, inside: Bool = true) -> RegionLuma? {
        let mask = mask.width == width && mask.height == height ? mask : mask.resampled(width: width, height: height)
        var histogram = [Int](repeating: 0, count: 256)
        pixels.withUnsafeBufferPointer { p in
            mask.pixels.withUnsafeBufferPointer { m in
                for index in 0..<(width * height) where (m[index] >= threshold) == inside {
                    histogram[Int(p[index])] += 1
                }
            }
        }
        return RegionLuma(histogram: histogram)
    }

    /// Luz dentro de um retângulo.
    public func regionLuma(in rect: NormalizedRect) -> RegionLuma? {
        let r = rect.clamped()
        let x0 = Int(r.x * Double(width)), x1 = max(x0 + 1, Int(r.maxX * Double(width)))
        let y0 = Int(r.y * Double(height)), y1 = max(y0 + 1, Int(r.maxY * Double(height)))
        var histogram = [Int](repeating: 0, count: 256)
        pixels.withUnsafeBufferPointer { p in
            for y in y0..<min(y1, height) {
                for x in x0..<min(x1, width) { histogram[Int(p[y * width + x])] += 1 }
            }
        }
        return RegionLuma(histogram: histogram)
    }

    /// Redimensiona pelo vizinho mais próximo (para máscaras).
    public func resampled(width newWidth: Int, height newHeight: Int) -> GrayImage {
        guard newWidth != width || newHeight != height else { return self }
        var result = [UInt8](repeating: 0, count: newWidth * newHeight)
        for y in 0..<newHeight {
            let sourceY = min(height - 1, y * height / newHeight)
            for x in 0..<newWidth {
                let sourceX = min(width - 1, x * width / newWidth)
                result[y * newWidth + x] = pixels[sourceY * width + sourceX]
            }
        }
        return GrayImage(width: newWidth, height: newHeight, pixels: result)
    }

    /// Fração dos pixels com valor ≥ `threshold` (área de uma máscara).
    public func coverage(threshold: UInt8 = 128) -> Double {
        let count = width * height
        var inside = 0
        pixels.withUnsafeBufferPointer { p in
            for index in 0..<count where p[index] >= threshold { inside += 1 }
        }
        return Double(inside) / Double(count)
    }

    /// Retângulo que contém todos os pixels com valor ≥ `threshold`.
    public func boundingBox(threshold: UInt8 = 128) -> NormalizedRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where pixels[row + x] >= threshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return NormalizedRect(
            x: Double(minX) / Double(width),
            y: Double(minY) / Double(height),
            width: Double(maxX - minX + 1) / Double(width),
            height: Double(maxY - minY + 1) / Double(height)
        )
    }

    /// Máscara com os retângulos pintados de branco (255) sobre preto.
    public static func mask(width: Int, height: Int, rects: [NormalizedRect]) -> GrayImage {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for rect in rects {
            let r = rect.clamped()
            let x0 = Int(r.x * Double(width)), x1 = min(width, Int((r.maxX * Double(width)).rounded(.up)))
            let y0 = Int(r.y * Double(height)), y1 = min(height, Int((r.maxY * Double(height)).rounded(.up)))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                for x in x0..<x1 { pixels[y * width + x] = 255 }
            }
        }
        return GrayImage(width: width, height: height, pixels: pixels)
    }

    /// Variância do Laplaciano só dentro (ou só fora) da máscara: nitidez do
    /// assunto separada da nitidez do fundo.
    public func laplacianVariance(mask: GrayImage, threshold: UInt8 = 128, inside: Bool = true) -> Double? {
        let mask = mask.width == width && mask.height == height ? mask : mask.resampled(width: width, height: height)
        guard width > 2, height > 2 else { return nil }
        var sum = 0.0, sumSquares = 0.0, count = 0.0
        pixels.withUnsafeBufferPointer { p in
            mask.pixels.withUnsafeBufferPointer { m in
                for y in 1..<(height - 1) {
                    let row = y * width
                    for x in 1..<(width - 1) where (m[row + x] >= threshold) == inside {
                        let center = Int(p[row + x])
                        let value = Int(p[row + x - 1]) + Int(p[row + x + 1]) + Int(p[row - width + x]) + Int(p[row + width + x]) - 4 * center
                        let v = Double(value)
                        sum += v
                        sumSquares += v * v
                        count += 1
                    }
                }
            }
        }
        guard count >= 64 else { return nil }
        let mean = sum / count
        return max(0, sumSquares / count - mean * mean)
    }

    /// Nitidez regional (como `regionalSharpness`) só nas regiões fora da máscara:
    /// o quanto o fundo está nítido.
    public func regionalSharpness(excluding mask: GrayImage, grid: Int = 8, percentile: Double = 0.9, threshold: UInt8 = 128) -> Double? {
        let mask = mask.width == width && mask.height == height ? mask : mask.resampled(width: width, height: height)
        var values: [Double] = []
        for row in 0..<grid {
            for column in 0..<grid {
                let x0 = column * width / grid, x1 = (column + 1) * width / grid
                let y0 = row * height / grid, y1 = (row + 1) * height / grid
                var inside = 0, total = 0
                for y in stride(from: y0, to: y1, by: 2) {
                    for x in stride(from: x0, to: x1, by: 2) {
                        total += 1
                        if mask.pixels[y * width + x] >= threshold { inside += 1 }
                    }
                }
                // Só regiões quase todas de fundo.
                guard total > 0, Double(inside) / Double(total) < 0.1 else { continue }
                values.append(laplacianVariance(x0: x0, y0: y0, x1: x1, y1: y1))
            }
        }
        guard values.count >= 3 else { return nil }
        return Stats.percentile(values, percentile)
    }

    // MARK: - Foco (independente do contraste)

    /// "Blur effect" (Crete et al., 2007): 0 = nítida, 1 = totalmente borrada.
    /// Usa um desfoque de comparação de 5 pixels, sensível aos 1–4 pixels de
    /// desfoque de um olho fora de foco numa imagem de ~3000 pixels.
    ///
    /// Compara a região com uma versão desfocada dela mesma: numa região
    /// nítida, desfocar muda muito a diferença entre pixels vizinhos; numa
    /// região já borrada, quase nada. Por ser uma razão, não depende do
    /// contraste nem do brilho (pele escura ou clara, palco ou plateia).
    /// Devolve nil em regiões lisas demais para julgar.
    public func blurEffect(in rect: NormalizedRect? = nil) -> Double? {
        let r = (rect ?? NormalizedRect(x: 0, y: 0, width: 1, height: 1)).clamped()
        let x0 = Int(r.x * Double(width)), x1 = min(width, Int((r.maxX * Double(width)).rounded(.up)))
        let y0 = Int(r.y * Double(height)), y1 = min(height, Int((r.maxY * Double(height)).rounded(.up)))
        return blurEffect(x0: x0, y0: y0, x1: x1, y1: y1)
    }

    public func blurEffect(x0: Int, y0: Int, x1: Int, y1: Int) -> Double? {
        let w = x1 - x0, h = y1 - y0
        guard w >= 12, h >= 12 else { return nil }
        let radius = 2
        var sumFV = 0.0, sumVV = 0.0, sumFH = 0.0, sumVH = 0.0
        pixels.withUnsafeBufferPointer { p in
            // Vertical: média móvel de 9 pixels em cada coluna.
            var column = [Double](repeating: 0, count: h)
            var blurred = [Double](repeating: 0, count: h)
            for x in x0..<x1 {
                for y in 0..<h { column[y] = Double(p[(y0 + y) * width + x]) }
                for y in 0..<h {
                    let a = max(0, y - radius), b = min(h - 1, y + radius)
                    var sum = 0.0
                    for k in a...b { sum += column[k] }
                    blurred[y] = sum / Double(b - a + 1)
                }
                for y in 1..<h {
                    let df = abs(column[y] - column[y - 1])
                    let db = abs(blurred[y] - blurred[y - 1])
                    sumFV += df
                    sumVV += max(0, df - db)
                }
            }
            // Horizontal: o mesmo em cada linha.
            var row = [Double](repeating: 0, count: w)
            var blurredRow = [Double](repeating: 0, count: w)
            for y in y0..<y1 {
                for x in 0..<w { row[x] = Double(p[y * width + x0 + x]) }
                for x in 0..<w {
                    let a = max(0, x - radius), b = min(w - 1, x + radius)
                    var sum = 0.0
                    for k in a...b { sum += row[k] }
                    blurredRow[x] = sum / Double(b - a + 1)
                }
                for x in 1..<w {
                    let df = abs(row[x] - row[x - 1])
                    let db = abs(blurredRow[x] - blurredRow[x - 1])
                    sumFH += df
                    sumVH += max(0, df - db)
                }
            }
        }
        // Região quase lisa: não dá para dizer se está em foco.
        let pixelsCount = Double(w * h)
        guard sumFV + sumFH > pixelsCount * 0.6 else { return nil }
        let vertical = sumFV > 0 ? (sumFV - sumVV) / sumFV : 1
        let horizontal = sumFH > 0 ? (sumFH - sumVH) / sumFH : 1
        return Stats.clamp(max(vertical, horizontal), 0, 1)
    }

    /// Qualidade de foco (0–1, maior = mais nítida) numa região.
    public func focus(in rect: NormalizedRect? = nil) -> Double? {
        blurEffect(in: rect).map { 1 - $0 }
    }

    // MARK: - Tons

    /// Percentis de luz, contraste local e luzes fortes no quadro.
    public func toneStats() -> (p5: Double, p50: Double, p95: Double, localContrast: Double, brightLights: Double) {
        var histogram = [Int](repeating: 0, count: 256)
        let count = width * height
        var laplacianSum = 0.0
        var laplacianCount = 0.0
        pixels.withUnsafeBufferPointer { p in
            for index in 0..<count { histogram[Int(p[index])] += 1 }
            // Contraste local: |Laplaciano| médio, amostrado a cada 2 pixels.
            if width > 2, height > 2 {
                for y in stride(from: 1, to: height - 1, by: 2) {
                    let row = y * width
                    for x in stride(from: 1, to: width - 1, by: 2) {
                        let center = Int(p[row + x])
                        let value = Int(p[row + x - 1]) + Int(p[row + x + 1]) + Int(p[row - width + x]) + Int(p[row + width + x]) - 4 * center
                        laplacianSum += Double(abs(value))
                        laplacianCount += 1
                    }
                }
            }
        }
        func percentile(_ fraction: Double) -> Double {
            let limit = Int((Double(count) * fraction).rounded(.up))
            var cumulative = 0
            for (value, amount) in histogram.enumerated() {
                cumulative += amount
                if cumulative >= max(limit, 1) { return Double(value) / 255 }
            }
            return 1
        }
        let bright = Double(histogram[242...].reduce(0, +)) / Double(count)
        let local = laplacianCount > 0 ? laplacianSum / laplacianCount / 255 : 0
        return (percentile(0.05), percentile(0.5), percentile(0.95), local, bright)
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
