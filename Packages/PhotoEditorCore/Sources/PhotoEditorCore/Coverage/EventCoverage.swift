import Foundation

/// O que o evento já tem, o que falta e o que pedir ao fotógrafo. Feito com o
/// que há até agora: dá para ver no meio do evento.
public struct EventCoverage: Equatable, Sendable {
    public struct Part: Equatable, Sendable, Identifiable {
        public enum State: Sendable {
            case ok
            /// Há, mas menos que o preciso.
            case few
            /// Só há fotos com problema.
            case onlyBad
            case missing
        }

        public var category: PhotoCategory
        /// Na prévia.
        public var chosen: Int
        /// Sem problema nenhum, na prévia ou fora dela.
        public var good: Int
        public var total: Int
        public var minimum: Int

        public var id: PhotoCategory { category }

        public var state: State {
            if minimum == 0 || good >= minimum { return .ok }
            if total == 0 { return .missing }
            return good == 0 ? .onlyBad : .few
        }
    }

    /// Um recado para quem está fotografando.
    public enum Tip: Equatable, Hashable, Sendable {
        /// Todas as fotos de quem fala (ou quase) saíram sem foco.
        case speakerOutOfFocus
        case speakerOtherAngle
        case speakerSmiling
        case missing(PhotoCategory)
        case onlyBad(PhotoCategory)
        case few(PhotoCategory, Int)
        /// O movimento borrou: a velocidade (em 1/x) está baixa.
        case fasterShutter(camera: String?, now: Int, wanted: Int)
        /// ISO alto, e dá para baixar deixando a velocidade menor.
        case lowerISOWithShutter(camera: String?, iso: Int, now: Int, wanted: Int)
        /// ISO alto, e dá para baixar abrindo o diafragma.
        case lowerISOWithAperture(camera: String?, iso: Int, aperture: Double)
        case highISO(camera: String?, iso: Int)
        case missesFocus(camera: String?)
        case tooDark(camera: String?)
        case tooBright(camera: String?)
    }

    public var parts: [Part] = []
    public var tips: [Tip] = []
    /// Pessoas diferentes que apareceram com o microfone.
    public var speakers = 0

    public init() {}

    public var isComplete: Bool { parts.allSatisfy { $0.state == .ok } }
    public var missing: [Part] { parts.filter { $0.state != .ok } }

    public init(_ session: ImportSession) { self.init(session, map: session.map) }

    public init(_ session: ImportSession, map: EventMap) {
        let photos = session.photos.filter { $0.analysis != nil && $0.isDecided }
        speakers = map.speakers.filter { !$0.photos.isEmpty }.count
        for need in map.kind.needs {
            var part = Part(category: need.category, chosen: 0, good: 0, total: 0, minimum: need.minimum)
            for photo in photos where map.isIn(need.category, photo.id) {
                part.total += 1
                if photo.verdict == .keep { part.chosen += 1 }
                if photo.isGood { part.good += 1 }
            }
            parts.append(part)
        }
        guard map.kind.hasBriefing, !photos.isEmpty else { return }
        tips = Self.speakerTips(photos, map: map) + contentTips + Self.technique(photos)
    }

    private var contentTips: [Tip] {
        let order: [Part.State: Int] = [.missing: 0, .onlyBad: 1, .few: 2]
        return missing.filter { $0.category != .opening }.sorted { order[$0.state]! < order[$1.state]! }.compactMap { part in
            switch part.state {
            case .missing: return .missing(part.category)
            case .onlyBad where part.category == .speaker: return nil
            case .onlyBad: return .onlyBad(part.category)
            case .few: return .few(part.category, part.good)
            case .ok: return nil
            }
        }
    }

