import Foundation

/// Monta a prévia de um evento: o que não pode faltar em cada parte e, depois,
/// as melhores das outras, espalhadas pelo evento. As boas que ficam de fora
/// continuam ali, a um clique.
public enum PreviewChooser {
    /// - Parameters:
    ///   - decisions: a seleção pela qualidade (foco, repetidas, o seu critério…).
    ///   - size: nil = ninguém fica de fora; só entram as que não podem faltar.
    ///   - fixed: as que já estão escolhidas (por você, ou já editadas).
    ///   - removed: as que você tirou.
    ///   - settled: as que já ficaram de fora numa prévia editada: fotos novas não trazem essas de volta.
    public static func apply(to decisions: inout [String: CullDecision], photos: [PhotoAnalysis], map: EventMap, size: PreviewSize?, fixed: Set<String> = [], removed: Set<String> = [], settled: Set<String> = []) {
        let pool = Pool(photos: photos, decisions: decisions, map: map, fixed: fixed, removed: removed)
        var chosen = fixed
        var rescued: [String: PhotoCategory] = [:]

        pool.takeSpeakers(&chosen, &rescued)
        for need in map.kind.needs where need.category != .speaker && need.minimum > 0 {
            let members = pool.photos.filter { map.isIn(need.category, $0.id) }
            let have = members.filter { chosen.contains($0.id) }.count
            let good = members.filter { pool.isGood($0.id) && !chosen.contains($0.id) }
            chosen.formUnion(pool.spread(good, need.minimum - have))
            // Nenhuma boa nesta parte: a melhor das outras vai assim mesmo.
            if have == 0, good.isEmpty, let best = pool.best(members) { rescued[best] = need.category }
        }
        if map.kind.needsEveryone { pool.takeEveryone(&chosen, &rescued) }

        if let size {
            for id in settled where !chosen.contains(id) && pool.isGood(id) { decisions[id]?.leaveOut() }
            let good = pool.photos.filter { pool.isGood($0.id) && !settled.contains($0.id) }
            let target = max(min(good.count, 24), Int((Double(good.count) * size.share).rounded(.up)))
            let left = good.filter { !chosen.contains($0.id) }
            chosen.formUnion(pool.spread(left, target - good.filter { chosen.contains($0.id) }.count))
            for photo in left where !chosen.contains(photo.id) { decisions[photo.id]?.leaveOut() }
        }
        for (id, category) in rescued { decisions[id]?.rescue(for: category) }
    }

    private struct Pool {
        /// Na ordem do evento, sem as que você tirou.
        let photos: [PhotoAnalysis]
        let byID: [String: PhotoAnalysis]
        let decisions: [String: CullDecision]
        let map: EventMap

