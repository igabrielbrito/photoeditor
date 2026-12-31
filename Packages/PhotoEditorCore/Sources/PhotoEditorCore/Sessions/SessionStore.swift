import Foundation

/// O que você decidiu numa foto. Fica num arquivo só, pequeno: é o que não dá
/// para refazer.
struct PhotoChoice: Codable, Equatable {
    var verdict: Verdict?
    var version: EditAlternative.Reason?
    var inBulk: Bool?
    var highlight: Bool?

    enum CodingKeys: String, CodingKey { case verdict = "v", version = "a", inBulk = "b", highlight = "h" }

    init?(_ photo: SessionPhoto) {
        guard photo.override != nil || photo.preferredVersion != nil || photo.reviewedInBulk != nil || photo.highlight != nil else { return nil }
        verdict = photo.override
        version = photo.preferredVersion
        inBulk = photo.reviewedInBulk
        highlight = photo.highlight
    }

    func apply(to photo: inout SessionPhoto) {
        photo.override = verdict
        photo.preferredVersion = version
        photo.reviewedInBulk = inBulk
        photo.highlight = highlight
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        verdict = c.optional(.verdict)
        version = c.optional(.version)
        inBulk = c.optional(.inBulk)
        highlight = c.optional(.highlight)
    }
}

/// Guarda cada evento numa pasta, em pedaços:
///
///     <raiz>/<id>/
///       event.json          nome, pasta, escolhas do evento e contagens
///       order.json          as fotos, em ordem
///       choices.json        o que você decidiu em cada foto
///       analysis/0001.json  análise de 50 fotos, gravada uma vez
///       work/0001.json      seleção e pré-edição de 50 fotos
///       versions/<id>.json  uma versão concluída (ver `EventConclusion`)
///
/// - A lista de eventos lê só o `event.json` de cada um.
/// - Salvar grava só o que mudou desde a última vez.
/// - Um arquivo com defeito é separado (nunca apagado) e custa no máximo as
///   50 fotos dele, que o app analisa de novo.
///
/// Use sempre na mesma fila (as chamadas esperam umas pelas outras).
public final class SessionStore: @unchecked Sendable {
    public let root: URL
    private let safety: DataSafety?
    private let fileManager: FileManager
    private let lock = NSRecursiveLock()
    private var known: [UUID: Known] = [:]
    /// Eventos que saíram da lista.
    private var removed: Set<UUID> = []

    static let chunkSize = 50

    public init(root: URL, safety: DataSafety? = nil, fileManager: FileManager = .default) {
        self.root = root
        self.safety = safety
        self.fileManager = fileManager
    }

    /// O que está no disco agora, para gravar só o que mudar.
    private final class Known {
        var header: Data?
        var order: [String] = []
        var photos: [String: SessionPhoto] = [:]
        var choices: [String: PhotoChoice] = [:]
        /// Arquivo de análise em que está a análise que vale de cada foto.
        var analysisFile: [String: Int] = [:]
        /// Quantas fotos cada arquivo de análise tem (contando as que já não valem).
        var analysisSize: [Int: Int] = [:]
        var workFile: [String: Int] = [:]
        /// Fotos de arquivos que tiveram defeito: são gravadas de novo.
        var rewriteAnalysis: Set<String> = []
        var rewriteWork: Set<Int> = []
        var rewriteChoices = false

        var lastAnalysisFile: Int { analysisSize.keys.max() ?? 0 }
    }

    public func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func analysisFolder(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("analysis", isDirectory: true) }
    private func workFolder(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("work", isDirectory: true) }
    private static func name(_ number: Int) -> String { String(format: "%04ld.json", number) }

    // MARK: - Lista de eventos

    /// Os eventos sem as fotos, do mais novo para o mais antigo.
    public func loadIndex() -> [ImportSession] {
        guard let items = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let folders = items.filter { UUID(uuidString: $0.lastPathComponent) != nil }
        let found = Self.inParallel(folders) { [self] folder in loadHeader(in: folder) }
        return found.compactMap { $0 }.sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
    }

