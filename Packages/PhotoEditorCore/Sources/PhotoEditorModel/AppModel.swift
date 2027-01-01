import Foundation
import Observation
import PhotoEditorCore

public enum SidebarItem: Hashable, Sendable {
    case home
    case session(UUID)
    case profiles
    /// Conferir uma pasta de exportação.
    case exports
}

/// Pedido para abrir o assistente de importação.
public struct ImportRequest: Identifiable, Equatable, Sendable {
    public let id = UUID()
    /// A pasta DCIM do cartão, ou a pasta escolhida.
    public var source: URL
    public var volume: URL?
    /// Cartão de câmera, ou uma pasta que está nele: sempre copia, nunca grava lá.
    public var isCard: Bool
    public var title: String

    public init(source: URL, volume: URL? = nil, isCard: Bool, title: String) {
        self.source = source
        self.volume = volume
        self.isCard = isCard
        self.title = title
    }
}

/// Um aviso (ou uma pergunta) no meio da janela.
public struct AppAlert: Identifiable {
    public struct Button: Identifiable {
        public enum Role { case normal, main, cancel, destructive }

        public let id = UUID()
        public var title: String
        public var role: Role
        public var action: @MainActor () -> Void

        public init(_ title: String, role: Role = .normal, action: @escaping @MainActor () -> Void = {}) {
            self.title = title
            self.role = role
            self.action = action
        }
    }

    public let id = UUID()
    public var title: String
    public var message: String
    /// Vazio = só "OK".
    public var buttons: [Button]
    /// Aparece na revisão deste evento (nil = na janela principal).
    public var review: UUID?
    /// Pergunta se você quer voltar a editar este evento, que foi concluído.
    var editing: UUID?

    public init(title: String, message: String, buttons: [Button] = [], review: UUID? = nil) {
        self.title = title
        self.message = message
        self.buttons = buttons
        self.review = review
    }
}

/// O app lendo fotos que você editou.
public struct LearningState: Equatable, Sendable {
    public var profileID: UUID
    public var completed: Int
    public var total: Int
    public var startedAt: Date

    public init(profileID: UUID, completed: Int, total: Int, startedAt: Date = Date()) {
        self.profileID = profileID
        self.completed = completed
        self.total = total
        self.startedAt = startedAt
    }
}

/// Treino e avaliação de um perfil em andamento.
public struct TrainingState: Equatable, Sendable {
    public var profileID: UUID
    public var stage: String
    public var fraction: Double
    public var startedAt: Date

    public init(profileID: UUID, stage: String, fraction: Double, startedAt: Date = Date()) {
        self.profileID = profileID
        self.stage = stage
        self.fraction = fraction
        self.startedAt = startedAt
    }
}

/// Quais fotos a revisão mostra.
public enum ReviewScope: Hashable, Sendable {
    case remaining
    case all
    case kept
    case rejected
    /// Só as escolhidas na grade: a lista vem no pedido.
    case chosen

    public func matches(_ photo: SessionPhoto) -> Bool {
        switch self {
        case .remaining: return photo.isDecided && photo.override == nil
        case .all: return photo.analysis != nil
        case .kept: return photo.isDecided && photo.verdict == .keep
        case .rejected: return photo.isDecided && photo.verdict == .reject
        case .chosen: return false
        }
    }
}

/// O que a janela de revisão deve mostrar ao abrir.
public struct ReviewRequest: Equatable, Sendable {
    public var scope: ReviewScope
    /// As fotos de `.chosen`, na ordem da grade.
    public var chosen: [String]
    public var startID: String?
    public var id = UUID()

    public init(scope: ReviewScope, chosen: [String] = [], startID: String? = nil) {
        self.scope = scope
        self.chosen = chosen
        self.startID = startID
    }
}

/// Como está o aprendizado da seleção de um perfil.
public struct SelectionLearningState: Equatable, Sendable {
    public var outcome: SelectionLearning.Outcome?
    public var training: Bool

