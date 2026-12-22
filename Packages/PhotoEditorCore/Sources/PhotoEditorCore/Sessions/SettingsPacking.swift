import Foundation

/// Os ajustes das fotos de um evento são quase todos iguais (o mesmo preset,
/// com a luz um pouco diferente). Gravados por extenso, eles eram três quartos
/// do arquivo do evento. Aqui cada foto guarda só o que muda em relação a um
/// conjunto de ajustes repetido (a "base").
struct PackedValues: Codable, Equatable {
    /// Base, o que muda (ou entra) e o que sai.
    var base: Int
    var set: [String: String]?
    var gone: [String]?

    enum CodingKeys: String, CodingKey { case base = "b", set = "s", gone = "g" }
}

struct PackedSettings: Codable, Equatable {
    var values: PackedValues
    /// Curvas, máscaras e outros blocos (posição na tabela).
    var elements: [Int]?

    enum CodingKeys: String, CodingKey { case values = "v", elements = "e" }
}

/// O que se repete entre as fotos de um arquivo.
struct SettingsTable: Codable {
    var bases: [[String: String]] = []
    var elements: [XMPNode] = []
    private var known: [XMPNode: Int] = [:]

    init() {}

    enum CodingKeys: String, CodingKey { case bases, elements }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bases = try c.decode([[String: String]].self, forKey: .bases)
        elements = try c.decode([XMPNode].self, forKey: .elements)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(bases, forKey: .bases)
        try c.encode(elements, forKey: .elements)
    }

    // MARK: Guardar

    mutating func pack(_ values: [String: String]) -> PackedValues {
        var best: (index: Int, set: [String: String], gone: [String])?
        for (index, base) in bases.enumerated() {
            let limit = best.map { $0.set.count + $0.gone.count } ?? max(8, values.count / 3)
            guard let difference = Self.difference(from: base, to: values, limit: limit) else { continue }
            best = (index, difference.set, difference.gone)
            if difference.set.isEmpty, difference.gone.isEmpty { break }
        }
        if let best {
            return PackedValues(base: best.index, set: best.set.isEmpty ? nil : best.set, gone: best.gone.isEmpty ? nil : best.gone.sorted())
        }
        bases.append(values)
        return PackedValues(base: bases.count - 1)
    }

    mutating func pack(_ settings: DevelopSettings) -> PackedSettings {
        var positions: [Int] = []
        for element in settings.elements {
            if let index = known[element] {
                positions.append(index)
            } else {
                known[element] = elements.count
                positions.append(elements.count)
                elements.append(element)
            }
        }
        return PackedSettings(values: pack(settings.values), elements: positions.isEmpty ? nil : positions)
    }

    /// nil = muda mais que `limit` ajustes.
    private static func difference(from base: [String: String], to values: [String: String], limit: Int) -> (set: [String: String], gone: [String])? {
        guard abs(base.count - values.count) < limit else { return nil }
        var set: [String: String] = [:]
        var same = 0
        for (key, value) in values {
            if let old = base[key] {
                same += 1
                if old == value { continue }
            }
            set[key] = value
            if set.count >= limit { return nil }
        }
        var gone: [String] = []
        if same < base.count {
            for key in base.keys where values[key] == nil { gone.append(key) }
        }
        return set.count + gone.count < limit ? (set, gone) : nil
    }

    // MARK: Ler

    func unpack(_ packed: PackedValues) -> [String: String]? {
        guard bases.indices.contains(packed.base) else { return nil }
        var values = bases[packed.base]
        for key in packed.gone ?? [] { values[key] = nil }
        for (key, value) in packed.set ?? [:] { values[key] = value }
        return values
    }

    func unpack(_ packed: PackedSettings) -> DevelopSettings? {
        guard let values = unpack(packed.values) else { return nil }
        var found: [XMPNode] = []
        for position in packed.elements ?? [] {
            guard elements.indices.contains(position) else { return nil }
            found.append(elements[position])
        }
        return DevelopSettings(values: values, elements: found)
    }
}

/// Seleção, pré-edição e XMP gravado de uma foto, como ficam no disco.
struct PackedWork: Codable {
    var id: String
    var decision: CullDecision?
    /// O plano sem os ajustes (eles ficam em `settings`).
    var plan: EditPlan?
    /// Ajustes do plano e das versões alternativas, na ordem.
    var settings: [PackedSettings]?
    var written: WrittenSidecar?
    var writtenValues: PackedValues?
    var alternativeWritten: WrittenSidecar?
    var alternativeValues: PackedValues?
    var writtenSidecarHash: String?
    var alternativeFile: String?
    var alternativeSidecarHash: String?
    var error: String?
    var needsAnalysis: Bool?

    init(_ photo: SessionPhoto, table: inout SettingsTable) {
        id = photo.id
        decision = photo.decision
        if var light = photo.plan {
            var packed = [table.pack(light.settings)]
            light.settings = .empty
            if let alternatives = light.alternatives {
                packed += alternatives.map { table.pack($0.settings) }
                light.alternatives = alternatives.map { alternative in
                    var alternative = alternative
                    alternative.settings = .empty
                    return alternative
                }
            }
            plan = light
            settings = packed
        }
        if var light = photo.written {
            writtenValues = table.pack(light.develop)
            light.develop = [:]
            written = light
        }
        if var light = photo.alternativeWritten {
            alternativeValues = table.pack(light.develop)
            light.develop = [:]
            alternativeWritten = light
        }
        writtenSidecarHash = photo.writtenSidecarHash
        alternativeFile = photo.alternativeFile
        alternativeSidecarHash = photo.alternativeSidecarHash
        error = photo.error
        needsAnalysis = photo.needsAnalysis
    }

    /// Põe de volta na foto o que está guardado.
    func apply(to photo: inout SessionPhoto, table: SettingsTable) {
        photo.decision = decision
        photo.plan = unpackedPlan(table)
        if var record = written, let values = writtenValues.flatMap(table.unpack) {
            record.develop = values
            photo.written = record
        }
        if var record = alternativeWritten, let values = alternativeValues.flatMap(table.unpack) {
            record.develop = values
            photo.alternativeWritten = record
        }
        photo.writtenSidecarHash = writtenSidecarHash
        photo.alternativeFile = alternativeFile
        photo.alternativeSidecarHash = alternativeSidecarHash
        photo.error = error
        photo.needsAnalysis = needsAnalysis
    }

    private func unpackedPlan(_ table: SettingsTable) -> EditPlan? {
        guard var full = plan, let packed = settings, let first = packed.first, let main = table.unpack(first) else { return nil }
        full.settings = main
        if let alternatives = full.alternatives {
            guard packed.count == alternatives.count + 1 else { return nil }
            var restored: [EditAlternative] = []
            for (alternative, settings) in zip(alternatives, packed.dropFirst()) {
                guard let values = table.unpack(settings) else { return nil }
                var alternative = alternative
                alternative.settings = values
                restored.append(alternative)
            }
            full.alternatives = restored
        }
        return full
    }
}

/// Um arquivo com a seleção e a pré-edição de um grupo de fotos.
struct WorkChunk: Codable {
    var table = SettingsTable()
    var photos: [PackedWork]

    init(_ photos: [SessionPhoto]) {
        var table = SettingsTable()
        self.photos = photos.map { PackedWork($0, table: &table) }
        self.table = table
    }

    enum CodingKeys: String, CodingKey { case table, photos }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        table = try c.decode(SettingsTable.self, forKey: .table)
        photos = try c.decode([Lossy<PackedWork>].self, forKey: .photos).compactMap(\.value)
    }
}
