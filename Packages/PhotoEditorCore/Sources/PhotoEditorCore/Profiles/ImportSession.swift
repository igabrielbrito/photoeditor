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
    /// Versão escolhida por você na revisão (mantida quando o evento é reprocessado).
    public var preferredVersion: EditAlternative.Reason?
    /// Cópia do arquivo criada com a versão alternativa (ex.: IMG_1234-PB.CR2).
    public var alternativeFile: String?
    /// Hash do sidecar gravado na cópia.
    public var alternativeSidecarHash: String?
    /// O que o app gravou no XMP (para reconhecer depois o que você mudou no Lightroom).
    public var written: WrittenSidecar?
    /// O mesmo, para a cópia com a versão alternativa.
    public var alternativeWritten: WrittenSidecar?

    public init(id: String, analysis: PhotoAnalysis? = nil, decision: CullDecision? = nil, plan: EditPlan? = nil, override: Verdict? = nil, writtenSidecarHash: String? = nil, error: String? = nil, preferredVersion: EditAlternative.Reason? = nil, alternativeFile: String? = nil, alternativeSidecarHash: String? = nil) {
        self.id = id
        self.analysis = analysis
        self.decision = decision
        self.plan = plan
        self.override = override
        self.writtenSidecarHash = writtenSidecarHash
        self.error = error
        self.preferredVersion = preferredVersion
        self.alternativeFile = alternativeFile
        self.alternativeSidecarHash = alternativeSidecarHash
    }

    /// Aplica um plano novo respeitando a versão que você escolheu antes.
    public mutating func setPlan(_ newPlan: EditPlan?) {
        var plan = newPlan
        if let preferredVersion, var current = plan,
           let alternative = current.alternatives?.first(where: { $0.reason == preferredVersion }) {
            current.useAlternative(alternative.id)
            plan = current
        }
        self.plan = plan
    }

    /// Troca para uma versão alternativa e lembra a escolha.
    @discardableResult
    public mutating func useAlternative(_ id: String) -> Bool {
        guard var plan, let alternative = plan.alternatives?.first(where: { $0.id == id }) else { return false }
        plan.useAlternative(id)
        self.plan = plan
        preferredVersion = alternative.reason == .original ? nil : alternative.reason
        return true
    }

    public var verdict: Verdict { override ?? decision?.verdict ?? .keep }

    /// O que o app sabe sobre o XMP da foto.
    public var sidecarReference: SidecarWriter.Reference {
        SidecarWriter.Reference(written: written, legacyHash: writtenSidecarHash, legacySettings: plan?.settings ?? .empty)
    }

    /// Guarda o que foi gravado no XMP da foto.
    public mutating func recordWritten(_ record: WrittenSidecar) {
        written = record
        writtenSidecarHash = record.hash
    }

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
    /// Quanto tempo cada etapa levou (somando todas as partes importadas).
    public var timings: ImportTimings?
    /// Seleção ajustada só para este evento (nil = a do perfil).
    public var cullingOverride: CullingSettings?
    /// Quando o app aprendeu pela última vez com as suas correções no Lightroom.
    public var learnedAt: Date?
    /// Estilo escolhido na importação (nil = o de cada câmera).
    public var styleOverride: UUID?
    /// Quanto do estilo do perfil vai para as fotos (nil = todo).
    public var intensity: StyleIntensity?
    /// Recorte neste evento (nil = o do perfil).
    public var cropping: CroppingMode?
    /// Quando o app abriu o evento no Lightroom.
    public var openedInLightroomAt: Date?
    /// Última vez que o app atualizou XMP do evento depois da importação.
    public var sidecarsUpdatedAt: Date?
    /// Manter as fotos baixadas neste Mac (pasta no iCloud Drive).
    public var keepDownloaded: Bool?
    /// Analisado no modo rápido (sem pose, contorno das pessoas e nota estética).
    public var quickAnalysis: Bool?
    /// false: nenhuma foto do evento em preto e branco (nil = como o perfil decidir).
    public var allowMonochrome: Bool?

    public init(id: UUID = UUID(), eventName: String, folderPath: String, profileID: UUID, createdAt: Date = Date(), eventDate: Date, status: Status = .copying, photos: [SessionPhoto] = [], exportFolderPath: String? = nil, timings: ImportTimings? = nil) {
        self.id = id
        self.eventName = eventName
        self.folderPath = folderPath
        self.profileID = profileID
        self.createdAt = createdAt
        self.eventDate = eventDate
        self.status = status
        self.photos = photos
        self.exportFolderPath = exportFolderPath
        self.timings = timings
    }

    public var folderURL: URL { URL(fileURLWithPath: folderPath, isDirectory: true) }

    public var keptCount: Int { photos.filter { $0.verdict == .keep }.count }
    public var rejectedCount: Int { photos.filter { $0.verdict == .reject }.count }

    public func count(of reason: CullReason) -> Int {
        photos.filter { $0.effectiveDecision?.allReasons.contains(reason) ?? false }.count
    }
}

