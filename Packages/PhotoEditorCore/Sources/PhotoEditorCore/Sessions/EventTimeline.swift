import Foundation

/// O eixo da linha do tempo: a hora vira uma posição, de 0 a 1. As pausas
/// longas encolhem, para um intervalo sem fotos não ocupar metade da tela.
public struct TimelineAxis: Equatable, Sendable {
    /// Uma hora escrita embaixo da linha do tempo.
    public struct Mark: Equatable, Sendable, Identifiable {
        public var date: Date
        public var position: Double
        /// A primeira marca de um dia novo.
        public var startsDay: Bool

        public var id: Date { date }
    }

    private struct Stretch: Equatable, Sendable {
        /// Em segundos.
        var start: Double, end: Double
        /// Posições.
        var from: Double, to: Double
        var isPause: Bool
    }

    private let stretches: [Stretch]
    /// Quanto do eixo vale um segundo com fotos.
    private let scale: Double

    /// - Parameter dates: em ordem. nil = as fotos são todas do mesmo instante.
    public init?(_ dates: [Date]) {
        let times = dates.map(\.timeIntervalSinceReferenceDate)
        guard let first = times.first, let last = times.last, last > first else { return nil }
        let pause = Self.pause(in: times)

        var pieces: [(start: Double, end: Double, length: Double, isPause: Bool)] = []
        for (time, next) in zip(times, times.dropFirst()) where next > time {
            let gap = next - time
            if gap > pause {
                pieces.append((time, next, pause, true))
            } else if let previous = pieces.last, !previous.isPause {
                pieces[pieces.count - 1] = (previous.start, next, previous.length + gap, false)
            } else {
                pieces.append((time, next, gap, false))
            }
        }
        let total = pieces.reduce(0) { $0 + $1.length }
        var position = 0.0
        stretches = pieces.map { piece in
            let from = position
            position += piece.length / total
            return Stretch(start: piece.start, end: piece.end, from: from, to: position, isPause: piece.isPause)
        }
        scale = 1 / total
    }

    /// Um intervalo maior que este aparece com este tamanho (3% do tempo com fotos).
    private static func pause(in times: [Double]) -> Double {
        let active = zip(times, times.dropFirst()).reduce(0.0) { $0 + min(600, $1.1 - $1.0) }
        return min(1200, max(30, active * 0.03))
    }

    public var start: Date { Date(timeIntervalSinceReferenceDate: stretches[0].start) }
    public var end: Date { Date(timeIntervalSinceReferenceDate: stretches[stretches.count - 1].end) }

    /// Onde ficam no eixo as pausas que encolheram bastante (as que quase não
    /// mudaram de tamanho não precisam de aviso).
    public var pauses: [Double] {
        stretches.filter { $0.isPause && ($0.end - $0.start) * scale >= 3 * ($0.to - $0.from) }.map { ($0.from + $0.to) / 2 }
    }

    public func position(of date: Date) -> Double {
        let time = date.timeIntervalSinceReferenceDate
        let stretch = stretches[index { $0.end < time }]
        let part = (time - stretch.start) / (stretch.end - stretch.start)
        return stretch.from + (stretch.to - stretch.from) * min(1, max(0, part))
    }

    public func date(at position: Double) -> Date {
        let stretch = stretches[index { $0.to < position }]
        let part = (position - stretch.from) / (stretch.to - stretch.from)
        return Date(timeIntervalSinceReferenceDate: stretch.start + (stretch.end - stretch.start) * min(1, max(0, part)))
    }