        init(photos: [PhotoAnalysis], decisions: [String: CullDecision], map: EventMap, fixed: Set<String>, removed: Set<String>) {
            self.photos = photos.filter { decisions[$0.id] != nil && !removed.contains($0.id) }
                .sorted { ($0.captureDate ?? .distantFuture, $0.id) < ($1.captureDate ?? .distantFuture, $1.id) }
            byID = Dictionary(self.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.decisions = decisions
            self.map = map
        }

        func isGood(_ id: String) -> Bool { decisions[id]?.verdict == .keep }
        func score(_ id: String) -> Double { decisions[id]?.score ?? 0 }

        /// A melhor de cada pedaço do evento, até chegar à quantidade.
        func spread(_ candidates: [PhotoAnalysis], _ count: Int) -> [String] {
            guard count > 0 else { return [] }
            guard candidates.count > count else { return candidates.map(\.id) }
            return (0..<count).compactMap { part in
                let from = candidates.count * part / count, to = candidates.count * (part + 1) / count
                return candidates[from..<to].max { score($0.id) < score($1.id) }?.id
            }
        }

        /// A menos ruim (nunca um clique sem querer).
        func best(_ candidates: [PhotoAnalysis]) -> String? {
            CullingEngine.bestFirst(candidates.filter { !Moments.isAccidental($0) }.map(\.id), decisions: decisions, photos: byID).first
        }

        /// Todo mundo que falou tem foto, mesmo que ruim. Quem mais falou (o
        /// preletor) tem várias, de jeitos diferentes.
        func takeSpeakers(_ chosen: inout Set<String>, _ rescued: inout [String: PhotoCategory]) {
            guard let need = map.kind.needs.first(where: { $0.category == .speaker }) else { return }
            for (place, speaker) in map.speakers.enumerated() {
                let members = speaker.photos.compactMap { byID[$0] }, good = members.filter { isGood($0.id) }
                let wanted = place == 0 ? need.minimum : min(3, max(1, members.count / 8))
                let have = members.filter { chosen.contains($0.id) }.count
                chosen.formUnion(varied(good.filter { !chosen.contains($0.id) }, wanted - have))
                if have == 0, good.isEmpty, let best = best(members) { rescued[best] = .speaker }
            }
        }

        /// Uma foto de cada pessoa que apareceu no evento.
        func takeEveryone(_ chosen: inout Set<String>, _ rescued: inout [String: PhotoCategory]) {
            var photosOf: [Int: [PhotoAnalysis]] = [:]
            for photo in photos { for person in map.people.people[photo.id] ?? [] { photosOf[person, default: []].append(photo) } }
            var seen = Set(chosen.union(rescued.keys).flatMap { map.people.people[$0] ?? [] })
            // Quem tem menos fotos primeiro: a foto dele já traz os outros.
            for (person, members) in photosOf.sorted(by: { ($0.value.count, $0.key) < ($1.value.count, $1.key) }) where !seen.contains(person) {
                let good = members.filter { isGood($0.id) }
                if let pick = good.max(by: { score($0.id) < score($1.id) })?.id {
                    chosen.insert(pick)
                    seen.formUnion(map.people.people[pick] ?? [])
                } else if let pick = best(members) {
                    rescued[pick] = .people
                    seen.formUnion(map.people.people[pick] ?? [])
                }
            }
        }

        /// As melhores de cada jeito (sorrindo, de lado, de perto), em rodízio.
        private func varied(_ candidates: [PhotoAnalysis], _ count: Int) -> [String] {
            guard count > 0 else { return [] }
            var looks = Dictionary(grouping: candidates, by: SpeakerLook.init).values
                .map { $0.sorted { (score($1.id), $0.id) < (score($0.id), $1.id) } }
                .sorted { (score($1[0].id), $0[0].id) < (score($0[0].id), $1[0].id) }
            var picks: [String] = []
            while picks.count < count, !looks.isEmpty {
                for index in looks.indices where picks.count < count { picks.append(looks[index].removeFirst().id) }
                looks.removeAll(where: \.isEmpty)
            }
            return picks
        }
    }
}

/// Como quem fala aparece na foto.
struct SpeakerLook: Hashable {
    enum Angle: Hashable { case left, front, right, unknown }

    var angle: Angle
    var isSmiling: Bool
    var isClose: Bool

    init(_ photo: PhotoAnalysis) {
        let face = photo.faces.max { $0.bounds.width < $1.bounds.width }
        isSmiling = (face?.smile ?? 0) >= 0.5
        isClose = (face?.bounds.width ?? 0) >= 0.12
        switch face?.yaw {
        case let yaw? where yaw < -18: angle = .left
        case let yaw? where yaw > 18: angle = .right
        case .some: angle = .front
        case nil: angle = .unknown
        }
    }
}

extension CullDecision {
    /// Boa, mas não coube na prévia.
    mutating func leaveOut() {
        ruleVerdict = ruleVerdict ?? verdict
        verdict = .reject
        rejectReasons = [.notChosen]
        isHighlight = false
        isOnlyOfMoment = false
    }

