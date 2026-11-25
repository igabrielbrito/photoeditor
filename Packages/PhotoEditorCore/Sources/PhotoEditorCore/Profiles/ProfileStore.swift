import Foundation

/// Guarda perfis, presets e exemplos em disco:
///
///     <raiz>/
///       <id do perfil>/
///         profile.json
///         examples.json
///         Presets/*.xmp
public final class ProfileStore {
    public let root: URL
    private let fileManager: FileManager

    public init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public func presetsFolder(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("Presets", isDirectory: true)
    }

    // MARK: - Perfis

    public func loadAll() -> [Profile] {
        guard let folders = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let decoder = Self.makeDecoder()
        return folders.compactMap { folder -> Profile? in
            let url = folder.appendingPathComponent("profile.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(Profile.self, from: data)
        }.sorted { $0.createdAt < $1.createdAt }
    }

    public func save(_ profile: Profile) throws {
        let folder = folder(for: profile.id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.makeEncoder().encode(profile).write(to: folder.appendingPathComponent("profile.json"), options: .atomic)
    }

    public func delete(_ id: UUID) throws {
        let folder = folder(for: id)
        if fileManager.fileExists(atPath: folder.path) {
            try fileManager.removeItem(at: folder)
        }
    }

    /// Garante que exista ao menos um perfil.
    public func loadOrCreateDefault() -> [Profile] {
        let profiles = loadAll()
        if !profiles.isEmpty { return profiles }
        let profile = Profile.makeDefault()
        try? save(profile)
        return [profile]
    }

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

    public func loadExamples(for id: UUID) -> [ExampleRecord] {
        let url = folder(for: id).appendingPathComponent("examples.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? Self.makeDecoder().decode([ExampleRecord].self, from: data)) ?? []
    }

    public func saveExamples(_ examples: [ExampleRecord], for id: UUID) throws {
        let folder = folder(for: id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(examples).write(to: folder.appendingPathComponent("examples.json"), options: .atomic)
    }

    // MARK: - Modelo treinado e relatório

    public func loadModel(for id: UUID) -> TrainedModel? {
        let url = folder(for: id).appendingPathComponent("model.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.makeDecoder().decode(TrainedModel.self, from: data)
    }

    public func saveModel(_ model: TrainedModel?, for id: UUID) throws {
        let url = folder(for: id).appendingPathComponent("model.json")
        guard let model else {
            try? fileManager.removeItem(at: url)
            return
        }
        try fileManager.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(model).write(to: url, options: .atomic)
    }

    // MARK: - Revisões (manter/rejeitar)

    public func loadFeedback(for id: UUID) -> [CullFeedback] {
        let url = folder(for: id).appendingPathComponent("cull-feedback.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? Self.makeDecoder().decode([CullFeedback].self, from: data)) ?? []
    }

    public func saveFeedback(_ feedback: [CullFeedback], for id: UUID) throws {
        let url = folder(for: id).appendingPathComponent("cull-feedback.json")
        try fileManager.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(feedback).write(to: url, options: .atomic)
    }

    public func loadCorrector(for id: UUID) -> ResidualCorrector? {
        let url = folder(for: id).appendingPathComponent("corrector.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.makeDecoder().decode(ResidualCorrector.self, from: data)
    }

    public func saveCorrector(_ corrector: ResidualCorrector?, for id: UUID) throws {
        let url = folder(for: id).appendingPathComponent("corrector.json")
        guard let corrector else {
            try? fileManager.removeItem(at: url)
            return
        }
        try fileManager.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(corrector).write(to: url, options: .atomic)
    }

    public func loadReport(for id: UUID) -> LearningReport? {
        let url = folder(for: id).appendingPathComponent("report.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.makeDecoder().decode(LearningReport.self, from: data)
    }

    public func saveReport(_ report: LearningReport?, for id: UUID) throws {
        let url = folder(for: id).appendingPathComponent("report.json")
        guard let report else {
            try? fileManager.removeItem(at: url)
            return
        }
        try fileManager.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        try Self.makeEncoder().encode(report).write(to: url, options: .atomic)
    }

    /// Acrescenta exemplos, substituindo os que tiverem o mesmo id.
    @discardableResult
    public func addExamples(_ new: [ExampleRecord], to id: UUID) throws -> Int {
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
}
