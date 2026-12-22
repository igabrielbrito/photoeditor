import Foundation

/// Agrupa fotos seguidas da mesma câmera que mostram a mesma cena.
///
/// Com dois fotógrafos ao mesmo tempo, as fotos se misturam na ordem do
/// relógio: cada câmera é vista à parte.
public enum SequenceGrouper {
    /// - Parameters:
    ///   - maxGapSeconds: intervalo máximo entre uma foto e a seguinte.
    ///   - maxDistance: diferença máxima entre uma foto e a seguinte.
    ///   - maxSpanSeconds: do começo ao fim do grupo.
    /// - Returns: grupos de IDs, na ordem em que foram fotografados.
    public static func group(_ photos: [PhotoAnalysis], maxGapSeconds: Double, maxDistance: Double, maxSpanSeconds: Double = .infinity) -> [[String]] {
        var cameras: [String: [Int]] = [:]
        for index in photos.indices { cameras[photos[index].cameraBody, default: []].append(index) }

        var groups: [[Int]] = []
        for members in cameras.values {
            var current: [Int] = []
            for index in members.sorted(by: { isBefore(photos, $0, $1) }) {
                if let first = current.first, let last = current.last,
                   follows(photos[last], photos[index], maxGapSeconds: maxGapSeconds, maxDistance: maxDistance),
                   isStillTheScene(photos[first], photos[index], maxDistance: maxDistance, maxSpanSeconds: maxSpanSeconds) {
                    current.append(index)
                } else {
                    if !current.isEmpty { groups.append(current) }
                    current = [index]
                }
            }
            if !current.isEmpty { groups.append(current) }
        }
        return groups.sorted { isBefore(photos, $0[0], $1[0]) }.map { $0.map { photos[$0].id } }
    }

    /// Rajadas: fotos quase iguais, uma logo depois da outra.
    static func sequences(_ photos: [PhotoAnalysis], settings: CullingSettings) -> [[String]] {
        group(photos, maxGapSeconds: settings.sequenceMaxGapSeconds, maxDistance: settings.sequenceMaxDistance, maxSpanSeconds: settings.sequenceMaxSpanSeconds)
    }

    /// Na ordem do relógio. Sem hora, no fim; no empate, a ordem em que vieram.
    private static func isBefore(_ photos: [PhotoAnalysis], _ lhs: Int, _ rhs: Int) -> Bool {
        switch (photos[lhs].captureDate, photos[rhs].captureDate) {
        case let (a?, b?): return a == b ? lhs < rhs : a < b
        case (nil, nil): return lhs < rhs
        case (nil, _): return false
        case (_, nil): return true
        }
    }

    private static func follows(_ a: PhotoAnalysis, _ b: PhotoAnalysis, maxGapSeconds: Double, maxDistance: Double) -> Bool {
        guard let dateA = a.captureDate, let dateB = b.captureDate else { return false }
        let gap = abs(dateB.timeIntervalSince(dateA))
        guard gap <= maxGapSeconds else { return false }
        // Sem dar para comparar as imagens, só junta rajadas bem rápidas.
        guard let distance = distance(a, b) else { return gap <= 0.7 }
        return distance <= maxDistance
    }

    /// Uma cena que muda devagar não vira um grupo só: a foto também precisa
    /// lembrar a primeira.
    private static func isStillTheScene(_ first: PhotoAnalysis, _ photo: PhotoAnalysis, maxDistance: Double, maxSpanSeconds: Double) -> Bool {
        if let start = first.captureDate, let date = photo.captureDate, date.timeIntervalSince(start) > maxSpanSeconds { return false }
        return (distance(first, photo) ?? 0) <= maxDistance * 1.25
    }

    /// Diferença entre as imagens (nil = não dá para comparar).
    private static func distance(_ a: PhotoAnalysis, _ b: PhotoAnalysis) -> Double? {
        guard let fa = a.featurePrint, let fb = b.featurePrint, fa.count == fb.count, !fa.isEmpty, a.printRevision == b.printRevision else { return nil }
        return Stats.euclideanDistance(fa, fb)
    }
}

