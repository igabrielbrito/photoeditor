import Foundation

/// O que há num cartão (ou numa pasta) e o que ainda falta importar.
public struct SourceContents: Equatable, Sendable {
    /// Fotos que já foram importadas antes, num evento.
    public struct Imported: Equatable, Sendable, Identifiable {
        public var eventName: String
        public var folderPath: String
        public var photos: Int
        public var importedAt: Date

        public init(eventName: String, folderPath: String, photos: Int, importedAt: Date) {
            self.eventName = eventName
            self.folderPath = folderPath
            self.photos = photos
            self.importedAt = importedAt
        }

        public var id: String { folderPath }
    }

    public var photos: Int
    public var bytes: Int64
    /// O que ainda não foi importado.
    public var newPhotos: Int
    public var newBytes: Int64
    /// Primeira e última foto do que falta (ou de tudo, se não falta nada).
    public var firstDate: Date?
    public var lastDate: Date?
    /// A data que melhor representa essas fotos.
    public var eventDate: Date?
    /// O que já foi importado, do evento mais novo para o mais antigo.
    public var imported: [Imported]

    public init(photos: Int, bytes: Int64, newPhotos: Int, newBytes: Int64, firstDate: Date? = nil, lastDate: Date? = nil, eventDate: Date? = nil, imported: [Imported] = []) {
        self.photos = photos
        self.bytes = bytes
        self.newPhotos = newPhotos
        self.newBytes = newBytes
        self.firstDate = firstDate
        self.lastDate = lastDate
        self.eventDate = eventDate
        self.imported = imported
    }

    public var importedPhotos: Int { imported.reduce(0) { $0 + $1.photos } }

    /// Lê o cartão e confere o registro das importações. Não altera nada.
    public static func read(_ folder: URL, extensions: Set<String>, ledger: ImportLedgerStore) -> SourceContents {
        let files = ImportScanner.scan(folder, extensions: extensions)
        let known = ledger.previouslyImported(files)
        func count(_ files: [SourceFile]) -> Int {
            ImportPlanner.withoutCompanions(files.map { ImportScanner.relativePath(of: $0.url, in: folder) }).count
        }
        func size(_ files: [SourceFile]) -> Int64 { files.reduce(0) { $0 + $1.size } }
        let old = Set(known.flatMap { $0.files.map(\.id) })
        let fresh = files.filter { !old.contains($0.id) }
        let dates = (fresh.isEmpty ? files : fresh).compactMap(\.modificationDate)
        return SourceContents(
            photos: count(files),
            bytes: size(files),
            newPhotos: count(fresh),
            newBytes: size(fresh),
            firstDate: dates.min(),
            lastDate: dates.max(),
            eventDate: EventNaming.representativeDate(dates),
            imported: known.map { Imported(eventName: $0.entry.eventName, folderPath: $0.entry.folderPath, photos: count($0.files), importedAt: $0.entry.importedAt) }
                .sorted { ($0.importedAt, $0.folderPath) > ($1.importedAt, $1.folderPath) }
        )
    }
}

/// Para onde vão as fotos de um evento novo.
public enum EventDestination: Equatable, Sendable {
    /// A pasta não existe (ou está vazia).
    case free(URL)
    /// Um evento da lista já usa essa pasta.
    case event(UUID, URL)
    /// A pasta já existe, com arquivos, e não é de nenhum evento da lista.
    case occupied(URL)

    public var folder: URL {
        switch self {
        case let .free(url), let .event(_, url), let .occupied(url): return url
        }
    }

    public static func find(eventName: String, date: Date, in root: URL, events: [ImportSession], fileManager: FileManager = .default) -> EventDestination {
        check(root.appendingPathComponent(EventNaming.folderName(eventName: eventName, date: date), isDirectory: true), events: events, fileManager: fileManager)
    }

    /// Outra pasta, com um número no fim do nome.
    public static func another(eventName: String, date: Date, in root: URL, events: [ImportSession], fileManager: FileManager = .default) -> URL {
        let name = EventNaming.freeName(EventNaming.folderName(eventName: eventName, date: date)) { name in
            if case .free = check(root.appendingPathComponent(name, isDirectory: true), events: events, fileManager: fileManager) { return false }
            return true
        }
        return root.appendingPathComponent(name, isDirectory: true)
    }

    private static func check(_ folder: URL, events: [ImportSession], fileManager: FileManager) -> EventDestination {
        // O disco do Mac não diferencia maiúsculas de minúsculas.
        func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }
        let wanted = key(folder)
        if let event = events.first(where: { key($0.folderURL) == wanted }) { return .event(event.id, event.folderURL) }
        let inside = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return inside.contains { !$0.hasPrefix(".") } ? .occupied(folder) : .free(folder)
    }
}
