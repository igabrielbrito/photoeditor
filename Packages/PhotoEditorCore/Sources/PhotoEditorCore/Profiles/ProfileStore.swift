import Foundation

/// O que há nos exemplos de um perfil, sem abrir todos eles.
public struct ExamplesInfo: Codable, Equatable, Sendable {
    public var count: Int
    /// Correções que ainda valem só para o evento delas, por evento (nil = resumo antigo).
    public var onlyInEvent: [UUID: Int]?
    public var cameras: [CameraCount]
    /// Quantos exemplos vieram de cada conta de impressão digital (nil = resumo antigo).
    public var prints: [Int: Int]?

    public init(_ examples: [ExampleRecord]) {
        count = examples.count
        onlyInEvent = Dictionary(examples.filter { !$0.teachesProfile }.compactMap { $0.sessionID }.map { ($0, 1) }, uniquingKeysWith: +)
        prints = Dictionary(examples.compactMap { $0.featurePrint.isEmpty ? nil : ($0.knownPrintRevision, 1) }, uniquingKeysWith: +)
        cameras = CameraCount.merged([examples.map { CameraCount(identity: $0.camera, count: 1) }])
    }

    /// Quantos ensinam o perfil.
    public var teaching: Int { count - (onlyInEvent ?? [:]).values.reduce(0, +) }
}

/// Guarda perfis, presets e o que o app aprendeu em disco:
///
///     <raiz>/
///       <id do perfil>/
///         profile.json
///         Presets/*.xmp
///         examples.json          fotos que você editou
///         Reviews/<evento>.json  fotos que você revisou
///         selection.json, model.json, corrector.json, report.json
///                                resultado dos treinos (dá para refazer)
///
/// Um arquivo com defeito nunca é apagado nem gravado por cima: ele é
/// separado, o que dá para ler é aproveitado, e o que falta vem da cópia de
/// segurança mais nova.
public final class ProfileStore: @unchecked Sendable {
    public let root: URL
    private let fileManager: FileManager
    private let safety: DataSafety?
    private let lock = NSRecursiveLock()
    private var recentExamples: (id: UUID, examples: [ExampleRecord])?