    public init(outcome: SelectionLearning.Outcome? = nil, training: Bool = false) {
        self.outcome = outcome
        self.training = training
    }

    public var model: SelectionModel? {
        if case let .trained(model) = outcome { return model }
        return nil
    }
}

/// Estado central do app: tudo o que as telas mostram e tudo o que os botões
/// fazem. Não conhece janelas nem o macOS (isso vem de `MacServices`), então
/// os testes usam o app inteiro sem abrir nada.
@Observable
@MainActor
public final class AppModel {
    // MARK: - Peças

    @ObservationIgnored public let place: AppPlace
    @ObservationIgnored public let mac: any MacServices
    @ObservationIgnored public let tools: MacTools
    public let preferences: Preferences
    public let power = PowerState()
    @ObservationIgnored public let safety: DataSafety
    @ObservationIgnored public let profileStore: ProfileStore
    @ObservationIgnored public let sessionStore: SessionStore
    @ObservationIgnored let ledger: ImportLedgerStore
    @ObservationIgnored public let log: ActivityLog

    // MARK: - O que as telas mostram

    public var profiles: [Profile] = []
    public var presets: [UUID: [LightroomPreset]] = [:]
    public var exampleCounts: [UUID: Int] = [:]
    /// Câmeras dos exemplos de cada perfil.
    public var exampleCameras: [UUID: [CameraCount]] = [:]
    /// Último relatório de precisão de cada perfil.
    public var reports: [UUID: LearningReport] = [:]
    /// Eventos, do mais novo para o mais antigo. Só os abertos há pouco têm as
    /// fotos na memória (ver `loadPhotos`).
    public var sessions: [ImportSession] = [] {
        didSet { showChanges() }
    }
    /// Os mesmos eventos, para as janelas que ficam atrás da revisão: enquanto
    /// você decide nela, eles só mudam aqui numa pausa (ver `showChanges`).
    public internal(set) var shown: [ImportSession] = []
    public var cards: [CameraCard] = []
    public var selection: SidebarItem? = .home {
        didSet { if selection != oldValue { selectionChanged() } }
    }
    public var importRequest: ImportRequest?
    /// A pasta de exportação que você mandou conferir.
    public var exports = ExportReview()
    public internal(set) var isTrashingExports = false
    /// Trabalho em andamento (ou que acabou de terminar), por evento.
    public var jobs: [UUID: JobProgress] = [:]
    /// Outro cartão sendo copiado enquanto as fotos do evento são analisadas.
    public internal(set) var extraCopies: [UUID: JobProgress] = [:]
    /// O que está acontecendo, foto a foto (alimenta a tela de análise).
    public var live: [UUID: LiveAnalysis] = [:]
    public var learning: LearningState?
    public var training: TrainingState?
    /// O que as suas revisões ensinaram, por perfil.
    public var reviewResults: [UUID: CullingCalibration.Result] = [:]
    /// Situação do aprendizado da seleção, por perfil.
    public var selectionLearning: [UUID: SelectionLearningState] = [:]
    /// O mesmo, nos eventos em que as suas revisões ainda valem só para eles.
    public internal(set) var eventLearning: [UUID: SelectionLearningState] = [:]
    /// Eventos terminados há alguns dias: o app pergunta se valem para o perfil.
    public var lessons: [EventLesson] = []
    /// Um evento que vai sair da lista e ainda não ensina o perfil: pergunta antes.
    public var leavingLesson: EventLesson?
    /// Pedidos para a janela de revisão de cada evento (o que mostrar ao abrir).
    public var reviewRequests: [UUID: ReviewRequest] = [:]
    /// Eventos refazendo a seleção ou a pré-edição em segundo plano.
    public internal(set) var replanning: Set<UUID> = []
    /// Eventos sendo concluídos agora.
    public internal(set) var concluding: Set<UUID> = []

