import Foundation

/// O relatório de um evento: quanto cada fotógrafo fez, quanto foi aproveitado
/// e como ele fotografa em relação aos outros.
public struct EventReport: Equatable, Sendable {
    public struct ReasonCount: Equatable, Sendable, Identifiable {
        public var reason: CullReason
        public var count: Int

        public var id: String { reason.rawValue }
    }

    /// Um costume de quem fotografou, comparado com os outros do evento.
    public struct Habit: Equatable, Sendable, Identifiable {
        public enum Kind: String, CaseIterable, Sendable {
            /// Rostos de perto.
            case closeUps
            /// Ninguém de frente: o ambiente, os detalhes, as mãos.
            case scenes
            /// Três rostos ou mais.
            case groups
            /// Fotos em pé.
            case portrait
            /// Perde fotos por foco.
            case focus
            /// Perde fotos por olhos fechados ou careta.
            case expressions
            /// Perde fotos por luz.
            case light
            /// Muitas fotos quase iguais.
            case repeats
        }

        public var kind: Kind
        /// Parte das fotos dele, e das fotos dos outros, de 0 a 1.
        public var share: Double
        public var others: Double

        public var id: Kind { kind }
        /// Quanto ele se destaca dos outros.
        var strength: Double { (share - others) / max(0.05, others) * (share - others) }
    }

    public struct Photographer: Equatable, Sendable, Identifiable {
        public var camera: CameraIdentity
        public var photos = 0
        public var kept = 0
        public var highlights = 0
        /// Editadas por você no Lightroom.
        public var edited = 0
        public var first: Date?
        public var last: Date?
        /// Quanto tempo fotografou, sem as pausas longas, em segundos.
        public var activeSeconds = 0.0
        /// Por que as rejeitadas saíram, do motivo mais comum para o menos.
        public var reasons: [ReasonCount] = []
        public var habits: [Habit] = []
        /// As melhores fotos dele, de momentos diferentes.
        public var best: [String] = []

        public init(camera: CameraIdentity) { self.camera = camera }

        public var id: String { camera.primaryKey ?? "?" }
        public var rejected: Int { photos - kept }
        /// Parte das fotos que ficou, de 0 a 1.
        public var usage: Double { photos == 0 ? 0 : Double(kept) / Double(photos) }
        /// Fotos por minuto, enquanto fotografava.
        public var pace: Double? { activeSeconds >= 60 && photos > 1 ? Double(photos) / (activeSeconds / 60) : nil }
    }

    /// Do que teve mais fotos aproveitadas para o que teve menos.
    public var photographers: [Photographer] = []
    public var photos = 0
    public var kept = 0
    public var highlights = 0
    public var edited = 0
    /// As que você revisou uma a uma, e em quantas concordou com o app.
    public var reviewed = 0
    public var agreed = 0
    public var reasons: [ReasonCount] = []
    public var first: Date?
    public var last: Date?

    public var rejected: Int { photos - kept }
    public var usage: Double { photos == 0 ? 0 : Double(kept) / Double(photos) }

    /// Menos fotos que isto não mostram um costume.
    static let minimumPhotos = 30

    /// - Parameters:
    ///   - edited: as fotos que você editou no Lightroom.
    ///   - bestCount: quantas das melhores de cada um.
    public init(_ session: [SessionPhoto], edited: Set<String> = [], bestCount: Int = 5) {
        let decided = session.filter(\.isDecided)
        var groups: [String: [SessionPhoto]] = [:]
        var cameras: [String: CameraIdentity] = [:]
        for photo in decided {
            guard let camera = photo.analysis?.camera else { continue }
            let key = camera.primaryKey ?? "?"
            groups[key, default: []].append(photo)
            if cameras[key] == nil { cameras[key] = camera }
        }
        let shares = groups.mapValues(Shares.init), everyone = Shares(decided)

        photographers = groups.map { key, photos in
            var person = Photographer(camera: cameras[key] ?? CameraIdentity(model: nil))
            person.photos = photos.count
            person.kept = photos.reduce(0) { $0 + ($1.verdict == .keep ? 1 : 0) }
            person.highlights = photos.reduce(0) { $0 + ($1.isHighlight ? 1 : 0) }
            person.edited = photos.reduce(0) { $0 + (edited.contains($1.id) ? 1 : 0) }
            let times = photos.compactMap(\.takenAt).sorted()
            person.first = times.first
            person.last = times.last
            person.activeSeconds = zip(times, times.dropFirst()).reduce(0) { sum, pair in
                let gap = pair.1.timeIntervalSince(pair.0)
                return sum + (gap <= 300 ? gap : 0)
            }
            person.reasons = Self.reasons(photos)
            person.best = EventPicks.choose(bestCount, from: photos).ids
            if groups.count > 1, photos.count >= Self.minimumPhotos, everyone.count - photos.count >= Self.minimumPhotos, let mine = shares[key] {
                person.habits = mine.habits(comparedTo: everyone.subtracting(mine))
            }
            return person
        }.sorted { ($1.kept, $1.photos, $0.id) < ($0.kept, $0.photos, $1.id) }

        photos = decided.count
        kept = decided.reduce(0) { $0 + ($1.verdict == .keep ? 1 : 0) }
        highlights = decided.reduce(0) { $0 + ($1.isHighlight ? 1 : 0) }
        self.edited = decided.reduce(0) { $0 + (edited.contains($1.id) ? 1 : 0) }
        for photo in decided where photo.isReviewedByHand {
            guard let own = photo.decision?.verdict else { continue }
            reviewed += 1
            if own == photo.override { agreed += 1 }
        }
        reasons = Self.reasons(decided)
        first = decided.compactMap(\.takenAt).min()
        last = decided.compactMap(\.takenAt).max()
    }