    /// Tem problemas, mas o evento precisa dela.
    mutating func rescue(for category: PhotoCategory) {
        ruleVerdict = ruleVerdict ?? verdict
        verdict = .keep
        flags = rejectReasons.filter { $0 != .learned && $0 != .duplicate } + flags.filter { !rejectReasons.contains($0) }
        rejectReasons = []
        neededFor = category
    }
}

public extension EventProcessor {
    /// A seleção deste evento: pela qualidade e, se ele diz de que tipo é, pelo
    /// que não pode faltar. Só quem escolhe antes de editar tem fotos boas de fora.
    static func select(in session: ImportSession, settings: CullingSettings, output: OutputSettings, learned: SelectionModel?) -> [String: CullDecision] {
        let analyses = session.photos.analyses
        var decisions = select(analyses, settings: settings, output: output, learned: learned)
        guard settings.enabled else { return decisions }
        let choosesFirst = session.choosesFirst == true
        if choosesFirst {
            // As já editadas continuam escolhidas; só você tira uma delas.
            for photo in session.photos where photo.plan != nil && photo.decision?.verdict == .keep {
                if let old = photo.decision, let new = decisions[photo.id] { decisions[photo.id] = new.onTheSide(of: old) }
            }
        }
        guard choosesFirst || session.kind != nil else { return decisions }
        let fixed = session.photos.filter { $0.override == .keep || $0.highlight == true || (choosesFirst && $0.plan != nil && decisions[$0.id]?.verdict == .keep) }
        let removed = session.photos.filter { $0.override == .reject }
        // Chegaram mais fotos num evento que já foi editado: só as novas entram na conta.
        var settled: Set<String> = []
        if choosesFirst, session.photos.contains(where: { $0.plan != nil }), session.photos.contains(where: { $0.decision == nil && $0.analysis != nil }) {
            settled = Set(session.photos.filter { $0.decision != nil }.map(\.id))
        }
        PreviewChooser.apply(
            to: &decisions,
            photos: analyses,
            map: session.map(analyses),
            size: choosesFirst ? session.previewSize ?? session.eventKind.previewSize : nil,
            fixed: Set(fixed.map(\.id)),
            removed: Set(removed.map(\.id)),
            settled: settled
        )
        return decisions
    }
}

public extension ImportSession {
    /// O tipo do evento (os de antes da 1.2 não têm um).
    var eventKind: EventKind { kind ?? .service }

    /// De que parte do evento é cada foto, e quem aparece nela.
    var map: EventMap { map(photos.analyses) }

    internal func map(_ analyses: [PhotoAnalysis]) -> EventMap { EventMaps.shared.map(kind: eventKind, photos: analyses) }

    /// A melhor mantida de cada parte do evento, em rodízio, até esta quantidade.
    func essentials(_ count: Int, without removed: Set<String>) -> [String] {
        let map = map
        var parts: [[String]] = eventKind.needs.filter { $0.minimum > 0 }.map { need -> [String] in
            let members = photos.filter { $0.verdict == .keep && !removed.contains($0.id) && map.isIn(need.category, $0.id) }
            let best = members.sorted { one, other -> Bool in
                let a: Double = one.decision?.score ?? 0, b: Double = other.decision?.score ?? 0
                return a == b ? one.id < other.id : a > b
            }
            return best.map(\.id)
        }
        var picks: [String] = []
        while picks.count < count, parts.contains(where: { !$0.isEmpty }) {
            for index in parts.indices where picks.count < count {
                parts[index].removeAll(where: picks.contains)
                if !parts[index].isEmpty { picks.append(parts[index].removeFirst()) }
            }
        }
        return picks
    }

    /// Esperando você clicar em Editar: escolhidas que ainda não têm edição.
    var photosToEdit: Set<String> {
        guard choosesFirst == true else { return [] }
        return Set(photos.filter { $0.isDecided && $0.verdict == .keep && $0.plan == nil && $0.analysis != nil }.map(\.id))
    }

    /// Fora da edição: o app não grava nada sobre ela.
    internal func isUntouched(_ photo: SessionPhoto) -> Bool { choosesFirst == true && photo.plan == nil && photo.written == nil && photo.writtenSidecarHash == nil }

    /// Quantas são (sem precisar das fotos na memória).
    var toEdit: Int { choosesFirst == true ? max(0, summary.kept - summary.planned) : 0 }

    /// A seleção ainda está sendo feita: nada foi editado.
    var isChoosing: Bool { choosesFirst == true && summary.decided > 0 && summary.planned == 0 }
}

/// Os últimos mapas calculados. Num evento de milhares de fotos, separar as
/// pessoas leva um ou dois segundos, e a análise é sempre a mesma.
final class EventMaps: @unchecked Sendable {
    static let shared = EventMaps()
    private let lock = NSLock()
    private var known: [(key: Int, map: EventMap)] = []

    func map(kind: EventKind, photos: [PhotoAnalysis]) -> EventMap {
        var hasher = Hasher()
        hasher.combine(kind)
        for photo in photos {
            hasher.combine(photo.id)
            hasher.combine(photo.captureDate)
            hasher.combine(photo.faces.count)
            hasher.combine(photo.faces.first?.bounds)
            hasher.combine(photo.faces.first?.print != nil)
            hasher.combine(photo.sceneLabels?.count)
            hasher.combine(photo.peopleCount)
        }
        let key = hasher.finalize()
        if let found = lock.withLock({ known.first { $0.key == key }?.map }) { return found }
        let map = EventMap(kind: kind, photos: photos)
        lock.withLock { known = [(key, map)] + known.prefix(3) }
        return map
    }
}