    /// O primeiro trecho que não está antes (ou o último de todos).
    private func index(where isBefore: (Stretch) -> Bool) -> Int {
        var low = 0, high = stretches.count - 1
        while low < high {
            let middle = (low + high) / 2
            if isBefore(stretches[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private static let steps: [Double] = [60, 120, 300, 600, 900, 1800, 3600, 7200, 10_800, 21_600, 43_200, 86_400]

    /// As horas para escrever embaixo, redondas e sem se encostar.
    /// - Parameter spacing: a menor distância entre duas, em posições.
    public func marks(spacing: Double, calendar: Calendar = .current) -> [Mark] {
        let step = Self.steps.first { $0 * scale >= spacing } ?? 86_400
        var marks: [Mark] = []
        var day: Date?
        for stretch in stretches where !stretch.isPause {
            let midnight = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: stretch.start)).timeIntervalSinceReferenceDate
            var time = midnight + ((stretch.start - midnight) / step).rounded(.up) * step
            while time <= stretch.end {
                let date = Date(timeIntervalSinceReferenceDate: time), position = position(of: date)
                time += step
                if let last = marks.last, position - last.position < spacing { continue }
                let today = calendar.startOfDay(for: date)
                marks.append(Mark(date: date, position: position, startsDay: day.map { $0 != today } ?? false))
                day = today
            }
        }
        return marks
    }
}

/// Um pedaço da linha do tempo: quantas fotos ele tem e o que foi feito delas.
public struct TimelineBar: Equatable, Sendable {
    public var kept = 0
    public var rejected = 0
    /// Das duas, as que você já revisou.
    public var reviewed = 0
    /// As que o filtro da grade mostra.
    public var shown = 0

    public init(kept: Int = 0, rejected: Int = 0, reviewed: Int = 0, shown: Int = 0) {
        self.kept = kept
        self.rejected = rejected
        self.reviewed = reviewed
        self.shown = shown
    }

    public var total: Int { kept + rejected }
    /// Quanto já foi revisado, de 0 a 1.
    public var reviewedPart: Double { total == 0 ? 0 : Double(reviewed) / Double(total) }
}

/// A linha do tempo de um evento: cada foto no seu lugar do dia, com a hora de
/// todas as câmeras acertada.
public struct EventTimeline: Equatable, Sendable {
    public struct Photo: Equatable, Sendable, Identifiable {
        public var id: String
        public var date: Date
        public var position: Double
        /// A câmera, em `cameras`.
        public var camera: Int
        public var isKept: Bool
        public var isReviewed: Bool
        /// Está entre as que o filtro da grade mostra.
        public var isShown: Bool
    }

    public let axis: TimelineAxis
    /// Todas as fotos com hora, na ordem.
    public let photos: [Photo]
    /// As câmeras (as chaves de `CameraIdentity`), da que tem mais fotos para a que tem menos.
    public let cameras: [String]
    /// As da grade, na ordem dela.
    private let shown: [Int]

    /// - Parameter isShown: a foto passa no filtro da grade?
    public init?(_ session: [SessionPhoto], isShown: (SessionPhoto) -> Bool = { _ in true }) {
        let dated = session.filter { $0.takenAt != nil }
        guard let axis = TimelineAxis(dated.compactMap(\.takenAt)) else { return nil }

        // Cada câmera pelo que está escrito nas fotos: montar a chave de cada
        // uma das milhares de fotos pesaria à toa.
        struct Body: Hashable { var model, serial, owner: String? }
        var keys: [Body: String] = [:]
        var counts: [String: Int] = [:]
        let owners = dated.map { photo -> String in
            let body = Body(model: photo.analysis?.cameraModel, serial: photo.analysis?.cameraSerial, owner: photo.analysis?.cameraOwner)
            let key = keys[body] ?? CameraIdentity(model: body.model, serial: body.serial, owner: body.owner).primaryKey ?? "?"
            keys[body] = key
            counts[key, default: 0] += 1
            return key
        }
        let cameras = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        let lanes = Dictionary(uniqueKeysWithValues: cameras.enumerated().map { ($1, $0) })

        var photos: [Photo] = [], shown: [Int] = []
        photos.reserveCapacity(dated.count)
        for (photo, key) in zip(dated, owners) {
            guard let date = photo.takenAt else { continue }
            let isShown = isShown(photo)
            if isShown { shown.append(photos.count) }
            photos.append(Photo(
                id: photo.id,
                date: date,
                position: axis.position(of: date),
                camera: lanes[key] ?? 0,
                isKept: photo.verdict == .keep,
                isReviewed: photo.override != nil,
                isShown: isShown
            ))
        }
        self.axis = axis
        self.photos = photos
        self.cameras = cameras
        self.shown = shown
    }

    /// Quantas fotos da grade têm lugar aqui.
    public var shownCount: Int { shown.count }

    // MARK: - Barras

    /// As fotos divididas em pedaços do mesmo tamanho.
    /// - Parameter camera: só as de uma câmera (nil = todas).
    public func bars(_ count: Int, camera: Int? = nil) -> [TimelineBar] {
        var bars = [TimelineBar](repeating: TimelineBar(), count: max(1, count))
        for photo in photos where camera == nil || photo.camera == camera {
            let index = min(bars.count - 1, Int(photo.position * Double(bars.count)))
            if photo.isKept { bars[index].kept += 1 } else { bars[index].rejected += 1 }
            if photo.isReviewed { bars[index].reviewed += 1 }
            if photo.isShown { bars[index].shown += 1 }
        }
        return bars
    }

    /// Quantas fotos tem uma barra cheia. As poucas que passam disto (uma
    /// rajada enorme) também ficam cheias, para não achatar o resto do dia.
    public static func peak(_ bars: [TimelineBar]) -> Int {
        let totals = bars.map(\.total).filter { $0 > 0 }.sorted()
        guard let last = totals.last else { return 0 }
        return max(totals[Int(Double(totals.count - 1) * 0.95)], last / 3)
    }

    /// A altura de uma barra, de 0 a 1. Os momentos com poucas fotos também
    /// aparecem, sem os picos esconderem o resto.
    public static func height(_ total: Int, peak: Int) -> Double {
        guard total > 0, peak > 0 else { return 0 }
        return max(0.1, pow(Double(min(total, peak)) / Double(peak), 0.6))
    }

    // MARK: - Grade

    /// A posição de um lugar da grade, contado em fotos (12,5 = entre a 13ª e a 14ª).
    public func position(ofShown index: Double) -> Double {
        guard let last = shown.indices.last else { return 0 }
        let index = min(Double(last), max(0, index))
        let low = Int(index), high = min(last, low + 1)
        let from = photos[shown[low]].position, to = photos[shown[high]].position
        return from + (to - from) * (index - Double(low))
    }

    /// O contrário: que lugar da grade é esta posição.
    public func shownIndex(at position: Double) -> Double {
        guard let last = shown.indices.last else { return 0 }
        let next = firstShown(from: position)
        guard next <= last else { return Double(last) }
        guard next > 0 else { return 0 }
        let from = photos[shown[next - 1]].position, to = photos[shown[next]].position
        return Double(next - 1) + (to > from ? min(1, max(0, (position - from) / (to - from))) : 1)
    }

    /// A foto da grade mais perto desta posição.
    public func photo(at position: Double) -> Photo? {
        let next = firstShown(from: position)
        let near = [next - 1, next].filter(shown.indices.contains).map { photos[shown[$0]] }
        return near.min { abs($0.position - position) < abs($1.position - position) }
    }

    /// O lugar de uma foto da grade (nil = o filtro não mostra, ou ela não tem hora).
    public func shownIndex(of id: String) -> Int? { shown.firstIndex { photos[$0].id == id } }

    /// A primeira da grade que não está antes da posição.
    private func firstShown(from position: Double) -> Int {
        var low = 0, high = shown.count
        while low < high {
            let middle = (low + high) / 2
            if photos[shown[middle]].position < position { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

/// Onde cada foto fica na rolagem da grade: todas as linhas têm a mesma altura.
public struct GridScale: Equatable, Sendable {
    /// Onde começa a primeira linha.
    public var top: Double
    /// Altura de uma linha, com o espaço até a próxima.
    public var row: Double
    public var columns: Int
    /// Quantas fotos a grade tem.
    public var count: Int

    public init(top: Double, row: Double, columns: Int, count: Int) {
        self.top = top
        self.row = max(1, row)
        self.columns = max(1, columns)
        self.count = count
    }

    /// As fotos à vista, da primeira linha à última, com a parte de cada linha
    /// que já saiu (assim a lente anda junto com a rolagem, sem pulos).
    public func visible(from offset: Double, height: Double) -> ClosedRange<Double> {
        let end = Double(count)
        func place(_ y: Double) -> Double { min(end, max(0, (y - top) / row * Double(columns))) }
        let first = place(offset)
        return first...max(first, place(offset + height))
    }

    /// Quanto rolar para este lugar da grade ficar no meio da janela.
    public func offset(centering index: Double, height: Double, content: Double) -> Double {
        let middle = top + (index / Double(columns)) * row
        return min(max(0, content - height), max(0, middle - height / 2))
    }

    /// Em que altura da janela a foto está, de 0 (em cima) a 1 (embaixo).
    /// nil = não está à vista.
    public func part(of photo: Int, from offset: Double, height: Double) -> Double? {
        let part = (middle(of: photo) - offset) / max(1, height)
        return (0...1).contains(part) ? part : nil
    }

    /// Quanto rolar para a foto ficar nesta altura da janela.
    public func offset(placing photo: Int, at part: Double, height: Double, content: Double) -> Double {
        min(max(0, content - height), max(0, middle(of: photo) - height * part))
    }

    private func middle(of photo: Int) -> Double { top + (Double(photo / columns) + 0.5) * row }

    /// A grade parou onde foi pedido, com a folga de um pedaço de linha.
    public func isClose(_ offset: Double, to wanted: Double) -> Bool { abs(offset - wanted) < row / 4 }
}