    private static func speakerTips(_ photos: [SessionPhoto], map: EventMap) -> [Tip] {
        guard let main = map.speakers.first, main.photos.count >= 4 else { return [] }
        let ids = Set(main.photos), members = photos.filter { ids.contains($0.id) }, good = members.filter(\.isGood)
        guard !members.isEmpty else { return [] }
        if good.count * 5 < members.count, members.filter(\.missedFocus).count * 2 >= members.count { return [.speakerOutOfFocus] }
        let looks = good.compactMap(\.analysis).map(SpeakerLook.init)
        var tips: [Tip] = []
        let angles = Set(looks.map(\.angle)).subtracting([.unknown])
        if angles.count == 1 { tips.append(.speakerOtherAngle) }
        if !looks.isEmpty, !looks.contains(where: \.isSmiling) { tips.append(.speakerSmiling) }
        return tips
    }

    // MARK: - Técnica

    /// Com que velocidade (1/x) gente em movimento sai nítida.
    private static let safeShutter = 250

    /// Olha as últimas fotos de cada câmera: é o ajuste em uso agora.
    private static func technique(_ photos: [SessionPhoto]) -> [Tip] {
        let cameras = Dictionary(grouping: photos) { $0.analysis?.cameraBody ?? "" }
        let isOne = cameras.count == 1
        return cameras.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.flatMap { _, all -> [Tip] in
            let recent = Array(all.sorted { ($0.takenAt ?? .distantPast) < ($1.takenAt ?? .distantPast) }.suffix(200))
            guard recent.count >= 12 else { return [] }
            let name = isOne ? nil : recent.compactMap(\.analysis?.cameraModel).first.map(CameraNames.displayName)
            return tips(recent, camera: name)
        }
    }

    private static func tips(_ photos: [SessionPhoto], camera: String?) -> [Tip] {
        func share(_ isCounted: (SessionPhoto) -> Bool) -> Double { Double(photos.filter(isCounted).count) / Double(photos.count) }
        func middle(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
        func speed(_ photo: SessionPhoto) -> Double? { photo.analysis?.shutterSeconds.flatMap { $0 > 0 ? 1 / $0 : nil } }

        var tips: [Tip] = []
        let usual = middle(photos.compactMap(speed)).map { Int($0.rounded()) }
        // Borrada com velocidade baixa é movimento; com velocidade alta, é foco.
        let shaken = photos.filter { $0.missedFocus && (speed($0) ?? 1000) < Double(safeShutter) * 0.9 }
        let isShaken = Double(shaken.count) / Double(photos.count) >= 0.1
        if isShaken, let now = middle(shaken.compactMap(speed)) {
            tips.append(.fasterShutter(camera: camera, now: Int(now.rounded()), wanted: max(safeShutter, Int(now.rounded()) * 3 / 2)))
        } else if share(\.missedFocus) >= 0.2 {
            tips.append(.missesFocus(camera: camera))
        }
        if share({ $0.has(.underexposed) }) >= 0.12 { tips.append(.tooDark(camera: camera)) }
        if share({ $0.has(.overexposed) }) >= 0.12 { tips.append(.tooBright(camera: camera)) }
        if let iso = middle(photos.compactMap(\.analysis?.iso)), iso >= 6400 {
            let aperture = middle(photos.compactMap(\.analysis?.aperture))
            if !isShaken, let usual, usual >= safeShutter * 2 {
                tips.append(.lowerISOWithShutter(camera: camera, iso: Int(iso), now: usual, wanted: safeShutter))
            } else if let aperture, aperture >= 3.5 {
                tips.append(.lowerISOWithAperture(camera: camera, iso: Int(iso), aperture: aperture))
            } else {
                tips.append(.highISO(camera: camera, iso: Int(iso)))
            }
        }
        return tips
    }
}

extension SessionPhoto {
    /// Sem problemas, esteja ou não na prévia.
    var isGood: Bool {
        if override == .keep { return true }
        guard let decision else { return false }
        if decision.rejectReasons.contains(.notChosen) { return true }
        return decision.verdict == .keep && decision.neededFor == nil && !decision.isOnlyOfMoment
    }

    func has(_ reason: CullReason) -> Bool { decision?.allReasons.contains(reason) == true }
    var missedFocus: Bool { has(.blurry) || has(.missedFocus) }
}
