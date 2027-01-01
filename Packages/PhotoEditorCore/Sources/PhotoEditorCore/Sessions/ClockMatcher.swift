import Foundation

/// Descobre quanto o relógio de uma câmera está diferente do de outra,
/// comparando as fotos: na diferença certa, as que foram tiradas ao mesmo
/// tempo mostram a mesma cena.
///
/// Cada par de fotos (uma de cada câmera) vota na diferença entre as horas
/// delas, com mais peso quanto mais parecidas elas são. A diferença certa
/// junta muitos pares parecidos; as erradas juntam pares quaisquer.
public enum ClockMatcher {
    /// Duas fotos do mesmo instante, uma de cada câmera.
    public struct Pair: Equatable, Sendable, Identifiable {
        public var reference: String
        public var other: String
        /// Diferença entre as imagens (menor = mais parecidas).
        public var distance: Double

        public init(reference: String, other: String, distance: Double) {
            self.reference = reference
            self.other = other
            self.distance = distance
        }

        public var id: String { reference + "|" + other }
    }

    public struct Suggestion: Equatable, Sendable {
        /// Quanto somar à hora da outra câmera, em segundos.
        public var offset: Double
        /// As fotos que mais mostram isso, de momentos diferentes.
        public var pairs: [Pair]

        public init(offset: Double, pairs: [Pair]) {
            self.offset = offset
            self.pairs = pairs
        }
    }

    /// Menos fotos que isto não provam nada.
    static let minimumPhotos = 8
    /// Quantas fotos de cada câmera entram na primeira busca.
    static let sample = 420
    /// Quanto a melhor diferença precisa se destacar do acaso, e da segunda
    /// colocada. Medido em eventos simulados: com fotos dos mesmos momentos dá
    /// de 31 para cima (e 0,4 a 0,95 de vantagem); com fotos de coisas
    /// diferentes, até 24 (e até 0,42).
    static func isSure(evidence: Double, lead: Double) -> Bool {
        // Uma cena de quase uma hora no mesmo palco diminui a vantagem.
        (evidence >= 20 && lead >= 0.45) || (evidence >= 45 && lead >= 0.2)
    }

    /// - Parameters:
    ///   - reference: as fotos da câmera com a hora certa.
    ///   - other: as da câmera para acertar (com a hora que está gravada nelas).
    /// - Returns: nil quando as fotos não dizem com segurança (nenhuma cena em comum, poucas fotos).
    public static func suggest(reference: [PhotoAnalysis], other: [PhotoAnalysis]) -> Suggestion? {
        let mine = Shots(reference), theirs = Shots(other)
        guard mine.count >= minimumPhotos, theirs.count >= minimumPhotos, mine.size == theirs.size, mine.revision == theirs.revision else { return nil }

        // Primeiro o evento inteiro, em passos de alguns segundos…
        let coarse = Votes(mine.spread(to: sample), theirs.spread(to: sample), step: 5, reach: 25, around: nil)
        guard let winner = coarse.best(), winner.evidence > 0 else { return nil }
        let second = max(0, coarse.best(awayFrom: winner.offset, by: 600)?.evidence ?? 0)
        guard isSure(evidence: winner.evidence, lead: 1 - second / winner.evidence) else { return nil }

        // …depois só perto da resposta, segundo a segundo, com todas as fotos.
        let fine = Votes(mine, theirs, step: 1, reach: 18, around: winner.offset - 60...winner.offset + 60)
        let offset = (fine.best()?.offset ?? winner.offset).rounded()
        return Suggestion(offset: offset, pairs: fine.pairs(near: offset, within: 10))
    }

    /// A foto tirada mais perto desta hora.
    /// - Parameter dates: em ordem.
    public static func nearest(to date: Date, in dates: [Date]) -> Int? {
        guard !dates.isEmpty else { return nil }
        var low = 0, high = dates.count
        while low < high {
            let middle = (low + high) / 2
            if dates[middle] < date { low = middle + 1 } else { high = middle }
        }
        let near = [low - 1, low].filter(dates.indices.contains)
        return near.min { abs(dates[$0].timeIntervalSince(date)) < abs(dates[$1].timeIntervalSince(date)) }
    }

    // MARK: - Fotos

    /// As fotos de uma câmera que dá para comparar, na ordem em que foram tiradas.
    private struct Shots {
        var ids: [String] = []
        var times: [Double] = []
        var prints: [Float] = []
        var size = 0
        var revision: Int?