/// Tempo de cada etapa de uma importação.
public struct ImportTimings: Codable, Equatable, Sendable {
    public var startedAt: Date
    public var finishedAt: Date?
    public var copySeconds: Double
    public var analysisSeconds: Double
    public var decisionSeconds: Double
    public var writeSeconds: Double
    public var copiedFiles: Int
    public var copiedBytes: Int64
    public var analyzedPhotos: Int
    /// Velocidade usada na análise ("Máxima", "Equilibrada", "Econômica").
    public var analysisMode: String?
    /// Animação usada durante a análise ("Completa", "Simples", "Desligada").
    public var animation: String?
    /// Quantas importações foram somadas (evento importado em partes).
    public var parts: Int

    public init(startedAt: Date = Date(), finishedAt: Date? = nil, copySeconds: Double = 0, analysisSeconds: Double = 0, decisionSeconds: Double = 0, writeSeconds: Double = 0, copiedFiles: Int = 0, copiedBytes: Int64 = 0, analyzedPhotos: Int = 0, analysisMode: String? = nil, animation: String? = nil, parts: Int = 1) {
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.copySeconds = copySeconds
        self.analysisSeconds = analysisSeconds
        self.decisionSeconds = decisionSeconds
        self.writeSeconds = writeSeconds
        self.copiedFiles = copiedFiles
        self.copiedBytes = copiedBytes
        self.analyzedPhotos = analyzedPhotos
        self.analysisMode = analysisMode
        self.animation = animation
        self.parts = parts
    }

    /// Tempo total de processamento (sem contar a revisão).
    public var totalSeconds: Double { copySeconds + analysisSeconds + decisionSeconds + writeSeconds }

    /// Bytes por segundo na cópia.
    public var copySpeed: Double? { copySeconds > 0.5 ? Double(copiedBytes) / copySeconds : nil }

    public var photosPerSecond: Double? { analysisSeconds > 0.5 ? Double(analyzedPhotos) / analysisSeconds : nil }

    /// Soma outra parte do mesmo evento.
    public func adding(_ other: ImportTimings) -> ImportTimings {
        var result = self
        result.finishedAt = other.finishedAt ?? finishedAt
        result.copySeconds += other.copySeconds
        result.analysisSeconds += other.analysisSeconds
        result.decisionSeconds += other.decisionSeconds
        result.writeSeconds += other.writeSeconds
        result.copiedFiles += other.copiedFiles
        result.copiedBytes += other.copiedBytes
        result.analyzedPhotos += other.analyzedPhotos
        result.analysisMode = other.analysisMode ?? analysisMode
        result.animation = other.animation ?? animation
        result.parts += other.parts
        return result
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
        let jsons = files.filter { $0.pathExtension == "json" }
        // Eventos grandes têm dezenas de MB: lê vários ao mesmo tempo.
        var loaded = [ImportSession?](repeating: nil, count: jsons.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: jsons.count) { index in
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let session = try? decoder.decode(ImportSession.self, from: Data(contentsOf: jsons[index]))
            lock.lock()
            loaded[index] = session
            lock.unlock()
        }
        return loaded.compactMap { $0 }.sorted { $0.createdAt > $1.createdAt }
    }

    public func delete(_ id: UUID) {
        try? fileManager.removeItem(at: root.appendingPathComponent("\(id.uuidString).json"))
    }
}
