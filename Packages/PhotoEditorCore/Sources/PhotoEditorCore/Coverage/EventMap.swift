import Foundation

/// O que há em cada foto de um evento: de que partes ela é, e quem aparece
/// nela. Depende só da análise; manter ou tirar uma foto não muda nada aqui.
public struct EventMap: Equatable, Sendable {
    public var kind: EventKind
    /// As partes de cada foto; a primeira é onde ela aparece na tela.
    public var categories: [String: [PhotoCategory]]
    public var people: PeopleMap
    /// Quem falou no altar, de quem tem mais fotos para quem tem menos.
    public var speakers: [Speaker]

    /// Alguém que apareceu com o microfone.
    public struct Speaker: Equatable, Sendable {
        /// As fotos dessa pessoa falando, na ordem do evento.
        public var photos: [String]
    }

    public init(kind: EventKind, photos: [PhotoAnalysis]) {
        self.kind = kind
        let sorter = PhotoSorter(kind: kind, photos: photos)
        categories = Dictionary(photos.map { ($0.id, sorter.categories(of: $0)) }, uniquingKeysWith: { first, _ in first })
        people = PeopleMap(photos)
        speakers = Self.speakers(photos, categories: categories, people: people)
    }

    public func primary(_ id: String) -> PhotoCategory? { categories[id]?.first }

    public func isIn(_ category: PhotoCategory, _ id: String) -> Bool { categories[id]?.contains(category) == true }

    private static func speakers(_ photos: [PhotoAnalysis], categories: [String: [PhotoCategory]], people: PeopleMap) -> [Speaker] {
        let speaking = photos.filter { categories[$0.id]?.contains(.speaker) == true }
        guard !speaking.isEmpty else { return [] }
        var byPerson: [Int: [String]] = [:], unknown: [String] = []
        for photo in speaking {
            // Quem fala é o rosto maior.
            if let person = people.main[photo.id] { byPerson[person, default: []].append(photo.id) } else { unknown.append(photo.id) }
        }
        var found = byPerson.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { Speaker(photos: $0.value) }
        // Sem o rosto à vista (de costas, longe), a foto fica com quem tem mais.
        if found.isEmpty { found = [Speaker(photos: unknown)] } else { found[0].photos += unknown }
        return found
    }
}

/// Separa as fotos pelas partes do evento, pelo que o macOS reconheceu, pelas
/// pessoas, pela luz e pela hora. São regras simples: servem para achar o que
/// falta, e você ajusta o resto.
struct PhotoSorter {
    let kind: EventKind
    private let start: Date?
    /// Até quando é o começo do evento.
    private let openingEnd: Date?
    /// Quando a festa começou (nil = não deu para saber).
    private let partyStart: Date?

    init(kind: EventKind, photos: [PhotoAnalysis]) {
        self.kind = kind
        let dates = photos.compactMap(\.captureDate).sorted()
        start = dates.first
        if let first = dates.first, let last = dates.last {
            openingEnd = first.addingTimeInterval(min(600, max(60, last.timeIntervalSince(first) * 0.12)))
        } else {
            openingEnd = nil
        }
        partyStart = kind == .wedding ? Self.partyStart(photos) : nil
    }

    private typealias Term = SceneClassifier.Term
    private static func terms(_ prefixes: [String]) -> [SceneClassifier.Term] { prefixes.map { SceneClassifier.Term(prefix: $0, weight: 1, key: $0) } }

    private static let microphone = terms(["microphone", "podium", "lectern", "pulpit", "speech", "orator", "speaker"])
    private static let instruments = terms(["guitar", "drum", "piano", "violin", "cello", "bass", "saxophone", "trumpet", "trombone", "flute", "musical", "musician", "orchestra", "choir"])
    private static let singing = terms(["singer", "singing"])
    private static let crowd = terms(["crowd", "audience", "auditorium", "congregation"])
    private static let bridal = terms(["bride", "groom", "wedding", "veil"])
    private static let party = terms(["dancing", "dance", "party", "nightclub", "disco", "cocktail", "toast", "celebration"])
    private static let ceremony = terms(["ceremony", "church", "altar", "aisle", "chapel"])

    private static func strength(_ photo: PhotoAnalysis, _ terms: [SceneClassifier.Term]) -> Double {
        SceneClassifier.matches(photo.sceneLabels ?? [], terms).map(\.strength).max() ?? 0
    }