    private func loadHeader(in folder: URL) -> ImportSession? {
        let url = folder.appendingPathComponent("event.json")
        if let session = decodeHeader(url) { return session }
        let previous = folder.appendingPathComponent("event-previous.json")
        let recovered = decodeHeader(previous)
        guard fileManager.fileExists(atPath: url.path) || recovered == nil else { return recovered }
        let kept = safety?.setAside(url)
        safety?.report(DataProblem(what: recovered.map { tr("Evento \($0.eventName)") } ?? tr("Evento \(folder.lastPathComponent)"), recovered: recovered == nil ? 0 : 1, lost: recovered == nil ? 1 : 0, keptAt: kept))
        return recovered
    }

    private func decodeHeader(_ url: URL) -> ImportSession? {
        guard let data = try? Data(contentsOf: url), var session = try? DataCoding.decoder().decode(ImportSession.self, from: data) else { return nil }
        session.isLoaded = false
        return session
    }

    // MARK: - Abrir um evento

    /// O evento com todas as fotos (nil = não está no disco).
    public func load(_ id: UUID) -> ImportSession? {
        lock.lock(); defer { lock.unlock() }
        guard var session = loadHeader(in: folder(for: id)) else { return nil }
        let known = read(id, name: session.eventName)
        self.known[id] = known
        session.photos = known.order.compactMap { known.photos[$0] }
        session.isLoaded = true
        session.opened()
        session.refreshSummary()
        return session
    }

    /// O evento foi fechado: solta a memória das fotos dele.
    public func forget(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        known[id] = nil
    }

    private func read(_ id: UUID, name: String) -> Known {
        let folder = folder(for: id)
        let known = Known()
        known.header = try? Data(contentsOf: folder.appendingPathComponent("event.json"))
        var lost = 0
        var damaged: URL?

        // Análise (vários arquivos ao mesmo tempo; o mais novo vale).
        let analysisFiles = chunkFiles(analysisFolder(id))
        let analyses = Self.inParallel(analysisFiles) { file -> JSONList.Result<PhotoAnalysis>? in
            guard let data = try? Data(contentsOf: file.url) else { return nil }
            return JSONList.read(PhotoAnalysis.self, from: data, decoder: DataCoding.decoder())
        }
        for (file, result) in zip(analysisFiles, analyses) {
            guard let result else { lost += 1; continue }
            for analysis in result.items {
                known.photos[analysis.id, default: SessionPhoto(id: analysis.id)].analysis = analysis
                known.analysisFile[analysis.id] = file.number
            }
            known.analysisSize[file.number] = result.items.count
            if result.isDamaged {
                lost += result.lost
                damaged = safety?.setAside(file.url) ?? damaged
                known.rewriteAnalysis.formUnion(result.items.map(\.id))
                known.analysisSize[file.number] = nil
            }
        }

        // Seleção e pré-edição.
        let workFiles = chunkFiles(workFolder(id))
        let chunks = Self.inParallel(workFiles) { file -> WorkChunk? in
            guard let data = try? Data(contentsOf: file.url) else { return nil }
            return try? DataCoding.decoder().decode(WorkChunk.self, from: data)
        }
        var lostWork = false
        for (file, chunk) in zip(workFiles, chunks) {
            guard let chunk else {
                lostWork = true
                damaged = safety?.setAside(file.url) ?? damaged
                continue
            }
            for work in chunk.photos {
                var photo = known.photos[work.id] ?? SessionPhoto(id: work.id)
                work.apply(to: &photo, table: chunk.table)
                known.photos[work.id] = photo
                known.workFile[work.id] = file.number
            }
        }

        // O que você decidiu.
        if let choices = readChoices(folder, eventName: name) {
            known.choices = choices.values
            known.rewriteChoices = choices.wasDamaged
            for (photoID, choice) in choices.values {
                choice.apply(to: &known.photos[photoID, default: SessionPhoto(id: photoID)])
            }
        }

        // A ordem das fotos; as que só aparecem nos outros arquivos vão para o fim.
        var order = (try? Data(contentsOf: folder.appendingPathComponent("order.json"))).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let listed = Set(order)
        let extra = known.photos.keys.filter { !listed.contains($0) }
        if !extra.isEmpty {
            order += extra.sorted { lhs, rhs in
                let a = known.photos[lhs]?.analysis?.captureDate ?? .distantFuture
                let b = known.photos[rhs]?.analysis?.captureDate ?? .distantFuture
                return a == b ? lhs.localizedStandardCompare(rhs) == .orderedAscending : a < b
            }
        }
        for photoID in order where known.photos[photoID] == nil { known.photos[photoID] = SessionPhoto(id: photoID) }
        known.order = order

        if lost > 0 || lostWork {
            safety?.report(DataProblem(what: tr("Fotos do evento \(name)"), recovered: known.photos.count, lost: lost, keptAt: damaged))
        }
        return known
    }

