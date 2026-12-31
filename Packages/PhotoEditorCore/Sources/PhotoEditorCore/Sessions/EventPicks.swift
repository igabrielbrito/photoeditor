import Foundation

/// A prévia do evento: as melhores fotos, espalhadas pelos momentos do dia,
/// para mostrar ou entregar logo.
///
/// Uma a uma, entra a foto de melhor nota que mostra algo novo: quanto mais
/// parecida (ou mais perto no tempo) de uma que já entrou, menos ela vale.
public struct EventPicks: Equatable, Sendable {
    /// As escolhidas, na ordem do evento.
    public var ids: [String]
    /// De quantos momentos diferentes elas são.
    public var moments: Int

    public init(ids: [String] = [], moments: Int = 0) {
        self.ids = ids
        self.moments = moments
    }

    /// Duas fotos com impressões mais distantes que isto não se parecem.
    private static let unlike = 0.9

    /// - Parameters:
    ///   - count: quantas escolher.
    ///   - photos: as do evento, na ordem dele (só as mantidas entram).
    ///   - fixed: as que ficam de qualquer jeito.
    ///   - removed: as que você tirou.
    public static func choose(_ count: Int, from photos: [SessionPhoto], keeping fixed: [String] = [], without removed: Set<String> = []) -> EventPicks {
        let candidates = photos.filter { $0.analysis != nil && $0.verdict == .keep && !removed.contains($0.id) }
        guard count > 0, !candidates.isEmpty else { return EventPicks() }
        let quality = quality(of: candidates), times = candidates.map { $0.takenAt?.timeIntervalSinceReferenceDate }
        let known = times.compactMap { $0 }.sorted()
        // Quanto tempo separa um momento do outro, pelo tamanho do evento e da prévia.
        let active = zip(known, known.dropFirst()).reduce(0.0) { $0 + min(600, $1.1 - $1.0) }
        let apart = min(600, max(20, active / Double(3 * count)))

        var left = Array(candidates.indices)
        /// O quanto cada uma repete o que já entrou.
        var likeness = [Double](repeating: 0, count: candidates.count), nearness = likeness
        var chosen: [Int] = []
        func take(_ index: Int) {
            chosen.append(index)
            left.removeAll { $0 == index }
            for other in left {
                if let distance = candidates[index].analysis.flatMap({ mine in candidates[other].analysis.flatMap(mine.printDistance) }) {
                    likeness[other] = max(likeness[other], 1 - min(1, distance / unlike))
                }
                if let a = times[index], let b = times[other] { nearness[other] = max(nearness[other], exp(-abs(a - b) / apart)) }
            }
        }
        for id in fixed { if let index = left.first(where: { candidates[$0].id == id }) { take(index) } }
        while chosen.count < count, let next = left.max(by: { a, b in
            let mine = quality[a] - 0.55 * likeness[a] - 0.4 * nearness[a], other = quality[b] - 0.55 * likeness[b] - 0.4 * nearness[b]
            // No empate, a que veio antes.
            return mine == other ? a > b : mine < other
        }) { take(next) }
        let picks = chosen.sorted().map { candidates[$0] }
        return EventPicks(ids: picks.map(\.id), moments: countMoments(picks))
    }

    /// Outras fotos do mesmo momento, da melhor para a pior, para trocar uma da prévia.
    public static func alternatives(to id: String, from photos: [SessionPhoto], without chosen: Set<String>, limit: Int = 12) -> [String] {
        guard let photo = photos.first(where: { $0.id == id }) else { return [] }
        let candidates = photos.filter { other in
            guard other.id != id, other.analysis != nil, other.verdict == .keep, !chosen.contains(other.id) else { return false }
            if let a = photo.takenAt, let b = other.takenAt, abs(a.timeIntervalSince(b)) <= 90 { return true }
            guard let distance = photo.analysis.flatMap({ mine in other.analysis.flatMap(mine.printDistance) }) else { return false }
            return distance <= 0.45
        }
        let quality = quality(of: candidates)
        return candidates.indices.sorted { (quality[$1], $0) < (quality[$0], $1) }.prefix(limit).map { candidates[$0].id }
    }

    /// A nota de cada foto entre as candidatas, de 0 a 1.
    private static func quality(of photos: [SessionPhoto]) -> [Double] {
        let scores = photos.map { $0.decision?.score ?? 0.5 }
        let order = scores.indices.sorted { scores[$0] < scores[$1] }
        var rank = [Double](repeating: 0.5, count: photos.count)
        if photos.count > 1 { for (position, index) in order.enumerated() { rank[index] = Double(position) / Double(photos.count - 1) } }
        return photos.indices.map { index in
            let photo = photos[index]
            var value = rank[index]
            if photo.isHighlight { value += 0.1 }
            // Você olhou esta foto e quis ficar com ela.
            if photo.isReviewedByHand { value += 0.1 }
            // Ficou só por ser a única do momento, ou tem algum problema.
            if photo.decision?.isOnlyOfMoment == true { value -= 0.3 } else if photo.decision?.flags.isEmpty == false { value -= 0.12 }
            return value
        }
    }

    /// Fotos seguidas da mesma cena contam como um momento só.
    private static func countMoments(_ photos: [SessionPhoto]) -> Int {
        var count = photos.isEmpty ? 0 : 1
        for (previous, photo) in zip(photos, photos.dropFirst()) {
            let gap = previous.takenAt.flatMap { a in photo.takenAt.map { $0.timeIntervalSince(a) } } ?? .infinity
            let distance = previous.analysis.flatMap { mine in photo.analysis.flatMap(mine.printDistance) } ?? 0
            if gap > 60 || distance > Moments.maxDistance { count += 1 }
        }
        return count
    }
}