        var count: Int { ids.count }

        init(_ photos: [PhotoAnalysis]) {
            // Todas com a mesma conta do macOS (a que mais aparece).
            func kind(_ photo: PhotoAnalysis) -> Int? {
                photo.featurePrint.flatMap { FeaturePrint.revision(stored: photo.printRevision, count: $0.count) ?? -$0.count }
            }
            let kinds = Dictionary(grouping: photos.compactMap(kind), by: { $0 }).mapValues(\.count)
            guard let main = kinds.max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key else { return }
            revision = main
            let usable = photos.filter { $0.captureDate != nil && !($0.featurePrint ?? []).isEmpty && kind($0) == main && !Moments.isAccidental($0) }
                .sorted { ($0.captureDate ?? .distantPast, $0.id) < ($1.captureDate ?? .distantPast, $1.id) }
            size = usable.first?.featurePrint?.count ?? 0
            for photo in usable {
                guard let print = photo.featurePrint, print.count == size, let date = photo.captureDate else { continue }
                ids.append(photo.id)
                times.append(date.timeIntervalSinceReferenceDate)
                prints += print
            }
        }

        private init(_ all: Shots, only indices: [Int]) {
            size = all.size
            revision = all.revision
            ids = indices.map { all.ids[$0] }
            times = indices.map { all.times[$0] }
            for index in indices { prints += all.prints[index * size..<(index + 1) * size] }
        }

        /// No máximo tantas fotos, espalhadas pelo evento (uma de cada rajada primeiro).
        func spread(to limit: Int) -> Shots {
            guard count > limit else { return self }
            var apart: [Int] = []
            for index in ids.indices where apart.last.map({ times[index] - times[$0] >= 2 }) ?? true { apart.append(index) }
            guard apart.count > limit else { return Shots(self, only: apart) }
            return Shots(self, only: (0..<limit).map { apart[$0 * apart.count / limit] })
        }
    }

    // MARK: - Votos

    private struct Votes {
        private let mine: Shots
        private let theirs: Shots
        private let step: Double
        /// Quantos segundos em volta contam juntos.
        private let reach: Double
        private let start: Double
        /// Soma do quanto os pares se parecem, e quantos são, em cada diferença.
        private var likeness: [Double] = []
        private var amount: [Double] = []
        private var mean = 0.0
        private var deviation = 1.0
        /// Os pares mais parecidos.
        private var close: [(offset: Double, value: Double, pair: Pair)] = []

        /// - Parameter range: só as diferenças daqui (nil = todas em que as câmeras fotografaram juntas).
        init(_ mine: Shots, _ theirs: Shots, step: Double, reach: Double, around range: ClosedRange<Double>?) {
            self.mine = mine
            self.theirs = theirs
            self.step = step
            self.reach = reach
            let earliest: Double = (mine.times.first ?? 0) - (theirs.times.last ?? 0)
            let latest: Double = (mine.times.last ?? 0) - (theirs.times.first ?? 0)
            let all = earliest...latest
            let range = range ?? all
            start = range.lowerBound
            // Relógios com anos de diferença: a conta é sobre o intervalo das fotos, que é curto.
            let slots = Int((range.upperBound - range.lowerBound) / step) + 1
            guard slots > 0, slots < 2_000_000 else { return }
            likeness = Array(repeating: 0, count: slots)
            amount = Array(repeating: 0, count: slots)

            let distances = Self.distances(mine, theirs, in: range)
            // Parecidas em relação ao normal de cada foto: umas se parecem com tudo.
            let rows = Self.spread(distances, count: mine.count, by: \.row), columns = Self.spread(distances, count: theirs.count, by: \.column)
            var total = 0.0, squares = 0.0
            var values: [Double] = []
            values.reserveCapacity(distances.count)
            for item in distances {
                let row = rows[item.row], column = columns[item.column]
                let score = ((row.mean - item.distance) / row.deviation + (column.mean - item.distance) / column.deviation) / 2
                let value = min(4, max(0, score - 0.5))
                values.append(value)
                total += value
                squares += value * value
            }
            guard !distances.isEmpty else { return }
            mean = total / Double(distances.count)
            deviation = max(1e-6, (squares / Double(distances.count) - mean * mean).squareRoot())
            for (item, value) in zip(distances, values) {
                let offset = mine.times[item.row] - theirs.times[item.column]
                let slot = min(slots - 1, max(0, Int(((offset - start) / step).rounded())))
                likeness[slot] += value
                amount[slot] += 1
                if value > 1.2 { close.append((offset, value, Pair(reference: mine.ids[item.row], other: theirs.ids[item.column], distance: item.distance))) }
            }
        }