    // Lightroom
    /// Fotos de cada evento editadas no Lightroom depois do último aprendizado.
    public var lightroomEdits: [UUID: Int] = [:]
    /// Todas as fotos do evento que você editou no Lightroom.
    public var lightroomEdited: [UUID: Set<String>] = [:]
    public var lightroomRunning = false
    public var lightroomLaunchedAt: Date?
    /// "Reabrir o Lightroom" em andamento: o evento que vai abrir de novo.
    public internal(set) var reopeningLightroom: UUID?
    /// O Lightroom não fechou sozinho: o app espera você fechar para abrir de novo.
    public internal(set) var waitingLightroomQuit = false
    /// Gravando o que faltava antes de abrir o Lightroom com este evento.
    public internal(set) var openingLightroom: UUID?
    /// A sua última edição no Lightroom em cada evento.
    @ObservationIgnored var lightroomEditedAt: [UUID: Date] = [:]
    /// Fotos que uma versão antiga gravou com a correção da lente do preset.
    public internal(set) var presetLens: [UUID: Set<String>] = [:]
    /// Eventos que estão num cartão ou disco removível: o app não grava neles.
    public internal(set) var eventsOnCard: Set<UUID> = []
    /// Eventos com a pasta fora do lugar (um disco desconectado): os XMP esperam por ela.
    public internal(set) var foldersGone: Set<UUID> = []

    // iCloud
    /// Fotos de cada evento que estão só no iCloud. Sem valor: a pasta não está no iCloud.
    public var cloudOnly: [UUID: Int] = [:]
    /// Eventos baixando fotos do iCloud.
    public internal(set) var cloudDownloads: Set<UUID> = []

    // Começo do app
    /// Os dados são de uma versão mais nova do app: este não abre nem grava nada.
    public internal(set) var dataIsNewer = false
    /// Passando os eventos das versões antigas para o formato novo.
    public internal(set) var preparing: Preparation?
    /// Os eventos e os perfis já foram lidos do disco.
    public internal(set) var isReady = false

    /// O que dá para desfazer.
    @ObservationIgnored public internal(set) var history = UndoHistory<UndoChange>(maximumSteps: 1000) {
        didSet { historyChanged() }
    }
    /// O nome do próximo ⌘Z e do próximo ⇧⌘Z. Só avisam as telas quando mudam: os
    /// menus são refeitos inteiros a cada aviso.
    public internal(set) var undoName: String?
    public internal(set) var redoName: String?
    /// O evento em que o próximo ⌘Z mexe.
    public internal(set) var nextUndoEvent: UUID?
    /// O último passo desfeito ou refeito.
    public internal(set) var lastUndone: UndoneStep?
    /// Depois de uma revisão: o que mudaria com o seu critério nas fotos que faltam.
    public var criterionOffers: [UUID: CriterionOffer] = [:]

    // Brilho
    /// Brilho da borda depois de um trabalho: assenta colorido e apaga.
    public internal(set) var workGlowSettling = false
    /// Brilho curto para trabalhos rápidos (ajustar a seleção, importar presets).
    public internal(set) var workGlowFlashing = false
    /// Aumenta a cada passo do trabalho (ondulações no brilho).
    public internal(set) var workPulses = 0
    @ObservationIgnored var workGlowToken = 0

    // MARK: - Por dentro

    /// O que cada perfil sabe (lido do disco quando precisa).
    @ObservationIgnored var models: [UUID: TrainedModel] = [:]
    @ObservationIgnored var correctors: [UUID: ResidualCorrector] = [:]
    @ObservationIgnored var selectionModels: [UUID: SelectionModel] = [:]
    /// Ler o que cada perfil sabe.
    @ObservationIgnored let knowledgeLoads = WorkQueues()
    /// Guardar no perfil as revisões de cada evento.
    @ObservationIgnored let reviewSaves = WorkQueues()
    /// Aprender com as revisões de cada perfil.
    @ObservationIgnored let reviewLessons = WorkQueues()
    @ObservationIgnored var reviewTimers: [UUID: Task<Void, Never>] = [:]
    /// Eventos com as revisões indo para o perfil agora.
    @ObservationIgnored var savingReviews: Set<UUID> = []
    /// Quantas vezes cada perfil já aprendeu com as revisões (o que foi lido do disco antes disso não vale mais).
    @ObservationIgnored var lessonsLearned: [UUID: Int] = [:]