    public init(root: URL, safety: DataSafety? = nil, fileManager: FileManager = .default) {
        self.root = root
        self.safety = safety
        self.fileManager = fileManager
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder { DataCoding.decoder() }

    public func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public func presetsFolder(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("Presets", isDirectory: true)
    }

    // MARK: - Perfis

    public func loadAll() -> [Profile] {
        profileFolders().compactMap(loadProfile).sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    private func profileFolders() -> [URL] {
        let items = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.filter { UUID(uuidString: $0.lastPathComponent) != nil }
    }

    private func loadProfile(_ folder: URL) -> Profile? {
        guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
        let url = folder.appendingPathComponent("profile.json")
        let decoder = Self.makeDecoder()
        if let data = try? Data(contentsOf: url), var profile = try? decoder.decode(Profile.self, from: data) {
            profile.id = id
            return profile
        }
        // Com defeito (ou sumiu): a cópia de segurança, senão um perfil novo no
        // lugar, com os presets e os exemplos que estão na pasta.
        let hadFile = fileManager.fileExists(atPath: url.path)
        guard hadFile || fileManager.fileExists(atPath: presetsFolder(for: id).path) || fileManager.fileExists(atPath: folder.appendingPathComponent("examples.json").path) else { return nil }
        let backup = safety?.latestBackup(of: "\(id.uuidString)/profile.json")
        var restored = backup.flatMap { try? decoder.decode(Profile.self, from: $0.data) }
        restored?.id = id
        let profile = restored ?? Profile(id: id, name: tr("Perfil recuperado"))
        let kept = hadFile ? safety?.setAside(url) : nil
        safety?.report(DataProblem(what: tr("Perfil \(profile.name)"), recovered: restored == nil ? 0 : 1, lost: restored == nil ? 1 : 0, restoredFrom: restored == nil ? nil : backup?.date, keptAt: kept))
        try? save(profile)
        return profile
    }

    public func save(_ profile: Profile) throws {
        try fileManager.createDirectory(at: folder(for: profile.id), withIntermediateDirectories: true)
        try write(Self.makeEncoder().encode(profile), "profile.json", for: profile.id)
    }

    /// Tira o perfil do app. Com `keepingIn`, a pasta dele vai para lá (dá para
    /// voltar atrás com `restore`).
    public func delete(_ id: UUID, keepingIn trash: URL? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        if recentExamples?.id == id { recentExamples = nil }
        let folder = folder(for: id)
        guard fileManager.fileExists(atPath: folder.path) else { return }
        guard let trash else {
            try fileManager.removeItem(at: folder)
            return
        }
        try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
        let target = trash.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
        try fileManager.moveItem(at: folder, to: target)
    }

    /// Traz de volta um perfil tirado com `delete(_:keepingIn:)`.
    public func restore(_ id: UUID, from trash: URL) throws -> Profile? {
        lock.lock(); defer { lock.unlock() }
        let source = trash.appendingPathComponent(id.uuidString, isDirectory: true)
        guard fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: folder(for: id).path) else { return nil }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.moveItem(at: source, to: folder(for: id))
        return loadProfile(folder(for: id))
    }

    /// Garante que exista ao menos um perfil.
    public func loadOrCreateDefault() -> [Profile] {
        let profiles = loadAll()
        if !profiles.isEmpty { return profiles }
        let profile = Profile.makeDefault()
        try? save(profile)
        return [profile]
    }

    // MARK: - Arquivos

    /// Não cria a pasta do perfil: um trabalho que termina depois de ele ser
    /// apagado não pode trazê-la de volta, vazia, no lugar da que o ⌘Z restaura.
    private func write(_ data: Data, _ name: String, for id: UUID) throws {
        try data.write(to: folder(for: id).appendingPathComponent(name), options: .atomic)
    }

    private func read<Value: Decodable>(_ type: Value.Type, _ name: String, for id: UUID) -> Value? {
        guard let data = try? Data(contentsOf: folder(for: id).appendingPathComponent(name)) else { return nil }
        return try? Self.makeDecoder().decode(type, from: data)
    }

    /// Grava (ou apaga, com nil) um resultado que dá para refazer.
    private func writeResult<Value: Encodable>(_ value: Value?, _ name: String, for id: UUID) throws {
        guard let value else {
            try? fileManager.removeItem(at: folder(for: id).appendingPathComponent(name))
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try write(encoder.encode(value), name, for: id)
    }

    private func name(of id: UUID) -> String { read(Profile.self, "profile.json", for: id)?.name ?? tr("sem nome") }

    // MARK: - Presets

    public func loadPresets(for id: UUID) -> [LightroomPreset] {
        let folder = presetsFolder(for: id)
        guard let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.pathExtension.lowercased() == "xmp" }
            .compactMap { url -> LightroomPreset? in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return try? LightroomPreset.parse(text, fileName: url.lastPathComponent)
            }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    public struct PresetImportResult: Equatable {
        public var imported: [LightroomPreset]
        public var skipped: [String]
    }

    /// Copia presets (arquivos `.xmp` ou pastas com eles) para o perfil.
    public func importPresets(from urls: [URL], into id: UUID) throws -> PresetImportResult {
        let destination = presetsFolder(for: id)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        var result = PresetImportResult(imported: [], skipped: [])
        for file in Self.expandXMPFiles(urls, fileManager: fileManager) {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                result.skipped.append(file.lastPathComponent)
                continue
            }
            do {
                let preset = try LightroomPreset.parse(text, fileName: file.lastPathComponent)
                let safeName = EventNaming.sanitize(file.deletingPathExtension().lastPathComponent)
                let target = destination.appendingPathComponent("\(safeName).xmp")
                if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
                try text.write(to: target, atomically: true, encoding: .utf8)
                result.imported.append(preset)
            } catch {
                result.skipped.append(file.lastPathComponent)
            }
        }
        return result
    }

    public func removePreset(fileName: String, from id: UUID) throws {
        let url = presetsFolder(for: id).appendingPathComponent(fileName)
        if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
    }

    static func expandXMPFiles(_ urls: [URL], fileManager: FileManager) -> [URL] {
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for case let child as URL in enumerator where child.pathExtension.lowercased() == "xmp" {
                    files.append(child)
                }
            } else if url.pathExtension.lowercased() == "xmp" {
                files.append(url)
            }
        }
        return files
    }

    // MARK: - Exemplos

    private static let examplesFile = "examples.json"
    private static let examplesInfoFile = "examples-info.json"

    public func loadExamples(for id: UUID) -> [ExampleRecord] {
        lock.lock(); defer { lock.unlock() }
        if let recent = recentExamples, recent.id == id { return recent.examples }
        let url = folder(for: id).appendingPathComponent(Self.examplesFile)
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = Self.makeDecoder()
        let result = JSONList.read(ExampleRecord.self, from: data, decoder: decoder)
        var examples = result.items
        if result.isDamaged {
            // O que se perdeu volta da cópia de segurança mais nova.
            var from: Date?
            if let backup = safety?.latestBackup(of: "\(id.uuidString)/\(Self.examplesFile)") {
                let known = Set(examples.map(\.id))
                let missing = JSONList.read(ExampleRecord.self, from: backup.data, decoder: decoder).items.filter { !known.contains($0.id) }
                if !missing.isEmpty { from = backup.date }
                examples += missing
            }
            let kept = safety?.setAside(url)
            safety?.report(DataProblem(what: tr("Exemplos do perfil \(name(of: id))"), recovered: examples.count, lost: result.lost, restoredFrom: from, keptAt: kept))
            // Só grava por cima se o original ficou guardado.
            if safety == nil || kept != nil { try? saveExamples(examples, for: id) }
        }
        recentExamples = (id, examples)
        return examples
    }

    public func saveExamples(_ examples: [ExampleRecord], for id: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        let encoder = DataCoding.encoder()
        try write(encoder.encode(examples), Self.examplesFile, for: id)
        recentExamples = (id, examples)
        try? write(encoder.encode(ExamplesInfo(examples)), Self.examplesInfoFile, for: id)
    }

    /// Quantos exemplos o perfil tem e de quais câmeras (sem abrir todos).
    public func examplesInfo(for id: UUID) -> ExamplesInfo {
        if let info = read(ExamplesInfo.self, Self.examplesInfoFile, for: id), info.prints != nil, info.onlyInEvent != nil { return info }
        let info = ExamplesInfo(loadExamples(for: id))
        if info.count > 0, let data = try? DataCoding.encoder().encode(info) { try? write(data, Self.examplesInfoFile, for: id) }
        return info
    }

    /// Solta a memória dos exemplos abertos há pouco.
    public func releaseCaches() {
        lock.lock(); defer { lock.unlock() }
        recentExamples = nil
    }

    /// Acrescenta exemplos, substituindo os que tiverem o mesmo id.
    @discardableResult
    public func addExamples(_ new: [ExampleRecord], to id: UUID) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        var examples = loadExamples(for: id)
        var index: [String: Int] = [:]
        for (position, example) in examples.enumerated() { index[example.id] = position }
        for example in new {
            if let position = index[example.id] {
                examples[position] = example
            } else {
                index[example.id] = examples.count
                examples.append(example)
            }
        }
        try saveExamples(examples, for: id)
        return examples.count
    }

    /// Troca a impressão digital de alguns exemplos (id → a nova).
    public func updatePrints(_ prints: [String: [Float]], revision: Int, for id: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        var examples = loadExamples(for: id)
        for index in examples.indices {
            guard let print = prints[examples[index].id] else { continue }
            examples[index].featurePrint = print
            examples[index].printRevision = revision
        }
        try saveExamples(examples, for: id)
    }

    /// Muda para quem valem as correções de um evento. Devolve quantas mudaram.
    @discardableResult
    public func setExamplesScope(_ scope: LearningScope, of event: UUID, for id: UUID) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        var examples = loadExamples(for: id)
        var changed = 0
        for index in examples.indices where examples[index].sessionID == event && (examples[index].scope ?? .profile) != scope {
            examples[index].scope = scope
            changed += 1
        }
        if changed > 0 { try saveExamples(examples, for: id) }
        return changed
    }

    // MARK: - O que você ensinou num evento

    /// Põe no perfil do evento o que você ensinou nele: as revisões e as
    /// correções que ainda não ensinam nenhum perfil (as que já ensinam um
    /// continuam lá quando o evento vai para outro).
    /// - Parameters:
    ///   - id: o perfil do evento. nil = ele foi apagado: as revisões só saem
    ///     dos outros, porque o evento sabe refazê-las.
    ///   - scope: para quem valem as correções do evento, pela sua última resposta.
    ///   - all: todos os perfis.
    /// - Returns: os perfis que mudaram.
    public func collectLessons(of event: UUID, to id: UUID?, scope: LearningScope, from all: [UUID]) -> Set<UUID> {
        var changed = Set<UUID>()
        for other in all where other != id {
            guard let reviews = loadReviews(of: event, for: other) else { continue }
            if let id, loadReviews(of: event, for: id) == nil, (try? saveReviews(reviews, for: id)) == nil { continue }
            removeReviews(of: event, for: other)
            changed.formUnion([other, id].compactMap { $0 })
        }
        guard let id else { return changed }
        for profile in all where (try? collectExamples(of: event, from: profile, to: id, scope: scope)) == true { changed.formUnion([profile, id]) }
        return changed
    }

    /// - Returns: true = alguma mudou de lugar ou de resposta.
    private func collectExamples(of event: UUID, from old: UUID, to new: UUID, scope: LearningScope) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard examplesInfo(for: old).onlyInEvent?[event] != nil else { return false }
        let examples = loadExamples(for: old)
        var waiting = examples.filter { $0.sessionID == event && !$0.teachesProfile }
        guard old != new || waiting.contains(where: { $0.scope != scope }) else { return false }
        for index in waiting.indices { waiting[index].scope = scope }
        try addExamples(waiting, to: new)
        if old != new {
            let ids = Set(waiting.map(\.id))
            try saveExamples(examples.filter { !ids.contains($0.id) }, for: old)
        }
        return true
    }

    // MARK: - Perfil a partir de outro

    /// Copia para um perfil novo os presets e tudo o que o outro aprendeu. O
    /// outro não muda.
    /// - Parameter event: o que este evento ensinou não é copiado: vai junto com ele (ver `collectLessons`).
    public func copyKnowledge(from old: UUID, to new: UUID, without event: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        let presets = presetsFolder(for: old)
        if fileManager.fileExists(atPath: presets.path) { _ = try importPresets(from: [presets], into: new) }
        let examples = loadExamples(for: old).filter { $0.teachesProfile }
        if !examples.isEmpty { try saveExamples(examples, for: new) }
        try saveModel(loadModel(for: old), for: new)
        try saveCorrector(loadCorrector(for: old), for: new)
        try saveReport(loadReport(for: old), for: new)
        // As revisões dos outros eventos continuam sendo do perfil antigo; aqui
        // fica uma cópia, com outro nome, que não muda com eles.
        for reviews in loadReviews(for: old).teaching(nil) where reviews.id != event {
            var copy = reviews
            copy.id = UUID()
            try saveReviews(copy, for: new)
        }
    }

    // MARK: - Modelo treinado e relatório

    public func loadModel(for id: UUID) -> TrainedModel? { read(TrainedModel.self, "model.json", for: id) }
    public func saveModel(_ model: TrainedModel?, for id: UUID) throws { try writeResult(model, "model.json", for: id) }

    public func loadCorrector(for id: UUID) -> ResidualCorrector? { read(ResidualCorrector.self, "corrector.json", for: id) }
    public func saveCorrector(_ corrector: ResidualCorrector?, for id: UUID) throws { try writeResult(corrector, "corrector.json", for: id) }

    public func loadReport(for id: UUID) -> LearningReport? { read(LearningReport.self, "report.json", for: id) }
    public func saveReport(_ report: LearningReport?, for id: UUID) throws { try writeResult(report, "report.json", for: id) }

    public func loadSelection(for id: UUID) -> SelectionTraining? { read(SelectionTraining.self, "selection.json", for: id) }
    public func saveSelection(_ training: SelectionTraining?, for id: UUID) throws { try writeResult(training, "selection.json", for: id) }

    // MARK: - Revisões (manter/rejeitar)

    private func reviewsFolder(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("Reviews", isDirectory: true) }
    private func reviewsFile(_ event: UUID, _ id: UUID) -> URL { reviewsFolder(id).appendingPathComponent("\(event.uuidString).json") }

    /// As suas revisões de todos os eventos do perfil.
    public func loadReviews(for id: UUID) -> [EventReviews] {
        reviewedEvents(in: id).sorted { $0.uuidString < $1.uuidString }.compactMap { loadReviews(of: $0, for: id) }
    }

    private func reviewedEvents(in id: UUID) -> [UUID] {
        let items = (try? fileManager.contentsOfDirectory(at: reviewsFolder(id), includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "json" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    /// Eventos com alguma coisa guardada aqui que vai com eles se trocarem de
    /// perfil (ver `collectLessons`).
    public func eventsWithLessons(in id: UUID) -> Set<UUID> {
        Set(reviewedEvents(in: id)).union((examplesInfo(for: id).onlyInEvent ?? [:]).keys)
    }

    /// As suas revisões de um evento.
    public func loadReviews(of event: UUID, for id: UUID) -> EventReviews? {
        let url = reviewsFile(event, id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let reviews = try? Self.makeDecoder().decode(EventReviews.self, from: data) { return reviews }
        // O evento, se ainda estiver no app, refaz o arquivo.
        let backup = safety?.latestBackup(of: "\(id.uuidString)/Reviews/\(url.lastPathComponent)")
        let restored = backup.flatMap { try? Self.makeDecoder().decode(EventReviews.self, from: $0.data) }
        let kept = safety?.setAside(url)
        safety?.report(DataProblem(what: tr("Revisões de um evento do perfil \(name(of: id))"), recovered: restored?.photos.count ?? 0, lost: restored == nil ? 1 : 0, restoredFrom: restored == nil ? nil : backup?.date, keptAt: kept))
        if let restored { try? saveReviews(restored, for: id) }
        return restored
    }

    /// Guarda as revisões de um evento (sem nenhuma foto, tira o arquivo).
    public func saveReviews(_ reviews: EventReviews, for id: UUID) throws {
        guard !reviews.photos.isEmpty else {
            removeReviews(of: reviews.id, for: id)
            return
        }
        // Sem a pasta do perfil (apagado), a gravação dá erro em vez de criar outra (ver `write`).
        try? fileManager.createDirectory(at: reviewsFolder(id), withIntermediateDirectories: false)
        try DataCoding.encoder().encode(reviews).write(to: reviewsFile(reviews.id, id), options: .atomic)
    }

    public func removeReviews(of event: UUID, for id: UUID) {
        try? fileManager.removeItem(at: reviewsFile(event, id))
    }

    /// Esquece todas as revisões do perfil e o que foi aprendido com elas.
    public func removeAllReviews(for id: UUID) {
        try? fileManager.removeItem(at: reviewsFolder(id))
        try? fileManager.removeItem(at: folder(for: id).appendingPathComponent("selection.json"))
        try? fileManager.removeItem(at: legacyFeedbackFile(id))
    }

    // MARK: Até a 0.10

    private func legacyFeedbackFile(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("cull-feedback.json") }

    /// Revisões guardadas pelas versões antigas (uma lista só por perfil).
    public func loadLegacyFeedback(for id: UUID) -> [CullFeedback] {
        guard let data = try? Data(contentsOf: legacyFeedbackFile(id)) else { return [] }
        return JSONList.read(CullFeedback.self, from: data, decoder: Self.makeDecoder()).items
    }

    /// As revisões antigas já foram passadas para o formato novo.
    public func removeLegacyFeedback(for id: UUID) { try? fileManager.removeItem(at: legacyFeedbackFile(id)) }
}