        /// Poucos pares muito parecidos podem ser sorte: valem como se
        /// houvesse mais estes, comuns, junto com eles.
        private static let caution = 10.0

        /// A diferença com mais pares parecidos do que o acaso explicaria.
        func best(awayFrom other: Double? = nil, by distance: Double = 0) -> (offset: Double, evidence: Double)? {
            guard !likeness.isEmpty else { return nil }
            let width = max(1, Int(reach / step))
            var best: (offset: Double, evidence: Double)?
            for slot in likeness.indices {
                let offset = start + Double(slot) * step
                if let other, abs(offset - other) < distance { continue }
                var sum = 0.0, count = 0.0, weight = 0.0
                for shift in -width...width where likeness.indices.contains(slot + shift) {
                    // Quem está mais perto pesa mais.
                    let near = 1 - Double(abs(shift)) / Double(width + 1)
                    sum += near * likeness[slot + shift]
                    count += near * amount[slot + shift]
                    weight += near * near * amount[slot + shift]
                }
                guard count >= 3 else { continue }
                let evidence = (sum - mean * count) / (deviation * (weight + Self.caution).squareRoot())
                // Diferenças comuns ganham um empate: poucos minutos, ou horas
                // inteiras (fuso, horário de verão).
                let hours = abs(offset) / 3600
                let usual = abs(offset) < 600 || (hours < 13 && abs(hours - hours.rounded()) < 0.1)
                let value = evidence * (usual ? 1.05 : 1)
                if value > best?.evidence ?? -.infinity { best = (offset, value) }
            }
            return best
        }

        /// Os pares com esta diferença, dos mais parecidos para os menos, de momentos diferentes.
        func pairs(near offset: Double, within seconds: Double) -> [Pair] {
            let ranked = close.filter { abs($0.offset - offset) <= seconds }.sorted { ($1.value, $0.pair.id) < ($0.value, $1.pair.id) }
            let times = Dictionary(zip(mine.ids, mine.times), uniquingKeysWith: { first, _ in first })
            var chosen: [Pair] = [], used: [Double] = []
            for item in ranked {
                guard let time = times[item.pair.reference], !used.contains(where: { abs($0 - time) < 30 }) else { continue }
                used.append(time)
                chosen.append(item.pair)
                if chosen.count == 12 { break }
            }
            return chosen
        }

        // MARK: Contas

        private struct Item { var row, column: Int, distance: Double }

        /// A distância entre as fotos das duas câmeras cuja diferença de hora está no intervalo.
        private static func distances(_ mine: Shots, _ theirs: Shots, in range: ClosedRange<Double>) -> [Item] {
            let size = mine.size
            var items: [Item] = []
            mine.prints.withUnsafeBufferPointer { a in
                theirs.prints.withUnsafeBufferPointer { b in
                    for row in 0..<mine.count {
                        for column in 0..<theirs.count where range.contains(mine.times[row] - theirs.times[column]) {
                            var sum: Float = 0
                            let x = row * size, y = column * size
                            for index in 0..<size {
                                let difference = a[x + index] - b[y + index]
                                sum += difference * difference
                            }
                            items.append(Item(row: row, column: column, distance: Double(sum).squareRoot()))
                        }
                    }
                }
            }
            return items
        }

        /// O normal de cada foto: a distância média até as da outra câmera e quanto ela varia.
        private static func spread(_ items: [Item], count: Int, by key: KeyPath<Item, Int>) -> [(mean: Double, deviation: Double)] {
            var sums = [(count: Double, total: Double, squares: Double)](repeating: (0, 0, 0), count: count)
            for item in items {
                let index = item[keyPath: key]
                sums[index].count += 1
                sums[index].total += item.distance
                sums[index].squares += item.distance * item.distance
            }
            return sums.map { sum in
                guard sum.count > 1 else { return (sum.total, 1) }
                let mean = sum.total / sum.count
                return (mean, max(0.02, (sum.squares / sum.count - mean * mean).squareRoot()))
            }
        }
    }
}