    /// Trabalhos de cada evento (cópias e análise).
    @ObservationIgnored var running: [UUID: EventWork] = [:]
    /// De onde continuar uma cópia que foi pausada (enquanto o cartão está aí).
    @ObservationIgnored var unfinishedCopies: [UUID: [CopyOrder]] = [:]
    /// Eventos em que a próxima gravação troca também as fotos editadas no Lightroom.
    @ObservationIgnored var replacingAfterJob: [UUID: URL] = [:]
    @ObservationIgnored var askedToNotify = false

    /// O evento da revisão que está na janela da frente.
    @ObservationIgnored var frontReview: UUID?
    /// O evento que está mudando agora (ver `update`).
    @ObservationIgnored var changing: UUID?
    @ObservationIgnored var showTimer: Task<Void, Never>?

    /// Eventos abertos, do último para o primeiro, e quantas janelas seguram cada um.
    @ObservationIgnored var recentlyOpened: [UUID] = []
    @ObservationIgnored var holds: [UUID: Int] = [:]
    @ObservationIgnored var loading: [UUID: Task<Bool, Never>] = [:]

    @ObservationIgnored var pendingSaves: Set<UUID> = []
    @ObservationIgnored var savesInFlight: [UUID: Int] = [:]
    @ObservationIgnored var saveTimer: Task<Void, Never>?
    @ObservationIgnored var saveTroubleShown = false

    @ObservationIgnored var pendingSidecars: [UUID: PendingSidecars] = [:]
    @ObservationIgnored var sidecarTimers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var sidecarsInFlight: [UUID: SidecarWrite] = [:]
    /// Os pedidos de cada evento, para quem lê os XMP enquanto o app grava.
    @ObservationIgnored var sidecarRequests: [UUID: SidecarRequests] = [:]
    /// Eventos em que a fila espera, porque a edição está mudando (ver `changingEdits`).
    @ObservationIgnored var sidecarHolds: [UUID: Int] = [:]
    @ObservationIgnored var sidecarWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    /// Eventos terminando o que ficou pela metade quando o app fechou.
    @ObservationIgnored var finishing: Set<UUID> = []
    @ObservationIgnored var interruptedChecks: [UUID: Task<Bool, Never>] = [:]
    @ObservationIgnored let sidecarResults = SidecarResults()
    @ObservationIgnored var lastSidecarAlert = Date.distantPast

    /// Ajustes sendo calculados (um cálculo novo do mesmo evento toma o lugar do anterior).
    @ObservationIgnored var calculations: [UUID: Calculation] = [:] {
        didSet { historyChanged() }
    }
    /// As escolhas do evento antes do ajuste que ainda está sendo calculado.
    @ObservationIgnored var choicesBefore: [UUID: EventChoices] = [:]
    @ObservationIgnored var undoWork: Task<Void, Never>?
    @ObservationIgnored var exportWork: Task<Void, Never>?
    /// O que já foi lido da pasta de exportação.
    @ObservationIgnored var exportCache: [String: ExportedPhoto] = [:]
    /// Os arquivos dela que não abriram.
    @ObservationIgnored var exportFailures: [ExportFile] = []
    @ObservationIgnored var cloudWatch: [UUID: Task<Void, Never>] = [:]
    /// Eventos com os XMP sendo conferidos (true = é para conferir de novo no fim).
    @ObservationIgnored var lightroomChecks: [UUID: Bool] = [:]
    @ObservationIgnored private var waitingAlerts: [AppAlert] = []
    @ObservationIgnored private var alertClosedAt = Date.distantPast
    /// Um instante para a janela do aviso anterior fechar.
    @ObservationIgnored var alertPause = 0.35
    @ObservationIgnored var started = false
    @ObservationIgnored var startWork: Task<Void, Never>?
    /// O que o app põe em dia sozinho, depois de abrir.
    @ObservationIgnored var catchUpWork: Task<Void, Never>?
    @ObservationIgnored var lessonWork: Task<Void, Never>?
    @ObservationIgnored var lessonsCheckedAt = Date.distantPast
    /// Eventos em que a impressão digital das fotos está sendo refeita.
    @ObservationIgnored var refreshingPrints: Set<UUID> = []