    /// Os motivos das que saíram. Uma foto rejeitada só por você não tem motivo do app.
    private static func reasons(_ photos: [SessionPhoto]) -> [ReasonCount] {
        var counts: [CullReason: Int] = [:]
        for photo in photos where photo.verdict == .reject { for reason in photo.decision?.rejectReasons ?? [] { counts[reason, default: 0] += 1 } }
        return counts.map { ReasonCount(reason: $0.key, count: $0.value) }.sorted { ($1.count, $0.reason.rawValue) < ($0.count, $1.reason.rawValue) }
    }

    /// Quantas fotos de cada tipo.
    private struct Shares {
        var count = 0
        var totals: [Habit.Kind: Int] = [:]

        init(_ photos: [SessionPhoto]) {
            count = photos.count
            for photo in photos {
                guard let analysis = photo.analysis else { continue }
                func add(_ kind: Habit.Kind) { totals[kind, default: 0] += 1 }
                let faces = analysis.prominentFaces()
                if let largest = analysis.largestFace, largest.bounds.width >= 0.16 { add(.closeUps) }
                if faces.isEmpty { add(.scenes) }
                if faces.count >= 3 { add(.groups) }
                if let orientation = analysis.orientation, (5...8).contains(orientation) { add(.portrait) }
                // Só o que fez perder a foto.
                guard photo.verdict == .reject else { continue }
                let reasons = Set(photo.decision?.rejectReasons ?? [])
                if !reasons.isDisjoint(with: [.blurry, .missedFocus]) { add(.focus) }
                if !reasons.isDisjoint(with: [.eyesClosed, .badExpression]) { add(.expressions) }
                if !reasons.isDisjoint(with: [.overexposed, .underexposed]) { add(.light) }
                if reasons.contains(.duplicate) { add(.repeats) }
            }
        }

        func subtracting(_ other: Shares) -> Shares {
            var result = self
            result.count -= other.count
            for (kind, total) in other.totals { result.totals[kind, default: 0] -= total }
            return result
        }

        private func share(_ kind: Habit.Kind) -> Double { count == 0 ? 0 : Double(totals[kind] ?? 0) / Double(count) }

        /// Os três costumes em que ele mais se destaca.
        func habits(comparedTo others: Shares) -> [Habit] {
            Habit.Kind.allCases.compactMap { kind -> Habit? in
                let habit = Habit(kind: kind, share: share(kind), others: others.share(kind))
                guard habit.share - habit.others >= 0.06, habit.share >= habit.others * 1.35 else { return nil }
                return habit
            }.sorted { ($1.strength, $0.kind.rawValue) < ($0.strength, $1.kind.rawValue) }.prefix(3).map { $0 }
        }
    }
}

/// O que cada fotógrafo fez em vários eventos, pelas contagens guardadas (não
/// precisa abrir as fotos).
public struct PhotographerTotal: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var cameras: [CameraIdentity]
    public var events: Int
    public var photos: Int
    public var kept: Int
    public var highlights: Int

    public var usage: Double { photos == 0 ? 0 : Double(kept) / Double(photos) }

    /// Junta os eventos pelo nome que você deu a quem fotografou (ou pela câmera, se não deu).
    /// - Parameter name: o nome de quem fotografou com esta câmera num evento.
    public static func sum(_ sessions: [ImportSession], name: (CameraIdentity, ImportSession) -> String) -> [PhotographerTotal] {
        var totals: [String: PhotographerTotal] = [:]
        for session in sessions {
            var seen = Set<String>()
            for camera in session.summary.cameras {
                guard let kept = camera.kept else { continue }
                let name = name(camera.identity, session)
                let key = name.lowercased()
                var total = totals[key] ?? PhotographerTotal(id: key, name: name, cameras: [], events: 0, photos: 0, kept: 0, highlights: 0)
                if seen.insert(key).inserted { total.events += 1 }
                if !total.cameras.contains(camera.identity) { total.cameras.append(camera.identity) }
                total.photos += camera.count
                total.kept += kept
                total.highlights += camera.highlights ?? 0
                totals[key] = total
            }
        }
        return totals.values.sorted { ($1.kept, $1.photos, $0.name) < ($0.kept, $0.photos, $1.name) }
    }
}