    private func chunkFiles(_ folder: URL) -> [(url: URL, number: Int)] {
        let items = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { url -> (url: URL, number: Int)? in
            guard url.pathExtension == "json", let number = Int(url.deletingPathExtension().lastPathComponent) else { return nil }
            return (url, number)
        }.sorted { $0.number < $1.number }
    }

    private func readChoices(_ folder: URL, eventName: String) -> (values: [String: PhotoChoice], wasDamaged: Bool)? {
        func decode(_ url: URL) -> [String: PhotoChoice]? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return (try? DataCoding.decoder().decode([String: Lossy<PhotoChoice>].self, from: data))?.compactMapValues(\.value)
        }
        let url = folder.appendingPathComponent("choices.json")
        if let choices = decode(url) { return (choices, false) }
        let previous = decode(folder.appendingPathComponent("choices-previous.json"))
        guard fileManager.fileExists(atPath: url.path) else { return previous.map { ($0, true) } }
        let kept = safety?.setAside(url)
        safety?.report(DataProblem(what: tr("Escolhas do evento \(eventName)"), recovered: previous?.count ?? 0, lost: previous == nil ? 1 : 0, keptAt: kept))
        return (previous ?? [:], true)
    }

    // MARK: - Salvar

    /// Grava o que mudou. Se falhar no meio (disco cheio), o que já foi gravado
    /// vale, e a próxima vez grava o resto. Uma gravação que ainda estava na
    /// fila quando o evento saiu da lista não cria a pasta dele de novo.
    public func save(_ session: ImportSession) throws {
        lock.lock(); defer { lock.unlock() }
        guard !removed.contains(session.id) else { return }
        let folder = folder(for: session.id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var header = session
        if session.isLoaded {
            header.refreshSummary()
            let known = self.known[session.id] ?? read(session.id, name: session.eventName)
            self.known[session.id] = known
            try saveAnalyses(session, known)
            try saveWork(session, known)
            try saveChoices(session, known, folder: folder)
            let order = session.photos.map(\.id)
            if order != known.order || !fileManager.fileExists(atPath: folder.appendingPathComponent("order.json").path) {
                try JSONEncoder().encode(order).write(to: folder.appendingPathComponent("order.json"), options: .atomic)
                known.order = order
            }
        }
        header.photos = []
        header.isLoaded = false
        let data = try DataCoding.encoder().encode(header)
        if known[session.id]?.header != data {
            try writeKeepingPrevious(data, "event", in: folder)
            known[session.id]?.header = data
        }
    }

    private func saveAnalyses(_ session: ImportSession, _ known: Known) throws {
        var present = Set<String>()
        present.reserveCapacity(session.photos.count)
        var fresh: [PhotoAnalysis] = []
        var removed: [String] = []
        for photo in session.photos {
            present.insert(photo.id)
            let old = known.photos[photo.id]?.analysis
            guard let analysis = photo.analysis else {
                if old != nil { removed.append(photo.id) }
                continue
            }
            if known.rewriteAnalysis.contains(photo.id) || analysis != old {
                var analysis = analysis
                analysis.id = photo.id
                fresh.append(analysis)
            }
        }
        removed += known.analysisFile.keys.filter { !present.contains($0) }
        guard !fresh.isEmpty || !removed.isEmpty else { return }

        // Arquivos em que quase tudo já foi trocado: o que ainda vale vai junto
        // para um arquivo novo, e o antigo sai.
        var live: [Int: Int] = [:]
        let leaving = Set(fresh.map(\.id)).union(removed)
        for (photoID, file) in known.analysisFile where !leaving.contains(photoID) { live[file, default: 0] += 1 }
        let removedFiles = Set(removed.compactMap { known.analysisFile[$0] })
        let old = known.analysisSize.filter { file, size in
            let left = live[file] ?? 0
            return left * 2 < size || (removedFiles.contains(file) && left < size)
        }.keys
        if !old.isEmpty {
            let moving = Set(known.analysisFile.filter { old.contains($0.value) && !leaving.contains($0.key) }.keys)
            for photo in session.photos where moving.contains(photo.id) {
                if let analysis = photo.analysis { fresh.append(analysis) }
            }
        }

        let folder = analysisFolder(session.id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = DataCoding.encoder()
        for start in stride(from: 0, to: fresh.count, by: Self.chunkSize) {
            let group = Array(fresh[start..<min(start + Self.chunkSize, fresh.count)])
            let number = known.lastAnalysisFile + 1
            try encoder.encode(group).write(to: folder.appendingPathComponent(Self.name(number)), options: .atomic)
            known.analysisSize[number] = group.count
            for analysis in group {
                known.analysisFile[analysis.id] = number
                known.photos[analysis.id, default: SessionPhoto(id: analysis.id)].analysis = analysis
                known.rewriteAnalysis.remove(analysis.id)
            }
        }
        for photoID in removed {
            known.analysisFile[photoID] = nil
            known.photos[photoID]?.analysis = nil
            known.rewriteAnalysis.remove(photoID)
        }
        for file in old {
            try? fileManager.removeItem(at: folder.appendingPathComponent(Self.name(file)))
            known.analysisSize[file] = nil
        }
    }

    private func saveWork(_ session: ImportSession, _ known: Known) throws {
        var dirty = known.rewriteWork
        var filled: [Int: Int] = [:]
        for file in known.workFile.values { filled[file, default: 0] += 1 }
        var current = filled.keys.max() ?? 1
        var present = Set<String>()
        present.reserveCapacity(session.photos.count)
        var assigned: [String: Int] = [:]
        for photo in session.photos {
            present.insert(photo.id)
            if let file = known.workFile[photo.id] {
                if !dirty.contains(file), let old = known.photos[photo.id], !Self.sameWork(old, photo) { dirty.insert(file) }
            } else {
                if (filled[current] ?? 0) >= Self.chunkSize { current += 1 }
                filled[current, default: 0] += 1
                assigned[photo.id] = current
                dirty.insert(current)
            }
        }
        for (photoID, file) in known.workFile where !present.contains(photoID) { dirty.insert(file) }
        guard !dirty.isEmpty else { return }

        var groups: [Int: [SessionPhoto]] = [:]
        for photo in session.photos {
            guard let file = known.workFile[photo.id] ?? assigned[photo.id], dirty.contains(file) else { continue }
            groups[file, default: []].append(photo)
        }
        let folder = workFolder(session.id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = DataCoding.encoder()
        for file in dirty.sorted() {
            let url = folder.appendingPathComponent(Self.name(file))
            let photos = groups[file] ?? []
            if photos.isEmpty {
                try? fileManager.removeItem(at: url)
            } else {
                try encoder.encode(WorkChunk(photos)).write(to: url, options: .atomic)
            }
            for photo in photos {
                known.workFile[photo.id] = file
                Self.copyWork(from: photo, to: &known.photos[photo.id, default: SessionPhoto(id: photo.id)])
            }
            for (photoID, old) in known.workFile where old == file && !present.contains(photoID) {
                known.workFile[photoID] = nil
                known.photos[photoID] = nil
            }
            known.rewriteWork.remove(file)
        }
    }

    private static func sameWork(_ a: SessionPhoto, _ b: SessionPhoto) -> Bool {
        a.decision == b.decision && a.writtenSidecarHash == b.writtenSidecarHash && a.written == b.written && a.plan == b.plan
            && a.error == b.error && a.needsAnalysis == b.needsAnalysis && a.alternativeFile == b.alternativeFile
            && a.alternativeSidecarHash == b.alternativeSidecarHash && a.alternativeWritten == b.alternativeWritten
    }

    private static func copyWork(from photo: SessionPhoto, to known: inout SessionPhoto) {
        known.decision = photo.decision
        known.plan = photo.plan
        known.written = photo.written
        known.writtenSidecarHash = photo.writtenSidecarHash
        known.alternativeFile = photo.alternativeFile
        known.alternativeWritten = photo.alternativeWritten
        known.alternativeSidecarHash = photo.alternativeSidecarHash
        known.error = photo.error
        known.needsAnalysis = photo.needsAnalysis
    }

    private func saveChoices(_ session: ImportSession, _ known: Known, folder: URL) throws {
        var choices: [String: PhotoChoice] = [:]
        for photo in session.photos { if let choice = PhotoChoice(photo) { choices[photo.id] = choice } }
        guard choices != known.choices || known.rewriteChoices else { return }
        try writeKeepingPrevious(DataCoding.encoder().encode(choices), "choices", in: folder)
        known.choices = choices
        known.rewriteChoices = false
    }

    /// Grava guardando a versão anterior ao lado.
    private func writeKeepingPrevious(_ data: Data, _ name: String, in folder: URL) throws {
        let url = folder.appendingPathComponent("\(name).json")
        let fresh = folder.appendingPathComponent("\(name)-new.json")
        try data.write(to: fresh, options: .atomic)
        if fileManager.fileExists(atPath: url.path) {
            let previous = folder.appendingPathComponent("\(name)-previous.json")
            try? fileManager.removeItem(at: previous)
            try? fileManager.moveItem(at: url, to: previous)
            // Não deu para guardar a anterior: grava por cima mesmo assim.
            if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
        }
        try fileManager.moveItem(at: fresh, to: url)
    }

    // MARK: - Versões concluídas

    func versionsFolder(of id: UUID) -> URL { folder(for: id).appendingPathComponent("versions", isDirectory: true) }

    private func versionFile(_ version: UUID, of id: UUID) -> URL {
        versionsFolder(of: id).appendingPathComponent("\(version.uuidString).json")
    }

    /// Guarda o evento como ele está agora. Nada mais no app mexe nesse arquivo.
    public func saveVersion(_ version: UUID, of session: ImportSession) throws {
        lock.lock(); defer { lock.unlock() }
        guard session.isLoaded, !removed.contains(session.id) else { throw CocoaError(.fileNoSuchFile) }
        let url = versionFile(version, of: session.id)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try DataCoding.encoder().encode(ConcludedFile(session)).write(to: url, options: .atomic)
    }

    /// Uma versão concluída (nil = o arquivo não abriu).
    public func loadVersion(_ version: UUID, of id: UUID) -> EventVersion? {
        guard let data = try? Data(contentsOf: versionFile(version, of: id)) else { return nil }
        return (try? DataCoding.decoder().decode(ConcludedFile.self, from: data))?.version
    }

    public func deleteVersion(_ version: UUID, of id: UUID) {
        try? fileManager.removeItem(at: versionFile(version, of: id))
    }

    // MARK: - Remover

    /// Tira o evento do app. Com `keepingIn`, a pasta dele vai para lá (dá para
    /// voltar atrás com `restore`).
    public func delete(_ id: UUID, keepingIn trash: URL? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        known[id] = nil
        let folder = folder(for: id)
        if fileManager.fileExists(atPath: folder.path) {
            if let trash {
                try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
                let target = trash.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
                if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
                try fileManager.moveItem(at: folder, to: target)
                // A data da pasta passa a ser a de quando ela saiu (para a limpeza).
                try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
            } else {
                try fileManager.removeItem(at: folder)
            }
        }
        removed.insert(id)
        try? fileManager.removeItem(at: legacyFile(id))
    }

    /// Traz de volta um evento tirado com `delete(_:keepingIn:)`. Devolve o
    /// evento sem as fotos.
    public func restore(_ id: UUID, from trash: URL) throws -> ImportSession? {
        lock.lock(); defer { lock.unlock() }
        let source = trash.appendingPathComponent(id.uuidString, isDirectory: true)
        guard fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: folder(for: id).path) else { return nil }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.moveItem(at: source, to: folder(for: id))
        removed.remove(id)
        known[id] = nil
        return loadHeader(in: folder(for: id))
    }

    // MARK: - Eventos das versões antigas (até a 0.10)

    private func legacyFile(_ id: UUID) -> URL { root.appendingPathComponent("\(id.uuidString).json") }

    /// Eventos guardados num arquivo só, que ainda não foram passados para o
    /// formato novo (do arquivo mais novo para o mais antigo).
    public func legacyEvents() -> [UUID] {
        guard let items = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        return items.compactMap { url -> (UUID, Date)? in
            guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (id, date ?? .distantPast)
        }.sorted { ($0.1, $0.0.uuidString) > ($1.1, $1.0.uuidString) }.map(\.0)
    }

    /// Passa um evento antigo para o formato novo, confere, e guarda o arquivo
    /// original em `backup`. Devolve o evento sem as fotos.
    /// - Parameters:
    ///   - isLate: tudo já tinha passado para o formato novo, e a versão anterior
    ///     gravou o arquivo antigo de novo. Vale o que foi gravado por último, e o
    ///     outro também fica em `backup`.
    ///   - prepare: acertos no evento antes de gravar.
    public func convertLegacy(_ id: UUID, backup: URL, isLate: Bool = false, prepare: (inout ImportSession) -> Void = { _ in }) -> ImportSession? {
        lock.lock(); defer { lock.unlock() }
        let url = legacyFile(id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard var session = try? DataCoding.decoder().decode(ImportSession.self, from: data) else {
            let kept = safety?.setAside(url)
            safety?.report(DataProblem(what: tr("Evento \(id.uuidString)"), recovered: 0, lost: 1, keptAt: kept))
            return nil
        }
        if isLate, let current = load(id), !current.photos.isEmpty || session.photos.isEmpty {
            known[id] = nil
            do {
                if savedAt(id) >= modified(url) {
                    try keep(url, in: backup)
                    return current.withoutPhotos
                }
                try keep(folder(for: id), in: backup)
            } catch {
                return nil
            }
        }
        prepare(&session)
        do {
            // Uma conversão que parou no meio começa de novo.
            known[id] = nil
            try? fileManager.removeItem(at: folder(for: id))
            try save(session)
            known[id] = nil
            guard let saved = load(id), saved.photos == session.photos.map(Self.normalized) else {
                try? fileManager.removeItem(at: folder(for: id))
                known[id] = nil
                return nil
            }
            known[id] = nil
            try keep(url, in: backup)
            return saved.withoutPhotos
        } catch {
            known[id] = nil
            try? fileManager.removeItem(at: folder(for: id))
            return nil
        }
    }

    /// Guarda sem trocar o que já está lá: "nome.json", "nome 2.json"…
    private func keep(_ item: URL, in backup: URL) throws {
        try fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
        let name = item.deletingPathExtension().lastPathComponent, type = item.pathExtension
        var target = backup.appendingPathComponent(item.lastPathComponent), number = 2
        while fileManager.fileExists(atPath: target.path) {
            target = backup.appendingPathComponent("\(name) \(number)" + (type.isEmpty ? "" : ".\(type)"))
            number += 1
        }
        try fileManager.moveItem(at: item, to: target)
    }

    private func modified(_ url: URL) -> Date {
        ((try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantPast
    }

    /// Quando o evento foi gravado pela última vez no formato novo.
    private func savedAt(_ id: UUID) -> Date {
        ["event", "choices"].map { modified(folder(for: id).appendingPathComponent("\($0).json")) }.max() ?? .distantPast
    }

    /// O nome da foto e o da análise são sempre o mesmo no formato novo.
    private static func normalized(_ photo: SessionPhoto) -> SessionPhoto {
        guard photo.analysis != nil, photo.analysis?.id != photo.id else { return photo }
        var photo = photo
        let id = photo.id
        photo.analysis?.id = id
        return photo
    }

    // MARK: - Apoio

    /// Faz a mesma conta para vários arquivos ao mesmo tempo, na ordem.
    private static func inParallel<Item, Value>(_ items: [Item], _ work: @escaping (Item) -> Value) -> [Value] {
        guard items.count > 1 else { return items.map(work) }
        let results = ParallelResults<Value>(count: items.count)
        DispatchQueue.concurrentPerform(iterations: items.count) { index in
            results.set(index, work(items[index]))
        }
        return results.values()
    }
}

private final class ParallelResults<Value>: @unchecked Sendable {
    private var storage: [Value?]
    private let lock = NSLock()

    init(count: Int) { storage = Array(repeating: nil, count: count) }

    func set(_ index: Int, _ value: Value) {
        lock.lock(); defer { lock.unlock() }
        storage[index] = value
    }

    func values() -> [Value] { storage.compactMap { $0 } }
}