    public init(place: AppPlace, mac: any MacServices, tools: MacTools, preferences: Preferences) {
        self.place = place
        self.mac = mac
        self.tools = tools
        self.preferences = preferences
        let safety = DataSafety(root: place.support)
        self.safety = safety
        profileStore = ProfileStore(root: place.support.appendingPathComponent("Profiles", isDirectory: true), safety: safety)
        sessionStore = SessionStore(root: place.support.appendingPathComponent("Sessions", isDirectory: true), safety: safety)
        ledger = ImportLedgerStore(url: place.support.appendingPathComponent("import-ledger.json"), safety: safety)
        log = ActivityLog(folder: place.logs)
    }

    // MARK: - Avisos

    /// O aviso na tela. Se já há um, o próximo espera a vez.
    public var alert: AppAlert? {
        get { shownAlert }
        set {
            if let newValue {
                waitingAlerts.append(newValue)
            } else {
                shownAlert = nil
                alertClosedAt = Date()
            }
            showNextAlert()
        }
    }
    private var shownAlert: AppAlert?

    /// A pergunta de um evento concluído já está na tela (ou é a próxima)?
    func isAskingToEdit(_ id: UUID) -> Bool { ([shownAlert].compactMap { $0 } + waitingAlerts).contains { $0.editing == id } }

    /// A janela de revisão fechou com uma pergunta aberta: ela não vale mais, e
    /// os avisos seguintes não ficam presos atrás dela.
    public func dismissQuestion(inReviewOf id: UUID) {
        waitingAlerts.removeAll { $0.review == id }
        if shownAlert?.review == id { alert = nil }
    }

    private func showNextAlert() {
        guard shownAlert == nil, !waitingAlerts.isEmpty else { return }
        let wait = alertPause - Date().timeIntervalSince(alertClosedAt)
        guard wait > 0 else {
            shownAlert = waitingAlerts.removeFirst()
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.showNextAlert()
        }
    }

    // MARK: - Procurar

    public func session(_ id: UUID) -> ImportSession? {
        sessions.first(where: { $0.id == id })
    }

    /// O evento como as janelas que podem ficar atrás da revisão o mostram.
    public func shown(_ id: UUID) -> ImportSession? {
        shown.first(where: { $0.id == id })
    }

    public func profile(_ id: UUID) -> Profile? {
        profiles.first(where: { $0.id == id })
    }

    /// O perfil que vale num evento: o de agora (ou a cópia guardada no evento,
    /// se ele foi apagado), com as estrelas do evento.
    public func profile(of session: ImportSession) -> Profile? {
        session.effectiveProfile(profile(session.profileID))
    }

    /// O perfil da última importação.
    public var currentProfile: Profile? {
        profiles.first(where: { $0.id.uuidString == preferences.lastProfileID }) ?? profiles.first
    }

    /// Há cópia ou análise em andamento neste evento.
    public func isBusy(_ id: UUID) -> Bool { running[id] != nil }

    /// Fotos analisadas ao mesmo tempo e prioridade, pelos Ajustes e pela energia.
    public var analysisPlan: AnalysisPlan {
        AnalysisPlan.resolve(preferences.analysisSpeed, onAC: power.onAC, lowPower: power.lowPowerMode)
    }
}
