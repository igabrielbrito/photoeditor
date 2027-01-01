import Foundation

/// O rosto em poucos números, para achar a mesma pessoa em outras fotos do
/// evento. Não serve para dizer quem ela é, e não sai do Mac.
public struct FacePrint: Equatable, Hashable, Codable, Sendable {
    public static let size = 128
    public var values: [Float]

    public init(values: [Float]) { self.values = values }

    /// Encurta a impressão digital do macOS (centenas de números) sem perder as
    /// distâncias: cada número soma partes sorteadas, sempre as mesmas.
    public init?(shortening print: [Float]) {
        guard print.count >= Self.size else { return nil }
        var values = [Float](repeating: 0, count: Self.size)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for value in print {
            // Cada número entra em oito lugares, com sinal sorteado.
            for _ in 0..<8 {
                state ^= state << 13
                state ^= state >> 7
                state ^= state << 17
                let place = Int(state % UInt64(Self.size)), isPositive = state & (1 << 40) != 0
                values[place] += isPositive ? value : -value
            }
        }
        let scale = Float(1 / 8.0.squareRoot())
        self.values = values.map { $0 * scale }
    }

    public init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer().decode(Data.self)
        guard data.count == Self.size * 4 else { throw CocoaError(.coderInvalidValue) }
        values = data.withUnsafeBytes { raw in (0..<Self.size).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) } }
    }

    public func encode(to encoder: Encoder) throws {
        var data = Data(capacity: values.count * 4)
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        var container = encoder.singleValueContainer()
        try container.encode(data)
    }

    public func distance(to other: FacePrint) -> Double {
        guard values.count == other.values.count else { return .infinity }
        var sum: Float = 0
        values.withUnsafeBufferPointer { a in
            other.values.withUnsafeBufferPointer { b in
                for index in a.indices {
                    let difference = a[index] - b[index]
                    sum += difference * difference
                }
            }
        }
        return Double(sum).squareRoot()
    }
}

/// Quem aparece em cada foto do evento, pelo rosto e pela roupa.
///
/// O quanto dois rostos precisam se parecer é medido no próprio evento: em duas
/// fotos seguidas da mesma câmera, o rosto no mesmo lugar é da mesma pessoa; na
/// mesma foto, dois rostos são de pessoas diferentes. Na dúvida, são duas
/// pessoas: uma foto a mais na entrega é melhor que alguém de fora.
public struct PeopleMap: Equatable, Sendable {
    /// As pessoas de cada foto.
    public var people: [String: Set<Int>] = [:]
    /// A pessoa do rosto maior de cada foto.
    public var main: [String: Int] = [:]
    public var count = 0
    /// Os rostos deste evento dão para separar bem.
    public var isReliable = false

    /// Rostos menores que isto são o fundo da foto.
    public static let minimumWidth = 0.035
    private static let exemplars = 6
    private static let usualLimit = 0.55

    private struct Face {
        var photo: Int
        var width: Double
        var value: Double
        var print: FacePrint
        var bounds: NormalizedRect
    }

    public init() {}

    public init(_ photos: [PhotoAnalysis]) {
        var faces: [Face] = []
        for (index, photo) in photos.enumerated() {
            for face in photo.faces where face.bounds.width >= Self.minimumWidth {
                guard let print = face.print else { continue }
                let value = (face.captureQuality ?? 0.4) + min(face.bounds.width, 0.3)
                faces.append(Face(photo: index, width: face.bounds.width, value: value, print: print, bounds: face.bounds))
            }
        }
        guard !faces.isEmpty else { return }
        let limit = Self.limit(faces, photos: photos)
        isReliable = limit.isReliable

        var known: [[FacePrint]] = [], seenIn: [Set<Int>] = []
        var widest: [Int: Double] = [:]
        // Os rostos mais nítidos primeiro: eles definem as pessoas.
        for face in faces.sorted(by: { ($1.value, $0.photo) < ($0.value, $1.photo) }) {
            var best: (person: Int, distance: Double)?
            for person in known.indices where !seenIn[person].contains(face.photo) {
                for print in known[person] {
                    let distance = print.distance(to: face.print)
                    if distance <= limit.value, distance < best?.distance ?? .infinity { best = (person, distance) }
                }
            }
            let person: Int
            if let best {
                person = best.person
                if known[person].count < Self.exemplars { known[person].append(face.print) }
            } else {
                person = known.count
                known.append([face.print])
                seenIn.append([])
            }
            seenIn[person].insert(face.photo)
            let id = photos[face.photo].id
            people[id, default: []].insert(person)
            if face.width > widest[face.photo] ?? 0 {
                widest[face.photo] = face.width
                main[id] = person
            }
        }
        count = known.count
    }

    /// Até que distância dois rostos são da mesma pessoa, neste evento.
    private static func limit(_ faces: [Face], photos: [PhotoAnalysis]) -> (value: Double, isReliable: Bool) {
        let byPhoto = Dictionary(grouping: faces, by: \.photo)
        var different: [Double] = [], same: [Double] = []
        for members in byPhoto.values where members.count > 1 {
            for (offset, face) in members.enumerated() { for other in members[(offset + 1)...] { different.append(face.print.distance(to: other.print)) } }
        }
        var last: [String: Int] = [:]
        for index in photos.indices.sorted(by: { (photos[$0].captureDate ?? .distantFuture, $0) < (photos[$1].captureDate ?? .distantFuture, $1) }) {
            let camera = photos[index].cameraBody
            defer { last[camera] = index }
            guard let previous = last[camera], let a = photos[previous].captureDate, let b = photos[index].captureDate, b.timeIntervalSince(a) <= 1.5 else { continue }
            for face in byPhoto[index] ?? [] {
                for other in byPhoto[previous] ?? [] {
                    let apart = max(abs(face.bounds.midX - other.bounds.midX), abs(face.bounds.midY - other.bounds.midY))
                    let ratio = face.width / other.width
                    if apart <= face.width * 0.4, ratio > 0.75, ratio < 1.33 { same.append(face.print.distance(to: other.print)) }
                }
            }
        }
        guard same.count >= 12, different.count >= 12 else { return (usualLimit, false) }
        same.sort()
        different.sort()
        func at(_ list: [Double], _ share: Double) -> Double { list[min(list.count - 1, Int(Double(list.count) * share))] }
        let value = min(at(different, 0.03), at(same, 0.97))
        return (value, at(same, 0.5) < at(different, 0.1) * 0.9)
    }
}
