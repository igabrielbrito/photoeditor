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
    public func previouslyImported(_ files: [SourceFile]) -> [(entry: Entry, files: [SourceFile])] {
        var groups: [String: (Entry, [SourceFile])] = [:]
        for file in files {
            guard let entry = entries[file.fingerprint] else { continue }
            groups[entry.folderPath, default: (entry, [])].1.append(file)
        }
        return groups.values
            .map { (entry: $0.0, files: $0.1) }
            .sorted { $0.entry.importedAt > $1.entry.importedAt }
    }

    // MARK: - Persistência

    public static func load(from url: URL) -> ImportLedger {
        guard let data = try? Data(contentsOf: url) else { return ImportLedger() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ImportLedger.self, from: data)) ?? ImportLedger()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
