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
    /// Ela ficaria dentro da pasta de outro evento.
    /// - Parameter outside: a mesma pasta, criada ao lado dele.
    case inside(URL, event: String, outside: URL)

    public var folder: URL {
        switch self {
        case let .free(url), let .event(_, url), let .occupied(url), let .inside(url, _, _): return url
        }
    }

    public static func find(eventName: String, date: Date, in root: URL, events: [ImportSession], fileManager: FileManager = .default) -> EventDestination {
        let name = EventNaming.folderName(eventName: eventName, date: date), folder = root.appendingPathComponent(name, isDirectory: true)
        if let outer = outer(of: root, events: events, fileManager: fileManager) {
            return .inside(folder, event: outer.event, outside: outer.root.appendingPathComponent(name, isDirectory: true))
        }
        return check(folder, events: events, fileManager: fileManager)
    }

    /// A pasta escolhida para guardar os eventos é (ou está dentro de) a de um
    /// evento: devolve a que fica fora dele. Uma pasta com fotos RAW soltas
    /// também conta: é de um evento que saiu da lista.
    public static func outer(of root: URL, events: [ImportSession], fileManager: FileManager = .default) -> (event: String, root: URL)? {
        let folders = Dictionary(events.map { (key($0.folderURL), $0) }, uniquingKeysWith: { first, _ in first })
        var found: (event: String, root: URL)?
        var place = root.standardizedFileURL
        // O de fora vale: pode haver um evento dentro de outro.
        while place.path != "/", !place.path.isEmpty {
            if let event = folders[key(place)] {
                let name = event.eventName.isEmpty ? place.lastPathComponent : event.eventName
                found = (name, place.deletingLastPathComponent())
            }
            place = place.deletingLastPathComponent()
        }
        if let found { return found }
        let files = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        guard files.contains(where: { !$0.hasPrefix(".") && ImportSettings.rawExtensions.contains(($0 as NSString).pathExtension.lowercased()) }) else { return nil }
        return (root.lastPathComponent, root.standardizedFileURL.deletingLastPathComponent())
    }

    // O disco do Mac não diferencia maiúsculas de minúsculas.
    private static func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }

    /// Outra pasta, com um número no fim do nome.
    public static func another(eventName: String, date: Date, in root: URL, events: [ImportSession], fileManager: FileManager = .default) -> URL {
        let name = EventNaming.freeName(EventNaming.folderName(eventName: eventName, date: date)) { name in
            if case .free = check(root.appendingPathComponent(name, isDirectory: true), events: events, fileManager: fileManager) { return false }
            return true
        }
        return root.appendingPathComponent(name, isDirectory: true)
    }

    private static func check(_ folder: URL, events: [ImportSession], fileManager: FileManager) -> EventDestination {
        let wanted = key(folder)
        if let event = events.first(where: { key($0.folderURL) == wanted }) { return .event(event.id, event.folderURL) }
        let inside = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return inside.contains { !$0.hasPrefix(".") } ? .occupied(folder) : .free(folder)
    }
}
