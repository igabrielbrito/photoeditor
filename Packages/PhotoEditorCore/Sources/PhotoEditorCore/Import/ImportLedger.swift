import Foundation

/// Registro de tudo que já foi importado, para avisar quando o cartão ainda
/// tem fotos de um evento anterior (cartão não formatado).
public struct ImportLedger: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var eventName: String
        public var folderPath: String
        public var importedAt: Date

        public init(eventName: String, folderPath: String, importedAt: Date) {
            self.eventName = eventName
            self.folderPath = folderPath
            self.importedAt = importedAt
        }
    }

    /// fingerprint → evento em que a foto foi importada.
    public private(set) var entries: [String: Entry]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    public mutating func record(_ files: [SourceFile], eventName: String, folder: URL, at date: Date = Date()) {
        let entry = Entry(eventName: eventName, folderPath: folder.path, importedAt: date)
        for file in files { entries[file.fingerprint] = entry }
    }

    /// Agrupa os arquivos que já foram importados, por evento.
    /// - Parameter isThere: a pasta do evento ainda existe? As fotos de uma
    ///   pasta que foi apagada contam como novas (podem ser a única cópia).
    public func previouslyImported(_ files: [SourceFile], isThere: (String) -> Bool = { _ in true }) -> [(entry: Entry, files: [SourceFile])] {
        var groups: [String: (Entry, [SourceFile])] = [:]
        var known: [String: Bool] = [:]
        for file in files {
            guard let entry = entries[file.fingerprint] else { continue }
            let exists = known[entry.folderPath] ?? isThere(entry.folderPath)
            known[entry.folderPath] = exists
            guard exists else { continue }
            groups[entry.folderPath, default: (entry, [])].1.append(file)
        }
        return groups.values
            .map { (entry: $0.0, files: $0.1) }
            .sorted { $0.entry.importedAt > $1.entry.importedAt }
    }

    // MARK: - Persistência

    /// Cada evento é gravado uma vez, e cada foto aponta para ele.
    enum CodingKeys: String, CodingKey { case entries, events, photos }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = [:]
        // Até a 0.10, o evento era repetido em cada foto.
        if let old: [String: Lossy<Entry>] = c.optional(.entries) { entries = old.compactMapValues(\.value) }
        guard let events: [Lossy<Entry>] = c.optional(.events), let photos: [String: Int] = c.optional(.photos) else {
            if entries.isEmpty, !c.contains(.entries) { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Registro sem fotos")) }
            return
        }
        for (fingerprint, index) in photos where events.indices.contains(index) {
            if let entry = events[index].value { entries[fingerprint] = entry }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var events: [Entry] = []
        var positions: [String: Int] = [:]
        var photos: [String: Int] = [:]
        for (fingerprint, entry) in entries {
            let key = "\(entry.folderPath)|\(entry.importedAt.timeIntervalSinceReferenceDate)|\(entry.eventName)"
            if let position = positions[key] {
                photos[fingerprint] = position
            } else {
                positions[key] = events.count
                photos[fingerprint] = events.count
                events.append(entry)
            }
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(events, forKey: .events)
        try c.encode(photos, forKey: .photos)
    }

    public static func load(from url: URL, safety: DataSafety? = nil) -> ImportLedger {
        guard let data = try? Data(contentsOf: url) else { return ImportLedger() }
        if let ledger = try? DataCoding.decoder().decode(ImportLedger.self, from: data) { return ledger }
        let backup = safety?.latestBackup(ofFile: url.lastPathComponent)
        let restored = backup.flatMap { try? DataCoding.decoder().decode(ImportLedger.self, from: $0.data) }
        let kept = safety?.setAside(url)
        safety?.report(DataProblem(what: "Registro de fotos importadas", recovered: restored?.entries.count ?? 0, lost: restored == nil ? 1 : 0, restoredFrom: restored == nil ? nil : backup?.date, keptAt: kept))
        if let restored { try? restored.save(to: url) }
        return restored ?? ImportLedger()
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try DataCoding.encoder().encode(self).write(to: url, options: .atomic)
    }
}
