import Foundation

/// Um arquivo do cartão que não deu para copiar.
public struct MissingFile: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var reason: String

    public init(name: String, reason: String) {
        self.name = name
        self.reason = reason
    }

    public var id: String { name }
}

/// Uma importação: um cartão (ou pasta) → uma pasta de evento.
public struct ImportSession: Identifiable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case copying
        case analyzing
        /// A análise parou no meio (você pausou, ou o app foi fechado): dá para continuar.
        case paused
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
    /// false: só o resumo foi lido do disco (as fotos são lidas ao abrir o evento).
    public var isLoaded = true
    /// Contagens do evento, feitas uma vez a cada mudança (ver `refreshSummary`).
    public var summary = EventSummary()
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
    /// Com ou sem pré-seleção, como foi importado (nil = como o perfil).
    public var cullingEnabled: Bool?
    /// Com ou sem pré-edição, como foi importado (nil = como o perfil).
    public var editingEnabled: Bool?
    /// Estrelas e marcas deste evento (nil = as do perfil).
    public var output: OutputSettings?
    /// O perfil como estava na última pré-edição: vale se ele for apagado.
    public var profileSnapshot: Profile?
    /// Arquivos do cartão que não deu para copiar.
    public var missingFiles: [MissingFile]?
    /// Você já viu o aviso sobre o relógio das câmeras.
    public var acceptsClocks: Bool?
    /// Quanto somar à hora de cada câmera, em segundos (ver `setClocks`).
    public internal(set) var clocks: [String: Double] = [:]
    /// Quem fotografou com cada câmera, com o nome que você deu.
    public var photographers: [String: String] = [:]
    /// As fotos já estão na ordem do dia. Até a 0.11 elas ficavam na ordem em
    /// que vinham dos cartões: o evento é posto em ordem quando abre.
    var isChronological = true
    /// O evento foi concluído (ver `EventConclusion`).
    public var conclusion: EventConclusion?
    /// Última vez que você mexeu no evento (revisão, ajustes, Lightroom).
    public var lastActivityAt: Date?
    /// Para quem valem as suas revisões daqui (e as correções, se `correctionsScope` for nil).
    public var learningScope: LearningScope = .pending
    /// Para quem valem as suas correções do Lightroom, quando você separou das revisões.
    public var correctionsScope: LearningScope?
    /// As suas revisões mudaram e ainda não foram passadas para o aprendizado.
    public var reviewsChanged: Bool?
    /// A análise começou e não chegou ao fim (a seleção, a edição e os XMP vêm depois dela).
    public var isUnfinished: Bool?
    /// Cartões que estavam sendo copiados e não chegaram ao fim (o app fechou no
    /// meio): pode haver fotos só neles.
    public var unfinishedCards: [String]?
    /// Que tipo de evento é (nil = importado antes da 1.2: vale como culto).
    public var kind: EventKind?
    /// O tamanho da prévia, se você mudou o do tipo de evento.
    public var previewSize: PreviewSize?
    /// true: primeiro você escolhe as fotos, e só as escolhidas são editadas.
    /// nil = o app edita todas.
    public var choosesFirst: Bool?
    /// Você mandou editar as escolhidas, e isso ainda não terminou.
    public var editsChosen: Bool?
    /// O que o app ainda estava fazendo quando o evento foi salvo (ver `PendingWork`).
    public var pending: PendingWork?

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
        summary = EventSummary(photos)
    }

    public var folderURL: URL { URL(fileURLWithPath: folderPath, isDirectory: true) }

    /// Para quem valem as fotos que você corrige no Lightroom.
    public var scopeOfCorrections: LearningScope { correctionsScope ?? learningScope }

    /// A seleção e a pré-edição já terminaram alguma vez: o evento continua
    /// utilizável mesmo se chegarem mais fotos e a análise delas parar no meio.
    public var wasFinished: Bool { timings?.finishedAt != nil || photos.contains { $0.decision != nil } }

    /// Ficou trabalho pela metade, e dá para continuar.
    public var canContinue: Bool {
        status == .paused || status == .failed || (status == .ready && (summary.waiting > 0 || isUnfinished == true))
    }

    public func count(of reason: CullReason) -> Int {
        isLoaded ? photos.filter { $0.effectiveDecision?.allReasons.contains(reason) ?? false }.count : summary.count(of: reason)
    }

    /// Soma o tempo de uma etapa (ou de um pedaço dela).
    public mutating func addTimings(_ change: (inout ImportTimings) -> Void) {
        var value = timings ?? ImportTimings()
        change(&value)
        timings = value
    }

    /// Refaz as contagens (depois de mudar as fotos).
    public mutating func refreshSummary() {
        if isLoaded { summary = EventSummary(photos) }
    }

    /// O perfil que vale neste evento: o de agora (ou a cópia guardada, se ele
    /// foi apagado), com as estrelas e marcas do evento.
    public func effectiveProfile(_ live: Profile?) -> Profile? {
        guard var profile = live ?? profileSnapshot else { return nil }
        if let output { profile.output = output }
        return profile
    }

    /// O evento sem as fotos, para a lista.
    public var withoutPhotos: ImportSession {
        var light = self
        light.refreshSummary()
        light.photos = []
        light.isLoaded = false
        return light
    }

    /// Posição de cada foto pedida.
    public func indices(of ids: Set<String>) -> [Int] {
        guard ids.count > 1 else {
            guard let id = ids.first, let index = photos.firstIndex(where: { $0.id == id }) else { return [] }
            return [index]
        }
        return photos.indices.filter { ids.contains(photos[$0].id) }
    }
}

