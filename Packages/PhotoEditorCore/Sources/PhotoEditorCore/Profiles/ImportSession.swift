import Foundation

/// Uma foto dentro de uma sessão de importação.
public struct SessionPhoto: Identifiable, Equatable, Codable, Sendable {
    /// Nome do arquivo na pasta do evento.
    public var id: String
    public var analysis: PhotoAnalysis?
    public var decision: CullDecision?
    public var plan: EditPlan?
    /// Decisão manual na revisão (tem prioridade sobre a automática).
    public var override: Verdict?
    /// Hash do último sidecar que o app gravou (para não sobrescrever edições suas).
    public var writtenSidecarHash: String?
    public var error: String?

    public init(id: String, analysis: PhotoAnalysis? = nil, decision: CullDecision? = nil, plan: EditPlan? = nil, override: Verdict? = nil, writtenSidecarHash: String? = nil, error: String? = nil) {
        self.id = id
        self.analysis = analysis
        self.decision = decision
        self.plan = plan
        self.override = override
        self.writtenSidecarHash = writtenSidecarHash
        self.error = error
    }

    public var verdict: Verdict { override ?? decision?.verdict ?? .keep }

    /// Decisão efetiva, já considerando a escolha manual.
    public var effectiveDecision: CullDecision? {
        guard var decision else {
            guard let override else { return nil }
            return CullDecision(verdict: override)
        }
        if let override {
            decision.verdict = override
            if override == .keep {
                decision.flags += decision.rejectReasons
                decision.rejectReasons = []
            }
        }
        return decision
    }
}

/// Uma importação: um cartão (ou pasta) → uma pasta de evento.
public struct ImportSession: Identifiable, Equatable, Codable, Sendable {
    public enum Status: String, Codable, Sendable {
        case copying
        case analyzing
        case ready
        case failed
    }

    public var id: UUID
    public var eventName: String
    public var folderPath: String
    public var profileID: UUID
    public var createdAt: Date
    public var eventDate: Date
    public var status: Status
    public var photos: [SessionPhoto]
    /// Pasta de exportação criada (ex.: no Google Drive).
    public var exportFolderPath: String?

    public init(id: UUID = UUID(), eventName: String, folderPath: String, profileID: UUID, createdAt: Date = Date(), eventDate: Date, status: Status = .copying, photos: [SessionPhoto] = [], exportFolderPath: String? = nil) {
        self.id = id
        self.eventName = eventName
        self.folderPath = folderPath
        self.profileID = profileID
        self.createdAt = createdAt
        self.eventDate = eventDate
        self.status = status
        self.photos = photos
        self.exportFolderPath = exportFolderPath
    }

    public var folderURL: URL { URL(fileURLWithPath: folderPath, isDirectory: true) }

    public var keptCount: Int { photos.filter { $0.verdict == .keep }.count }
    public var rejectedCount: Int { photos.filter { $0.verdict == .reject }.count }

    public func count(of reason: CullReason) -> Int {
        photos.filter { $0.effectiveDecision?.allReasons.contains(reason) ?? false }.count
    }
}

/// Lê e grava sessões em `<raiz>/<id>.json`.
public final class SessionStore {
    public let root: URL
    private let fileManager: FileManager

    public init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
    }

    public func save(_ session: ImportSession) throws {
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(session).write(to: root.appendingPathComponent("\(session.id.uuidString).json"), options: .atomic)
    }

    public func loadAll() -> [ImportSession] {
        guard let files = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(ImportSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func delete(_ id: UUID) {
        try? fileManager.removeItem(at: root.appendingPathComponent("\(id.uuidString).json"))
    }
}