    /// As primeiras 20 fotos seguidas em que pelo menos um terço é de festa.
    private static func partyStart(_ photos: [PhotoAnalysis]) -> Date? {
        let timed = photos.filter { $0.captureDate != nil }.sorted { ($0.captureDate ?? .distantPast) < ($1.captureDate ?? .distantPast) }
        let marks = timed.map { strength($0, party) >= 0.3 ? 1 : 0 }
        let window = 20
        guard marks.count >= window * 2 else { return nil }
        var sum = marks[0..<window].reduce(0, +)
        for index in 0...(marks.count - window) {
            if index > 0 { sum += marks[index + window - 1] - marks[index - 1] }
            if sum * 3 >= window, marks[index] == 1 { return timed[index].captureDate }
        }
        return nil
    }

    func categories(of photo: PhotoAnalysis) -> [PhotoCategory] {
        let scene = SceneClassifier.assess(photo), prominent = photo.prominentFaces()
        let people = max(photo.faces.count, photo.peopleCount ?? 0), raised = photo.handsRaised ?? 0
        let face = photo.faces.map(\.bounds.width).max() ?? 0, focal = photo.focalLength ?? 50
        var found = Set<PhotoCategory>()

        if people == 0 { found.insert(.details) }
        if face < 0.06, people >= 8 || Self.strength(photo, Self.crowd) >= 0.3 || (people >= 4 && focal <= 28) { found.insert(.wide) }
        if face >= 0.18 || (face >= 0.12 && focal >= 100) { found.insert(.closeup) }

        switch kind {
        case .service, .special:
            let microphone = Self.strength(photo, Self.microphone), instrument = Self.strength(photo, Self.instruments), singing = Self.strength(photo, Self.singing)
            let isOnStage = scene.stage >= 0.45 || microphone >= 0.3, isWorking = scene.backstage >= 0.3
            if isWorking, people > 0 { found.insert(.volunteers) }
            if instrument >= 0.2 || singing >= 0.3, people > 0 { found.insert(.musicians) }
            if !isWorking, !found.contains(.musicians), (1...2).contains(people), isOnStage || microphone >= 0.15 { found.insert(.speaker) }
            if isOnStage { found.insert(.stage) }
            let eyesClosed = prominent.contains { ($0.eyeOpenness ?? 1) < 0.12 && !$0.isProfile }
            if raised >= 2 || (raised == 1 && !found.contains(.speaker)) || (eyesClosed && !isOnStage && !isWorking) { found.insert(.worship) }
            if people > 0, !isOnStage, !isWorking { found.insert(.people) }
            if let date = photo.captureDate, let openingEnd, date <= openingEnd { found.insert(.opening) }
        case .wedding:
            let isParty = Self.strength(photo, Self.party) >= 0.3 || partyStart.flatMap { start in photo.captureDate.map { $0 >= start } } == true
            let isPosed = Self.isPosed(photo.faces)
            if isPosed { found.insert(.group) }
            if Self.strength(photo, Self.bridal) >= 0.25, people > 0, people <= 3 { found.insert(.couple) }
            if isParty { found.insert(.party) } else if Self.strength(photo, Self.ceremony) >= 0.2 || partyStart != nil { found.insert(.ceremony) }
            if people > 0, !isPosed { found.insert(.people) }
        case .other:
            if Self.isPosed(photo.faces) { found.insert(.group) }
            if people > 0 { found.insert(.people) }
        }
        let ordered = Self.priority[kind, default: []].filter(found.contains)
        return ordered.isEmpty ? [people > 0 ? .people : .details] : ordered
    }

    /// Onde a foto aparece, quando serve para mais de uma parte.
    private static let priority: [EventKind: [PhotoCategory]] = [
        .service: [.opening, .volunteers, .musicians, .speaker, .worship, .wide, .closeup, .people, .stage, .details],
        .special: [.opening, .volunteers, .musicians, .speaker, .worship, .wide, .closeup, .people, .stage, .details],
        .wedding: [.group, .couple, .details, .wide, .party, .ceremony, .closeup, .people],
        .other: [.group, .wide, .closeup, .people, .details]
    ]

    /// Três ou mais rostos do mesmo tamanho, lado a lado, olhando para a câmera.
    static func isPosed(_ faces: [FaceInfo]) -> Bool {
        let seen = faces.filter { $0.bounds.width >= 0.025 }
        guard seen.count >= 3 else { return false }
        let facing = seen.filter { abs($0.yaw ?? 90) <= 22 }
        let widths = seen.map(\.bounds.width).sorted(), middle = widths[widths.count / 2]
        let alike = widths.filter { $0 >= middle * 0.6 && $0 <= middle * 1.7 }
        // Alguém bem maior que os outros é o assunto, e não uma pose.
        guard (widths.last ?? 0) <= middle * 2.5 else { return false }
        let heights = seen.map(\.bounds.midY)
        let spread = (heights.max() ?? 0) - (heights.min() ?? 0)
        return facing.count * 4 >= seen.count * 3 && alike.count * 4 >= seen.count * 3 && spread <= max(0.16, middle * 4)
    }
}