/// Nenhum momento fica sem foto: quando todas as fotos dele têm problema, a
/// melhor fica. Para quem fotografa, a única foto de alguém vale mais que uma
/// foto perfeita.
public enum Moments {
    /// Fotos seguidas, até 20 segundos entre uma e outra, da mesma cena.
    static let maxGapSeconds = 20.0
    static let maxDistance = 0.75
    static let maxSpanSeconds = 60.0
    /// Uma foto tremida ou escura nem se parece com a boa que veio logo depois:
    /// a menos deste intervalo de uma mantida, o momento já tem foto.
    static let sameInstantSeconds = 3.0

    public static func group(_ photos: [PhotoAnalysis]) -> [[String]] {
        SequenceGrouper.group(photos, maxGapSeconds: maxGapSeconds, maxDistance: maxDistance, maxSpanSeconds: maxSpanSeconds)
    }

    /// Mantém a melhor foto de cada momento em que todas seriam rejeitadas.
    /// Devolve quantas ficaram por isso.
    @discardableResult
    public static func keepOne(in decisions: inout [String: CullDecision], photos: [PhotoAnalysis]) -> Int {
        let byID = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var kept: [String: [Date]] = [:]
        for photo in photos where decisions[photo.id]?.verdict == .keep {
            if let date = photo.captureDate { kept[photo.cameraBody, default: []].append(date) }
        }
        kept = kept.mapValues { $0.sorted() }

        var saved = 0
        for moment in group(photos) {
            let members = moment.filter { decisions[$0] != nil }
            guard !members.contains(where: { decisions[$0]?.verdict == .keep }) else { continue }
            guard !members.contains(where: { byID[$0].map { isCovered($0, by: kept[$0.cameraBody] ?? []) } ?? false }) else { continue }
            let candidates = members.filter { id in byID[id].map { !isAccidental($0) } ?? false }
            guard let best = CullingEngine.bestFirst(candidates, decisions: decisions, photos: byID).first, var decision = decisions[best] else { continue }
            // O que as regras decidiram continua guardado, para o app aprender com ele.
            decision.ruleVerdict = decision.ruleVerdict ?? decision.verdict
            decision.verdict = .keep
            // Os problemas continuam à vista (o seu critério não é um problema da foto).
            decision.flags = decision.rejectReasons.filter { $0 != .learned && $0 != .duplicate } + decision.flags.filter { !decision.rejectReasons.contains($0) }
            decision.rejectReasons = []
            decision.isOnlyOfMoment = true
            decisions[best] = decision
            saved += 1
        }
        return saved
    }

    /// Há uma mantida da mesma câmera quase no mesmo instante? (datas em ordem)
    private static func isCovered(_ photo: PhotoAnalysis, by kept: [Date]) -> Bool {
        guard let date = photo.captureDate else { return false }
        var low = 0, high = kept.count
        while low < high {
            let middle = (low + high) / 2
            if kept[middle] < date { low = middle + 1 } else { high = middle }
        }
        return [low - 1, low].contains { kept.indices.contains($0) && abs(kept[$0].timeIntervalSince(date)) <= sameInstantSeconds }
    }

    /// Clique sem querer: preta, branca ou só um borrão, sem ninguém. Não é um momento.
    static func isAccidental(_ photo: PhotoAnalysis) -> Bool {
        guard photo.faces.isEmpty, (photo.peopleCount ?? 0) == 0 else { return false }
        let light = photo.exposure
        return (light.meanLuma < 0.02 && light.shadowClip > 0.9) || light.meanLuma > 0.97 || photo.sharpness < 5
    }
}

/// Numa foto de grupo, um rosto ruim entre vários não estraga a foto.
enum GroupFaces {
    /// - Parameters:
    ///   - bad: os rostos com problema.
    ///   - faces: todos os que deu para avaliar.
    static func spoils(_ bad: [FaceInfo], among faces: [FaceInfo]) -> Bool {
        guard !bad.isEmpty else { return false }
        guard faces.count >= 3 else { return true }
        // Mais de um terço das pessoas.
        if bad.count > faces.count / 3 { return true }
        // Ou a pessoa que é o assunto (bem maior que as outras).
        let widths = faces.map(\.bounds.width).sorted(by: >)
        return widths[0] >= widths[1] * 1.5 && bad.contains { $0.bounds.width == widths[0] }
    }
}

public extension PhotoAnalysis {
    /// O corpo da câmera: dois fotógrafos com o mesmo modelo não se misturam.
    var cameraBody: String { [cameraModel ?? "", cameraSerial ?? cameraOwner ?? ""].joined(separator: "#") }
}
