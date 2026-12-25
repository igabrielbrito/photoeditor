import Foundation
import PhotoEditorCore

/// A bancada de "Acertar Relógios": uma foto de cada câmera, lado a lado. Você
/// acha o mesmo momento nas duas, e as horas de todas as outras se acertam.
public struct ClockBench: Equatable, Sendable {
    /// Uma foto, com a hora que a câmera gravou.
    public struct Shot: Equatable, Sendable, Identifiable {
        public var id: String
        public var date: Date
    }

    public struct Camera: Equatable, Sendable, Identifiable {
        public var identity: CameraIdentity
        /// Na ordem em que foram tiradas.
        public var shots: [Shot]

        public var id: String { identity.primaryKey ?? "?" }
    }

    /// Da que tem mais fotos para a que tem menos.
    public let cameras: [Camera]
    /// Segundos a somar à hora de cada câmera.
    public private(set) var clocks: [String: Double]
    /// A câmera com a hora certa, e a que está sendo acertada.
    public private(set) var reference: String
    public private(set) var other: String
    /// A foto à vista de cada uma, em `shots`.
    public private(set) var referenceIndex = 0
    public private(set) var otherIndex = 0

    /// nil = o evento não tem duas câmeras com hora.
    public init?(_ session: ImportSession) {
        var shots: [String: [Shot]] = [:], identities: [String: CameraIdentity] = [:]
        for photo in session.photos {
            guard let analysis = photo.analysis, let date = analysis.captureDate, let key = analysis.camera.primaryKey else { continue }
            shots[key, default: []].append(Shot(id: photo.id, date: date))
            if identities[key] == nil { identities[key] = analysis.camera }
        }
        cameras = shots.compactMap { key, shots in
            identities[key].map { Camera(identity: $0, shots: shots.sorted { ($0.date, $0.id) < ($1.date, $1.id) }) }
        }.sorted { ($1.shots.count, $0.id) < ($0.shots.count, $1.id) }
        guard cameras.count > 1 else { return nil }
        clocks = session.clocks
        // A que nunca precisou de acerto é a que está certa.
        reference = (cameras.first { session.clocks[$0.id] == nil } ?? cameras[0]).id
        let reference = reference
        other = (cameras.first { $0.id != reference && session.clocks[$0.id] == nil } ?? cameras.first { $0.id != reference } ?? cameras[1]).id
        selectReference(referenceShots.count / 2)
    }

    private func shots(of key: String) -> [Shot] { cameras.first { $0.id == key }?.shots ?? [] }

    public var referenceShots: [Shot] { shots(of: reference) }
    public var otherShots: [Shot] { shots(of: other) }
    public var referenceShot: Shot { referenceShots[referenceIndex] }
    public var otherShot: Shot { otherShots[otherIndex] }

    /// A hora de uma foto, com o relógio acertado.
    public func time(of shot: Shot, camera: String) -> Date { shot.date.addingTimeInterval(clocks[camera] ?? 0) }
    public var referenceTime: Date { time(of: referenceShot, camera: reference) }
    public var otherTime: Date { time(of: otherShot, camera: other) }

    /// Quanto falta somar ao relógio da outra para ele bater com o da referência.
    /// Negativo = ele está adiantado.
    public var difference: Double { (clocks[other] ?? 0) - (clocks[reference] ?? 0) }

    /// As duas fotos à vista já têm a mesma hora.
    public var isSameMoment: Bool { abs(referenceTime.timeIntervalSince(otherTime)) < 0.05 }

    // MARK: - Escolher as câmeras

    /// A hora certa passa a ser a desta câmera.
    public mutating func choose(reference key: String) {
        guard key != reference, cameras.contains(where: { $0.id == key }) else { return }
        // O dia inteiro anda junto, sem mudar o que já foi acertado entre elas.
        let shift = clocks[key] ?? 0
        for camera in cameras { clocks[camera.id] = (clocks[camera.id] ?? 0) - shift }
        clocks = clocks.filter { $0.value != 0 }
        if other == key { other = reference }
        let time = otherShots.isEmpty ? Date() : otherTime
        reference = key
        referenceIndex = nearest(to: time, in: reference)
        follow()
    }

    public mutating func choose(other key: String) {
        guard key != other, key != reference, cameras.contains(where: { $0.id == key }) else { return }
        other = key
        otherIndex = 0
        follow()
    }

    // MARK: - Escolher as fotos

    /// Mostra outra foto da referência. A outra câmera vai para a mesma hora.
    public mutating func selectReference(_ index: Int) {
        referenceIndex = min(max(0, index), max(0, referenceShots.count - 1))
        follow()
    }

    /// Procura na outra câmera, sem mexer na referência.
    public mutating func selectOther(_ index: Int) {
        otherIndex = min(max(0, index), max(0, otherShots.count - 1))
    }

    public mutating func select(_ pair: ClockMatcher.Pair) {
        guard let mine = referenceShots.firstIndex(where: { $0.id == pair.reference }), let theirs = otherShots.firstIndex(where: { $0.id == pair.other }) else { return }
        (referenceIndex, otherIndex) = (mine, theirs)
    }

    /// A foto mais perto desta hora (já com o relógio acertado).
    public func nearest(to time: Date, in camera: String) -> Int {
        ClockMatcher.nearest(to: time.addingTimeInterval(-(clocks[camera] ?? 0)), in: shots(of: camera).map(\.date)) ?? 0
    }

    private mutating func follow() { otherIndex = nearest(to: referenceTime, in: other) }

    // MARK: - Acertar

    /// As duas fotos à vista são do mesmo instante.
    public mutating func match() { set(difference: referenceShot.date.timeIntervalSince(otherShot.date)) }

    /// - Parameter seconds: quanto somar ao relógio da outra (o que `ClockMatcher` sugere).
    public mutating func set(difference seconds: Double) {
        let clock = (clocks[reference] ?? 0) + seconds
        clocks[other] = clock == 0 ? nil : clock
    }

    /// Ajuste fino: a outra câmera vai para a foto da hora nova.
    public mutating func nudge(by seconds: Double) {
        set(difference: difference + seconds)
        follow()
    }

    /// A hora que as câmeras gravaram.
    public mutating func reset() {
        clocks = [:]
        follow()
    }
}

public extension Format {
    /// "certo", "1 min 30 s adiantado", "2 h 5 min atrasado"
    /// - Parameter difference: quanto somar ao relógio (negativo = adiantado).
    static func clock(_ difference: Double) -> String {
        guard difference.magnitude >= 0.5 else { return tr("certo") }
        let span = span(difference.magnitude)
        return difference < 0 ? tr("\(span) adiantado") : tr("\(span) atrasado")
    }

    /// O mesmo texto sem quebrar no fim da linha ("34" numa, "s" na outra).
    static func unbroken(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "\u{a0}") }

    /// "45 s", "1 min 30 s", "2 h 5 min", "3 dias 4 h"
    static func span(_ seconds: Double) -> String {
        let total = Int(seconds.magnitude.rounded())
        let days = total / 86_400, hours = total % 86_400 / 3600, minutes = total % 3600 / 60, rest = total % 60
        if days > 0 { return (days == 1 ? tr("1 dia") : tr("\(number(days)) dias")) + (hours > 0 ? " \(hours) h" : "") }
        if hours > 0 { return "\(hours) h\(minutes > 0 ? " \(minutes) min" : "")\(rest > 0 ? " \(rest) s" : "")" }
        if minutes > 0 { return "\(minutes) min\(rest > 0 ? " \(rest) s" : "")" }
        return "\(rest) s"
    }
}