extension ImportSession: Codable {
    enum CodingKeys: String, CodingKey {
        case id, eventName, folderPath, profileID, createdAt, eventDate, status, photos, summary, exportFolderPath, timings
        case cullingOverride, learnedAt, styleOverride, intensity, cropping, openedInLightroomAt, sidecarsUpdatedAt
        case keepDownloaded, quickAnalysis, allowMonochrome, cullingEnabled, editingEnabled, output, profileSnapshot
        case missingFiles, acceptsClocks, lastActivityAt, learningScope, correctionsScope, reviewsChanged, isUnfinished, unfinishedCards
        case pending, clocks, photographers, conclusion, isChronological
        case kind, previewSize, choosesFirst, editsChosen
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let created: Date = c.value(.createdAt, or: Date())
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            eventName: c.value(.eventName, or: tr("Evento")),
            folderPath: try c.decode(String.self, forKey: .folderPath),
            profileID: c.value(.profileID, or: UUID()),
            createdAt: created,
            eventDate: c.value(.eventDate, or: created),
            status: c.value(.status, or: .failed),
            photos: c.items(.photos) ?? [],
            exportFolderPath: c.optional(.exportFolderPath),
            timings: c.optional(.timings)
        )
        // Sem a lista de fotos no arquivo, é só o resumo do evento.
        if !c.contains(.photos) {
            isLoaded = false
            summary = c.value(.summary, or: EventSummary())
        }
        cullingOverride = c.optional(.cullingOverride)
        learnedAt = c.optional(.learnedAt)
        styleOverride = c.optional(.styleOverride)
        intensity = c.optional(.intensity)
        cropping = c.optional(.cropping)
        openedInLightroomAt = c.optional(.openedInLightroomAt)
        sidecarsUpdatedAt = c.optional(.sidecarsUpdatedAt)
        keepDownloaded = c.optional(.keepDownloaded)
        quickAnalysis = c.optional(.quickAnalysis)
        allowMonochrome = c.optional(.allowMonochrome)
        cullingEnabled = c.optional(.cullingEnabled)
        editingEnabled = c.optional(.editingEnabled)
        output = c.optional(.output)
        profileSnapshot = c.optional(.profileSnapshot)
        missingFiles = c.optional(.missingFiles)
        acceptsClocks = c.optional(.acceptsClocks)
        lastActivityAt = c.optional(.lastActivityAt)
        // Até a 0.10, tudo o que você revisava já ensinava o perfil.
        learningScope = c.value(.learningScope, or: .profile)
        correctionsScope = c.optional(.correctionsScope)
        reviewsChanged = c.optional(.reviewsChanged)
        isUnfinished = c.optional(.isUnfinished)
        unfinishedCards = c.optional(.unfinishedCards)
        pending = c.optional(.pending)
        clocks = c.value(.clocks, or: [:])
        photographers = c.value(.photographers, or: [:])
        conclusion = c.optional(.conclusion)
        kind = c.optional(.kind)
        previewSize = c.optional(.previewSize)
        choosesFirst = c.optional(.choosesFirst)
        editsChosen = c.optional(.editsChosen)
        isChronological = c.value(.isChronological, or: false)
        if isLoaded { opened() }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(eventName, forKey: .eventName)
        try c.encode(folderPath, forKey: .folderPath)
        try c.encode(profileID, forKey: .profileID)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(eventDate, forKey: .eventDate)
        try c.encode(status, forKey: .status)
        if isLoaded { try c.encode(photos, forKey: .photos) }
        try c.encode(summary, forKey: .summary)
        try c.encodeIfPresent(exportFolderPath, forKey: .exportFolderPath)
        try c.encodeIfPresent(timings, forKey: .timings)
        try c.encodeIfPresent(cullingOverride, forKey: .cullingOverride)
        try c.encodeIfPresent(learnedAt, forKey: .learnedAt)
        try c.encodeIfPresent(styleOverride, forKey: .styleOverride)
        try c.encodeIfPresent(intensity, forKey: .intensity)
        try c.encodeIfPresent(cropping, forKey: .cropping)
        try c.encodeIfPresent(openedInLightroomAt, forKey: .openedInLightroomAt)
        try c.encodeIfPresent(sidecarsUpdatedAt, forKey: .sidecarsUpdatedAt)
        try c.encodeIfPresent(keepDownloaded, forKey: .keepDownloaded)
        try c.encodeIfPresent(quickAnalysis, forKey: .quickAnalysis)
        try c.encodeIfPresent(allowMonochrome, forKey: .allowMonochrome)
        try c.encodeIfPresent(cullingEnabled, forKey: .cullingEnabled)
        try c.encodeIfPresent(editingEnabled, forKey: .editingEnabled)
        try c.encodeIfPresent(output, forKey: .output)
        try c.encodeIfPresent(profileSnapshot, forKey: .profileSnapshot)
        try c.encodeIfPresent(missingFiles, forKey: .missingFiles)
        try c.encodeIfPresent(acceptsClocks, forKey: .acceptsClocks)
        try c.encodeIfPresent(lastActivityAt, forKey: .lastActivityAt)
        try c.encode(learningScope, forKey: .learningScope)
        try c.encodeIfPresent(correctionsScope, forKey: .correctionsScope)
        try c.encodeIfPresent(reviewsChanged, forKey: .reviewsChanged)
        try c.encodeIfPresent(isUnfinished, forKey: .isUnfinished)
        try c.encodeIfPresent(unfinishedCards, forKey: .unfinishedCards)
        try c.encodeIfPresent(pending, forKey: .pending)
        if !clocks.isEmpty { try c.encode(clocks, forKey: .clocks) }
        if !photographers.isEmpty { try c.encode(photographers, forKey: .photographers) }
        try c.encodeIfPresent(conclusion, forKey: .conclusion)
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(previewSize, forKey: .previewSize)
        try c.encodeIfPresent(choosesFirst, forKey: .choosesFirst)
        try c.encodeIfPresent(editsChosen, forKey: .editsChosen)
        try c.encode(isChronological, forKey: .isChronological)
    }
}

