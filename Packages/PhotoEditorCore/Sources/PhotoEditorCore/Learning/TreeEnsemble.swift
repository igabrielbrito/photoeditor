import Foundation

/// Conjunto de árvores de regressão treinadas por gradient boosting.
///
/// Cada árvore corrige o erro das anteriores um pouco de cada vez. Diferente
/// de uma regressão linear, pega combinações ("6D **e** 50 mm 1.4 pedem mais
/// textura", "só quando há LED estourando atrás é que você baixa os realces").
/// Rápido para os tamanhos daqui (centenas a poucos milhares de fotos): os
/// valores de cada dado são agrupados em faixas antes do treino.
public struct TreeEnsemble: Codable, Equatable, Sendable {
    public struct Parameters: Equatable, Sendable {
        public var rounds: Int
        public var depth: Int
        public var learningRate: Double
        /// Mínimo de fotos em cada folha.
        public var minLeaf: Int
        /// Fração das fotos sorteada para cada árvore.
        public var subsample: Double
        /// Faixas por dado.
        public var bins: Int
        /// Regularização das folhas (puxa valores de folhas pequenas para zero).
        public var l2: Double

        public init(rounds: Int = 60, depth: Int = 3, learningRate: Double = 0.1, minLeaf: Int = 8, subsample: Double = 0.8, bins: Int = 24, l2: Double = 4) {
            self.rounds = rounds
            self.depth = depth
            self.learningRate = learningRate
            self.minLeaf = minLeaf
            self.subsample = subsample
            self.bins = bins
            self.l2 = l2
        }
    }

    struct Node: Codable, Equatable, Sendable {
        /// -1 = folha.
        var feature: Int
        var threshold: Double
        var left: Int
        var right: Int
        var value: Double
    }

    var base: Double
    var trees: [[Node]]

    public var treeCount: Int { trees.count }

    public func predict(_ x: [Double]) -> Double {
        var result = base
        for tree in trees { result += Self.evaluate(tree, x) }
        return result
    }

    static func evaluate(_ tree: [Node], _ x: [Double]) -> Double {
        guard !tree.isEmpty else { return 0 }
        var index = 0
        while true {
            let node = tree[index]
            if node.feature < 0 { return node.value }
            let value = node.feature < x.count ? x[node.feature] : 0
            index = value <= node.threshold ? node.left : node.right
        }
    }

    // MARK: - Treino

    public static func fit(rows: [[Double]], targets: [Double], parameters: Parameters = Parameters(), seed: UInt64 = 1) -> TreeEnsemble {
        let n = min(rows.count, targets.count)
        guard n > 0, let width = rows.first?.count, width > 0 else {
            return TreeEnsemble(base: targets.isEmpty ? 0 : targets.reduce(0, +) / Double(targets.count), trees: [])
        }

        // Faixas de cada dado (quantis).
        var cuts: [[Double]] = []
        var binned = [[UInt8]](repeating: [UInt8](repeating: 0, count: n), count: width)
        for feature in 0..<width {
            let values = (0..<n).map { rows[$0][feature] }
            let unique = Array(Set(values)).sorted()
            var featureCuts: [Double] = []
            if unique.count > 1 {
                if unique.count <= parameters.bins {
                    // Corte no meio entre valores vizinhos.
                    for index in 0..<(unique.count - 1) { featureCuts.append((unique[index] + unique[index + 1]) / 2) }
                } else {
                    let sorted = values.sorted()
                    for b in 1..<parameters.bins {
                        let cut = sorted[min(n - 1, b * n / parameters.bins)]
                        if featureCuts.last.map({ cut > $0 }) ?? true { featureCuts.append(cut) }
                    }
                    if featureCuts.last == unique.last { featureCuts.removeLast() }
                }
            }
            cuts.append(featureCuts)
            for row in 0..<n {
                let value = values[row]
                var bin = 0
                while bin < featureCuts.count && value > featureCuts[bin] { bin += 1 }
                binned[feature][row] = UInt8(min(bin, 255))
            }
        }

        let base = targets.prefix(n).reduce(0, +) / Double(n)
        var prediction = [Double](repeating: base, count: n)
        var residual = [Double](repeating: 0, count: n)
        var generator = SplitMix64(seed: seed)
        var trees: [[Node]] = []
        let sampleSize = max(parameters.minLeaf * 2, Int(Double(n) * Stats.clamp(parameters.subsample, 0.1, 1)))

        for _ in 0..<parameters.rounds {
            for index in 0..<n { residual[index] = targets[index] - prediction[index] }
            let sample: [Int] = sampleSize >= n ? Array(0..<n) : Array((0..<n).shuffled(using: &generator).prefix(sampleSize))
            var nodes: [Node] = []
            _ = grow(sample, depth: 0, nodes: &nodes, binned: binned, cuts: cuts, residual: residual, parameters: parameters)
            guard !nodes.isEmpty else { break }
            for index in 0..<n { prediction[index] += evaluate(nodes, rows[index]) }
            trees.append(nodes)
        }
        return TreeEnsemble(base: base, trees: trees)
    }

    /// Cresce um nó e devolve o índice dele.
    private static func grow(_ indices: [Int], depth: Int, nodes: inout [Node], binned: [[UInt8]], cuts: [[Double]], residual: [Double], parameters: Parameters) -> Int {
        let count = Double(indices.count)
        let sum = indices.reduce(0.0) { $0 + residual[$1] }
        let leafValue = parameters.learningRate * sum / (count + parameters.l2)
        let position = nodes.count
        nodes.append(Node(feature: -1, threshold: 0, left: -1, right: -1, value: leafValue))
        guard depth < parameters.depth, indices.count >= parameters.minLeaf * 2 else { return position }

        let parentScore = sum * sum / (count + parameters.l2)
        var bestGain = 1e-9
        var bestFeature = -1
        var bestBin = 0
        for feature in 0..<cuts.count {
            let featureCuts = cuts[feature]
            guard !featureCuts.isEmpty else { continue }
            let binCount = featureCuts.count + 1
            var sums = [Double](repeating: 0, count: binCount)
            var counts = [Int](repeating: 0, count: binCount)
            let column = binned[feature]
            for index in indices {
                let bin = Int(column[index])
                sums[bin] += residual[index]
                counts[bin] += 1
            }
            var leftSum = 0.0
            var leftCount = 0
            for bin in 0..<(binCount - 1) {
                leftSum += sums[bin]
                leftCount += counts[bin]
                let rightCount = indices.count - leftCount
                guard leftCount >= parameters.minLeaf, rightCount >= parameters.minLeaf else { continue }
                let rightSum = sum - leftSum
                let gain = leftSum * leftSum / (Double(leftCount) + parameters.l2)
                    + rightSum * rightSum / (Double(rightCount) + parameters.l2)
                    - parentScore
                if gain > bestGain {
                    bestGain = gain
                    bestFeature = feature
                    bestBin = bin
                }
            }
        }
        guard bestFeature >= 0 else { return position }

        let column = binned[bestFeature]
        let left = indices.filter { Int(column[$0]) <= bestBin }
        let right = indices.filter { Int(column[$0]) > bestBin }
        let leftIndex = grow(left, depth: depth + 1, nodes: &nodes, binned: binned, cuts: cuts, residual: residual, parameters: parameters)
        let rightIndex = grow(right, depth: depth + 1, nodes: &nodes, binned: binned, cuts: cuts, residual: residual, parameters: parameters)
        nodes[position] = Node(feature: bestFeature, threshold: cuts[bestFeature][bestBin], left: leftIndex, right: rightIndex, value: leafValue)
        return position
    }
}