/// O que o app estava fazendo num evento quando ele foi salvo. Se o app fechar no
/// meio (ou o Mac desligar), ele termina quando abrir de novo.
public struct PendingWork: Equatable, Sendable {
    /// Refazendo a seleção com as escolhas que o evento já tem.
    public var selects: Bool
    /// Refazendo a pré-edição.
    public var edits: Bool
    /// Gravando os XMP: os que já estão como o app queria são dele, mesmo sem o registro.
    public var writes: Bool
    /// Fotos que você decidiu aqui e que ainda não chegaram aos XMP: a sua
    /// escolha vale mais que a nota do Lightroom, mesmo nas que você editou lá.
    public var decided: Set<String>
    /// Fotos que já eram edições suas quando a gravação começou. Depois de
    /// aprender com elas, o app pode querer exatamente o que você fez: mesmo
    /// iguais, elas continuam suas.
    public var edited: Set<String>
    /// Quantas vezes o app já tentou terminar sozinho.
    public var attempts: Int

    public init(selects: Bool = false, edits: Bool = false, writes: Bool = false, decided: Set<String> = [], edited: Set<String> = [], attempts: Int = 0) {
        self.selects = selects
        self.edits = edits
        self.writes = writes
        self.decided = decided
        self.edited = edited
        self.attempts = attempts
    }

    /// Não falta nada.
    public var isEmpty: Bool { !selects && !edits && !writes }

    /// O mesmo, com alguma mudança.
    public func with(_ change: (inout PendingWork) -> Void) -> PendingWork {
        var result = self
        change(&result)
        return result
    }
}

extension PendingWork: Codable {
    enum CodingKeys: String, CodingKey { case selects, edits, writes, decided, edited, attempts }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(selects: c.value(.selects, or: false), edits: c.value(.edits, or: false), writes: c.value(.writes, or: false), decided: Set(c.value(.decided, or: [String]())), edited: Set(c.value(.edited, or: [String]())), attempts: c.value(.attempts, or: 0))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(selects, forKey: .selects)
        try c.encode(edits, forKey: .edits)
        try c.encode(writes, forKey: .writes)
        if !decided.isEmpty { try c.encode(decided.sorted(), forKey: .decided) }
        if !edited.isEmpty { try c.encode(edited.sorted(), forKey: .edited) }
        try c.encode(attempts, forKey: .attempts)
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
}

extension ImportTimings {
    enum CodingKeys: String, CodingKey {
        case startedAt, finishedAt, copySeconds, analysisSeconds, decisionSeconds, writeSeconds, copiedFiles, copiedBytes, analyzedPhotos, analysisMode, animation, parts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            startedAt: c.value(.startedAt, or: Date()),
            finishedAt: c.optional(.finishedAt),
            copySeconds: c.value(.copySeconds, or: 0),
            analysisSeconds: c.value(.analysisSeconds, or: 0),
            decisionSeconds: c.value(.decisionSeconds, or: 0),
            writeSeconds: c.value(.writeSeconds, or: 0),
            copiedFiles: c.value(.copiedFiles, or: 0),
            copiedBytes: c.value(.copiedBytes, or: 0),
            analyzedPhotos: c.value(.analyzedPhotos, or: 0),
            analysisMode: c.optional(.analysisMode),
            animation: c.optional(.animation),
            parts: c.value(.parts, or: 1)
        )
    }
}
