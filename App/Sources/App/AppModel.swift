import AppKit
import Foundation
import Observation
import PhotoEditorCore

enum SidebarItem: Hashable {
    case home
    case session(UUID)
    case profiles
}

/// Pedido para abrir o assistente de importação.
struct ImportRequest: Identifiable {
    let id = UUID()
    var source: URL
    var volume: URL?
    var isCard: Bool
    var title: String
}

struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

struct LearningState: Equatable {
    var profileID: UUID
    var completed: Int
    var total: Int
    var startedAt = Date()
}

/// Uma câmera do perfil e quantas fotos dela o app conhece.
struct CameraCount: Identifiable, Equatable {
    var identity: CameraIdentity
    var count: Int
    var id: String { identity.primaryKey ?? "?" }
}

/// Treino e avaliação de um perfil em andamento.
struct TrainingState: Equatable {
    var profileID: UUID
    var stage: String
    var fraction: Double
    var startedAt = Date()
}

/// Estado central do app.
@Observable
@MainActor
final class AppModel {
    var profiles: [Profile] = []
    var presets: [UUID: [LightroomPreset]] = [:]
    var exampleCounts: [UUID: Int] = [:]
    var sessions: [ImportSession] = []
    var cards: [CameraCard] = []
    var selection: SidebarItem? = .home
    var importRequest: ImportRequest?
    /// Progresso das importações em andamento, por sessão.
    var jobs: [UUID: JobProgress] = [:]
    var learning: LearningState?
    var alert: AppAlert?
    /// Aumenta a cada cartão conectado (a interface observa para trazer a janela).
    var cardInsertions = 0
    /// Modo demonstração: abre a foto grande ao mostrar o evento.
    var demoOpensPreview = false
    /// Modo demonstração: abre o painel "Ajustar Seleção".
    var demoOpensSelection = false
    /// Modo demonstração: abre a revisão rápida das rejeitadas.
    var demoOpensReview = false
    /// Modo demonstração: abre o painel "Ajustar Edição".
    var demoOpensEditTuner = false
    /// Modo demonstração: passo em que o assistente de importação abre.
    var demoImportStep = 0
    /// O que as suas revisões ensinaram, por perfil.
    var reviewResults: [UUID: CullingCalibration.Result] = [:]
    @ObservationIgnored private var feedbackCache: [UUID: [CullFeedback]] = [:]
    /// Modo demonstração: seção para onde rolar ao abrir (ex.: "precision").
    var demoScrollTarget: String?
    /// Estado ao vivo das importações (alimenta a tela de análise).
    var live: [UUID: LiveAnalysis] = [:]
    /// Último relatório de precisão de cada perfil.
    var reports: [UUID: LearningReport] = [:]
    var training: TrainingState?
    @ObservationIgnored var models: [UUID: TrainedModel] = [:]
    /// Correção por câmera, lente e luz de cada perfil.
    @ObservationIgnored var correctors: [UUID: ResidualCorrector] = [:]
    /// Fotos de cada evento editadas no Lightroom depois do último aprendizado.
    var lightroomEdits: [UUID: Int] = [:]
    /// O Lightroom está aberto agora.
    var lightroomRunning = false
    /// Quando o Lightroom aberto agora começou (o que o app gravou depois
    /// disso, ele ainda não leu).
    var lightroomLaunchedAt: Date?
    /// "Reabrir o Lightroom" em andamento: o evento que vai abrir de novo.
    var reopeningLightroom: UUID?
    /// O Lightroom não fechou sozinho: o app espera você fechar para abrir de novo.
    var waitingLightroomQuit = false
    /// Fotos de cada evento que estão só no iCloud (fora deste Mac). Sem
    /// valor: a pasta do evento não está no iCloud.
    var cloudOnly: [UUID: Int] = [:]
    /// Eventos baixando fotos do iCloud.
    var cloudDownloads: Set<UUID> = []
    /// Eventos refazendo a seleção e a pré-edição em segundo plano.
    var replanning: Set<UUID> = []
    @ObservationIgnored private var replanTokens: [UUID: Int] = [:]
    @ObservationIgnored private var cullingTokens: [UUID: Int] = [:]
    @ObservationIgnored private var cloudWatch: [UUID: Task<Void, Never>] = [:]
    /// Atualizações do app.
    let updater = Updater()
    /// Brilho da borda depois de um trabalho: assenta colorido e apaga.
    var workGlowSettling = false
    /// Brilho curto para trabalhos rápidos (ajustar a seleção, importar presets).
    var workGlowFlashing = false
    /// Aumenta a cada passo do trabalho (ondulações no brilho).
    var workPulses = 0
    @ObservationIgnored private var workGlowToken = 0
    @ObservationIgnored var pendingWrites: [UUID: Task<Void, Never>] = [:]
    /// XMP esperando para ser gravados (por evento).
    @ObservationIgnored var pendingSidecars: [UUID: PendingSidecars] = [:]
    /// Eventos com XMP sendo gravados agora (em segundo plano).
    @ObservationIgnored var sidecarsInFlight: Set<UUID> = []
    @ObservationIgnored let sidecarResults = SidecarResults()
    /// Eventos esperando para ser salvos em disco.
    @ObservationIgnored var pendingSaves: Set<UUID> = []
    @ObservationIgnored var saveTimer: Task<Void, Never>?
    @ObservationIgnored var saveInFlight = false
    /// Revisões por perfil esperando para ser salvas.
    @ObservationIgnored var pendingFeedback: Set<UUID> = []
    /// O que o app aprendeu com as suas revisões (manter/rejeitar), por perfil.
    @ObservationIgnored var selectionModels: [UUID: SelectionModel] = [:]
    /// Situação do aprendizado da seleção, por perfil (para a interface).
    var selectionLearning: [UUID: SelectionLearningState] = [:]
    @ObservationIgnored var selectionTraining: [UUID: Task<Void, Never>] = [:]
    /// Pedidos para a janela de revisão de cada evento (o que mostrar ao abrir).
    var reviewRequests: [UUID: ReviewRequest] = [:]
    let power = PowerMonitor.shared
    @ObservationIgnored private let sleepGuard = SleepGuard()

    let preferences = Preferences()
    let profileStore = ProfileStore(root: AppInfo.profilesDirectory)
    let sessionStore = SessionStore(root: AppInfo.sessionsDirectory)
    private let volumeMonitor = VolumeMonitor()
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var started = false

    // MARK: - Início

    func start() {
        guard !started else { return }
        started = true
        profiles = profileStore.loadOrCreateDefault()
        for profile in profiles { reloadPresetsAndExamples(for: profile.id) }
        sessions = sessionStore.loadAll().map { session in
            var session = session
            // Uma importação interrompida (app fechado no meio) fica marcada como falha.
            if session.status == .copying || session.status == .analyzing { session.status = .failed }
            return session
        }
        power.start()
        if AppInfo.isDemo {
            DemoData.install(into: self)
            return
        }
        volumeMonitor.onChange = { [weak self] in self?.refreshCards(announce: true) }
        volumeMonitor.start()
        refreshCards(announce: false)
        observeLightroom()
        // Voltando ao app (do Lightroom): traz as notas que você deu lá.
        _ = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSelectedSession() }
        }
        Notifications.requestAuthorization()
        // Fechar o app (ou atualizar) com ajustes da seleção ainda por gravar.
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.flushPendingWrites() }
        }
        updater.prepareForQuit = { [weak self] in self?.flushPendingWrites() }
        Updater.removeLeftovers()
        updater.installFromArgumentIfRequested()
        // Perfis com exemplos lidos antes dos presets passam a reconhecê-los.
        for profile in profiles { rematchExamples(of: profile.id) }
        restoreRejectFlags()
        lockReviewedPhotos()
        for profile in profiles { trainSelection(profile.id) }
        repairCopiedPhotoEdits()
        repairLensCorrection()
        // Uma cópia só, em Aplicativos (depois que a janela abrir).
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            AppLocation.checkAtLaunch()
        }
        startUpdateChecks()
    }

    /// A 0.8.0 marcava as rejeitadas com 1 estrela, e as fotos repetidas
    /// apareciam no meio das boas no Lightroom. Os XMP dessas fotos voltam a
    /// ter a marca de rejeitada (fotos editadas no Lightroom não mudam).
    private func restoreRejectFlags() {
        for index in sessions.indices where sessions[index].status == .ready {
            guard let profile = profile(sessions[index].profileID), profile.output.rejectMarking == .rejectRating else { continue }
            let ids = Set(sessions[index].photos.filter { $0.verdict == .reject && $0.written?.rating == 1 }.map(\.id))
            guard !ids.isEmpty else { continue }
            var session = sessions[index]
            writeSidecars(&session, profile: profile, only: ids)
            sessions[index] = session
            saveLater(session.id)
        }
    }

    /// Até a 0.9.0, a pré-edição podia levar de uma foto para outra as
    /// máscaras de IA, o desfoque de lente e os retoques (contornos fantasmas
    /// das pessoas). Os eventos com isso são refeitos ao abrir o app; fotos
    /// que você editou no Lightroom não mudam.
    private func repairCopiedPhotoEdits() {
        for session in sessions where session.status == .ready {
            let affected = session.photos.contains { photo in
                guard let plan = photo.plan else { return false }
                return plan.settings.hasPhotoSpecificBlocks || (plan.alternatives ?? []).contains { $0.settings.hasPhotoSpecificBlocks }
            }
            if affected { replan(session.id) }
        }
    }

    /// Até a 0.10.0, a correção de lente ia presa à lente do preset (a 35 mm
    /// em fotos feitas com a 135, por exemplo). Os XMP desses eventos são
    /// regravados com a correção em "Auto", em segundo plano; fotos que você
    /// editou no Lightroom não mudam.
    private func repairLensCorrection() {
        for session in sessions where session.status == .ready {
            let ids = Set(session.photos.filter { photo in
                guard let plan = photo.plan, let written = photo.written else { return false }
                return plan.settings.hasLensSpecificProfile && written.develop["LensProfileSetup"] == nil
            }.map(\.id))
            if !ids.isEmpty { queueSidecars(session.id, ids: ids, delay: .seconds(3)) }
        }
    }

    /// Procura atualizações de tempos em tempos, se estiver ligado nos Ajustes
    /// (o app fica no menu por dias; procurar só ao abrir não bastaria).
    private func startUpdateChecks() {
        Task {
            while !Task.isCancelled {
                if preferences.checkForUpdates { updater.checkIfDue() }
                try? await Task.sleep(for: .seconds(3 * 3600))
            }
        }
    }

    /// Esconde o aviso de uma importação que já terminou.
    func dismissJob(_ id: UUID) {
        guard jobs[id]?.isRunning == false else { return }
        jobs[id] = nil
    }

    func reloadPresetsAndExamples(for id: UUID) {
        if reviewResults[id] == nil {
            let list = feedback(for: id)
            if !list.isEmpty { reviewResults[id] = CullingCalibration.compute(list) }
        }
        presets[id] = profileStore.loadPresets(for: id)
        exampleCounts[id] = profileStore.loadExamples(for: id).count
        reports[id] = profileStore.loadReport(for: id)
        models[id] = profileStore.loadModel(for: id)
        correctors[id] = profileStore.loadCorrector(for: id)
    }

    /// Como a animação da análise deve rodar agora (preferência + energia + acessibilidade).
    var glowPolicy: GlowPolicy {
        GlowPolicy.resolve(
            preferences.analysisAnimation,
            onAC: power.onAC,
            lowPower: power.lowPowerMode,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
    }

    // MARK: - Brilho do trabalho

    /// Algo está analisando ou aprendendo (importação, reanálise, exemplos, treino).
    var isWorking: Bool {
        learning != nil || training != nil || jobs.values.contains(where: \.isRunning)
    }

    /// Brilho em volta da janela para o trabalho em andamento, em qualquer tela.
    var workGlow: GlowState {
        let policy = glowPolicy
        let busy = isWorking || workGlowFlashing
        guard busy || workGlowSettling else {
            return GlowState(active: false, settled: false, tempo: 0, pulses: workPulses, policy: policy)
        }
        var tempo = 0.45
        if let running = jobs.first(where: { $0.value.isRunning }) {
            tempo = min(1, (live[running.key]?.rate ?? 2) / 8)
        } else if let training {
            tempo = 0.3 + 0.5 * training.fraction
        } else if learning != nil {
            tempo = 0.6
        }
        return GlowState(active: true, settled: !busy, tempo: tempo, pulses: workPulses, policy: policy)
    }

    /// O trabalho terminou: as cores assentam e o brilho apaga.
    func settleWorkGlow() {
        workGlowToken += 1
        let token = workGlowToken
        workGlowFlashing = false
        workGlowSettling = true
        workPulses += 1
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.workGlowToken == token else { return }
            self.workGlowSettling = false
        }
    }

    /// Um trabalho rápido: acende, ondula e assenta.
    func flashWorkGlow() {
        workGlowToken += 1
        let token = workGlowToken
        workGlowSettling = false
        workGlowFlashing = true
        workPulses += 2
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            guard let self, self.workGlowToken == token else { return }
            if self.isWorking {
                self.workGlowFlashing = false
            } else {
                self.settleWorkGlow()
            }
        }
    }

    var analysisPlan: AnalysisPlan {
        AnalysisPlan.resolve(preferences.analysisSpeed, onAC: power.onAC, lowPower: power.lowPowerMode)
    }

    // MARK: - Cartões

    func refreshCards(announce: Bool) {
        let volumes = VolumeMonitor.connectedCards()
        let previous = Dictionary(uniqueKeysWithValues: cards.map { ($0.volume, $0) })
        var newCards: [CameraCard] = []
        var inserted = false
        for volume in volumes {
            if let existing = previous[volume] {
                newCards.append(existing)
            } else {
                let name = (try? volume.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? volume.lastPathComponent
                newCards.append(CameraCard(volume: volume, name: name))
                inserted = true
                scan(volume)
            }
        }
        cards = newCards
        if inserted && announce {
            cardInsertions += 1
            if preferences.showWindowOnCard {
                selection = .home
                NSApp.activate()
            }
        }
    }

    private func scan(_ volume: URL) {
        let extensions = currentProfile?.importing.extensions ?? ImportSettings().extensions
        Task.detached(priority: .userInitiated) {
            let files = ImportScanner.scan(volume.appendingPathComponent("DCIM"), extensions: extensions)
            let ledger = ImportLedger.load(from: AppInfo.ledgerURL)
            let previous = ledger.previouslyImported(files).map { (eventName: $0.entry.eventName, count: $0.files.count) }
            let dates = files.compactMap(\.modificationDate)
            let bytes = files.reduce(Int64(0)) { $0 + $1.size }
            await MainActor.run {
                guard let index = self.cards.firstIndex(where: { $0.volume == volume }) else { return }
                self.cards[index].photoCount = files.count
                self.cards[index].totalBytes = bytes
                self.cards[index].newestDate = dates.max()
                self.cards[index].oldestDate = dates.min()
                self.cards[index].previouslyImported = previous
            }
        }
    }

    func eject(_ card: CameraCard) {
        do {
            try VolumeMonitor.eject(card.volume)
            refreshCards(announce: false)
        } catch {
            alert = AppAlert(title: "Não foi possível ejetar \(card.name)", message: error.localizedDescription)
        }
    }

    // MARK: - Importação

    var currentProfile: Profile? {
        if let id = preferences.lastProfileID, let profile = profiles.first(where: { $0.id.uuidString == id }) { return profile }
        return profiles.first
    }

    func requestImport(card: CameraCard) {
        importRequest = ImportRequest(source: card.dcim, volume: card.volume, isCard: true, title: card.name)
    }

    func requestImportFromFolder() {
        guard let folder = Finder.chooseFolder(
            title: "Escolher pasta com fotos",
            message: "Escolha uma pasta com RAWs. O PhotoEditor pode copiá-las para uma nova pasta de evento ou trabalhar na própria pasta.",
            prompt: "Continuar"
        ).first else { return }
        importRequest = ImportRequest(source: folder, volume: nil, isCard: false, title: folder.lastPathComponent)
    }

    func startImport(_ configuration: ImportConfiguration) {
        var configuration = configuration
        let profileID = configuration.profile.id
        if !configuration.resumeOnly {
            preferences.lastProfileID = profileID.uuidString
            preferences.lastCull = configuration.cull
            preferences.lastEdit = configuration.edit
            if configuration.appendTo == nil {
                preferences.lastIntensity = configuration.intensity
                preferences.lastQuickAnalysis = configuration.quickAnalysis
                preferences.lastAllowMonochrome = configuration.allowMonochrome
                if ICloud.contains(configuration.destinationRoot) { preferences.keepDownloaded = configuration.keepDownloaded }
            }
        }
        configuration.analysis = analysisPlan
        configuration.animationLabel = glowPolicy.label

        let sessionID: UUID
        if let existing = configuration.appendTo {
            sessionID = existing.id
            if let index = sessions.firstIndex(where: { $0.id == existing.id }) {
                configuration.appendTo = sessions[index]
                sessions[index].status = configuration.resumeOnly ? .analyzing : .copying
            }
        } else {
            sessionID = UUID()
            let placeholder = ImportSession(
                id: sessionID,
                eventName: configuration.eventName,
                folderPath: configuration.source.path,
                profileID: profileID,
                eventDate: configuration.eventDate,
                status: .copying
            )
            var withStyle = placeholder
            withStyle.styleOverride = configuration.styleOverride
            withStyle.intensity = configuration.intensity == .full ? nil : configuration.intensity
            withStyle.cropping = configuration.cropping
            withStyle.allowMonochrome = configuration.allowMonochrome ? nil : false
            sessions.insert(withStyle, at: 0)
        }
        jobs[sessionID] = JobProgress(phase: .scanning)
        live[sessionID] = LiveAnalysis()
        selection = .session(sessionID)
        sleepGuard.begin(
            keepDisplayOn: preferences.keepDisplayAwake && power.onAC && glowPolicy.enabled,
            reason: "Importando e analisando fotos"
        )

        let pipeline = ImportPipeline(
            configuration: configuration,
            sessionID: sessionID,
            presets: presets[profileID] ?? [],
            examples: profileStore.loadExamples(for: profileID),
            model: models[profileID],
            preferredMethod: reports[profileID]?.bestMethod,
            corrector: correctors[profileID],
            selection: selectionModels[profileID],
            progress: { @MainActor [weak self] progress in
                self?.jobs[sessionID] = progress
            },
            event: { @MainActor [weak self] event in
                self?.live[sessionID]?.apply(event)
            },
            checkpoint: { @MainActor [weak self] session in
                self?.store(session)
            }
        )

        tasks[sessionID] = Task { [weak self] in
            do {
                let session = try await pipeline.run()
                guard let self else { return }
                self.store(session)
                self.jobs[sessionID] = JobProgress(phase: .done, completed: session.photos.count, total: session.photos.count)
                if configuration.ejectWhenDone, let volume = configuration.volume {
                    try? VolumeMonitor.eject(volume)
                    self.refreshCards(announce: false)
                }
                Notifications.post(
                    title: "\(session.eventName) está pronto",
                    body: "\(Format.photos(session.keptCount)) mantidas, \(session.rejectedCount) rejeitadas. Já pode abrir no Lightroom."
                )
            } catch is CancellationError {
                self?.finishFailed(sessionID, phase: .cancelled)
            } catch {
                self?.finishFailed(sessionID, phase: .failed(error.localizedDescription))
            }
            guard let self else { return }
            self.tasks[sessionID] = nil
            if !self.jobs.values.contains(where: \.isRunning) { self.sleepGuard.end() }
        }
    }

    /// Continua a análise das fotos que ficaram sem analisar (importação interrompida).
    func resumeAnalysis(_ sessionID: UUID) {
        guard tasks[sessionID] == nil, let session = session(sessionID) else { return }
        guard let profile = profile(session.profileID) ?? currentProfile else { return }
        startImport(ImportConfiguration(
            source: session.folderURL,
            volume: nil,
            copyToEventFolder: false,
            eventName: session.eventName,
            eventDate: session.eventDate,
            destinationRoot: preferences.destinationRoot,
            profile: profile,
            cull: preferences.lastCull,
            edit: preferences.lastEdit,
            exportRoot: nil,
            ejectWhenDone: false,
            skipPreviouslyImported: true,
            appendTo: session,
            resumeOnly: true
        ))
    }

    func pendingAnalysisCount(_ session: ImportSession) -> Int {
        session.photos.filter { $0.analysis == nil && $0.error == nil }.count
    }

    /// Fotos analisadas por uma versão antiga do app (sem foco nos olhos,
    /// tons, rosto, cor e cena).
    func outdatedAnalysisCount(_ session: ImportSession) -> Int {
        session.photos.filter { $0.analysis != nil && $0.analysis?.tone == nil }.count
    }

    /// Refaz a análise das fotos analisadas por uma versão antiga do app e
    /// depois a seleção e a pré-edição. Escolhas manuais e fotos já editadas
    /// no Lightroom continuam protegidas.
    /// - Parameter all: analisa todas as fotos de novo (não só as da versão antiga).
    func reanalyze(_ sessionID: UUID, all: Bool = false) {
        guard tasks[sessionID] == nil, let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard FileManager.default.fileExists(atPath: sessions[index].folderPath) else {
            alert = AppAlert(title: "Pasta do evento não encontrada", message: "A pasta \(sessions[index].folderURL.lastPathComponent) foi movida ou apagada.")
            return
        }
        // Analisar tudo de novo é sempre a análise completa.
        if all { sessions[index].quickAnalysis = nil }
        for photoIndex in sessions[index].photos.indices where all || sessions[index].photos[photoIndex].analysis?.tone == nil {
            sessions[index].photos[photoIndex].analysis = nil
            sessions[index].photos[photoIndex].error = nil
        }
        saveLater(sessions[index].id)
        resumeAnalysis(sessionID)
    }

    /// Eventos que podem receber mais fotos (importação em partes).
    var appendableSessions: [ImportSession] {
        sessions.filter { $0.status == .ready && jobs[$0.id]?.isRunning != true }
    }

    private func finishFailed(_ id: UUID, phase: JobProgress.Phase) {
        jobs[id] = JobProgress(phase: phase)
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            // Um evento que já tinha fotos prontas continua utilizável.
            let usable = sessions[index].photos.contains { $0.decision != nil }
            sessions[index].status = usable ? .ready : .failed
            if sessions[index].photos.isEmpty {
                // Nada foi copiado: não deixa uma sessão vazia na lista.
                sessions.remove(at: index)
                if selection == .session(id) { selection = .home }
                if case let .failed(message) = phase {
                    alert = AppAlert(title: "A importação não começou", message: message)
                }
                return
            }
            saveLater(sessions[index].id)
        }
    }

    func cancelImport(_ id: UUID) {
        tasks[id]?.cancel()
    }

    private func store(_ session: ImportSession) {
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.insert(session, at: 0)
        }
        saveLater(session.id)
    }

    func session(_ id: UUID) -> ImportSession? {
        sessions.first(where: { $0.id == id })
    }

    func profile(_ id: UUID) -> Profile? {
        profiles.first(where: { $0.id == id })
    }

    // MARK: - Revisão

    /// Marca uma foto como mantida/rejeitada (nil = volta à decisão automática)
    /// e atualiza o XMP na hora. Foto revisada fica travada: mudar a seleção,
    /// o foco ou analisar de novo não muda mais a decisão (mesmo quando você
    /// concordou com o app).
    func setVerdict(_ verdict: Verdict?, for photoIDs: [String], in sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        var session = sessions[index]
        var feedback: [CullFeedback] = []
        for photoID in photoIDs {
            guard let photoIndex = session.photos.firstIndex(where: { $0.id == photoID }) else { continue }
            let automatic = session.photos[photoIndex].decision?.verdict ?? .keep
            session.photos[photoIndex].override = verdict
            if session.status == .ready, let item = CullFeedback(photo: session.photos[photoIndex], sessionID: sessionID, chosen: verdict ?? automatic) {
                feedback.append(item)
            }
        }
        recordFeedback(feedback, profileID: session.profileID)
        sessions[index] = session
        // XMP e o arquivo do evento são gravados logo depois, fora da tela
        // (decidir e passar para a próxima fica instantâneo).
        if session.status == .ready {
            queueSidecars(sessionID, ids: Set(photoIDs), decided: Set(photoIDs), delay: .milliseconds(400))
        }
        saveLater(sessionID)
        if session.status == .ready { selectionLabelsChanged(session.profileID) }
    }

    /// Na revisão rápida, você confirmou a decisão do app (→): também ensina.
    /// A decisão fica travada como sua.
    func confirmVerdict(of photoID: String, in sessionID: UUID) {
        guard let session = session(sessionID), session.status == .ready,
              let photo = session.photos.first(where: { $0.id == photoID }) else { return }
        setVerdict(photo.verdict, for: [photoID], in: sessionID)
    }

    /// Até a 0.9.4, concordar com o app na revisão não travava a foto: mudar o
    /// foco depois podia mudar a decisão. As fotos que você já revisou (e que
    /// continuam como você deixou) ficam travadas.
    private func lockReviewedPhotos() {
        let key = "reviewedPhotosLocked"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        for index in sessions.indices where sessions[index].status == .ready {
            let reviews = feedback(for: sessions[index].profileID).filter { $0.sessionID == sessions[index].id }
            guard !reviews.isEmpty else { continue }
            var latest: [String: CullFeedback] = [:]
            for item in reviews where latest[item.photoID].map({ $0.date <= item.date }) ?? true { latest[item.photoID] = item }
            var changed = false
            for photoIndex in sessions[index].photos.indices {
                let photo = sessions[index].photos[photoIndex]
                guard photo.override == nil, let review = latest[photo.id], review.chosen == photo.verdict else { continue }
                sessions[index].photos[photoIndex].override = review.chosen
                changed = true
            }
            if changed { saveLater(sessions[index].id) }
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    // MARK: - Estilos

    /// Câmeras que aparecem nos exemplos e nos eventos do perfil, com quantas fotos.
    func cameras(of profileID: UUID) -> [CameraCount] {
        var counts: [String: (CameraIdentity, Int)] = [:]
        func add(_ identity: CameraIdentity) {
            guard let key = identity.primaryKey else { return }
            counts[key] = (identity, (counts[key]?.1 ?? 0) + 1)
        }
        for example in profileStore.loadExamples(for: profileID) { add(example.camera) }
        for session in sessions where session.profileID == profileID {
            for photo in session.photos { if let analysis = photo.analysis { add(analysis.camera) } }
        }
        return counts.values.map { CameraCount(identity: $0.0, count: $0.1) }.sorted { $0.count > $1.count }
    }

    /// Separa o perfil em estilos: a câmera com mais fotos fica com "Meu estilo"
    /// e cada outra ganha um estilo com o nome dela (dá para renomear).
    func createStyles(for profileID: UUID) {
        guard var profile = profile(profileID), !profile.styleBook.isActive else { return }
        let cameras = cameras(of: profileID)
        var book = profile.styleBook
        if book.styles.isEmpty { book.styles = [PhotoStyle(name: "Meu estilo")] }
        if let first = cameras.first, let key = first.identity.primaryKey { book.assignments[key] = book.styles[0].id }
        for camera in cameras.dropFirst() {
            guard let key = camera.identity.primaryKey else { continue }
            let style = PhotoStyle(name: "Estilo da \(camera.identity.model ?? "câmera")")
            book.styles.append(style)
            book.assignments[key] = style.id
        }
        if book.styles.count == 1 { book.styles.append(PhotoStyle(name: "Outro estilo")) }
        profile.styleBook = book
        save(profile)
    }

    // MARK: - Aprender com as revisões

    func feedback(for profileID: UUID) -> [CullFeedback] {
        if let cached = feedbackCache[profileID] { return cached }
        let loaded = profileStore.loadFeedback(for: profileID)
        feedbackCache[profileID] = loaded
        return loaded
    }

    private func recordFeedback(_ items: [CullFeedback], profileID: UUID) {
        guard !items.isEmpty else { return }
        var list = feedback(for: profileID) + items
        if list.count > 6000 { list.removeFirst(list.count - 6000) }
        feedbackCache[profileID] = list
        saveFeedbackLater(profileID)
    }

    /// Ajusta a pré-seleção do perfil com o que as suas revisões ensinaram
    /// (hoje: o limite de foco de cada câmera). Vale para os próximos eventos.
    @discardableResult
    func learnFromReviews(profileID: UUID) -> CullingCalibration.Result? {
        let list = feedback(for: profileID)
        guard !list.isEmpty, var profile = profile(profileID) else { return nil }
        let result = CullingCalibration.compute(list)
        reviewResults[profileID] = result
        if profile.culling.learnedFocusOffsets != result.focusOffsets {
            profile.culling.learnedFocusOffsets = result.focusOffsets
            save(profile)
            flashWorkGlow()
        }
        return result
    }

    /// Esquece as revisões do perfil e desfaz o que foi aprendido com elas.
    func forgetReviews(profileID: UUID) {
        feedbackCache[profileID] = []
        try? profileStore.saveFeedback([], for: profileID)
        reviewResults[profileID] = nil
        if var profile = profile(profileID), !profile.culling.learnedFocusOffsets.isEmpty {
            profile.culling.learnedFocusOffsets = [:]
            save(profile)
        }
    }

    /// Troca a pré-edição de uma foto por uma versão alternativa (P&B, versão
    /// colorida, outro preset) e regrava o XMP. A escolha vale também quando o
    /// evento for reprocessado.
    func useAlternative(_ alternativeID: String, for photoID: String, in sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let photoIndex = sessions[index].photos.firstIndex(where: { $0.id == photoID }) else { return }
        var session = sessions[index]
        guard session.photos[photoIndex].useAlternative(alternativeID) else { return }
        if let profile = profile(session.profileID), session.status == .ready {
            let report = writeSidecars(&session, profile: profile, only: [photoID])
            if report.protected > 0 {
                alert = AppAlert(
                    title: "XMP não atualizado",
                    message: "\(photoID) já tem edições suas no Lightroom, então o arquivo não foi alterado. A versão escolhida fica guardada aqui."
                )
            }
        }
        sessions[index] = session
        saveLater(session.id)
    }

    /// Nomes dos presets de um perfil (para as palavras-chave "testar …").
    func presetNames(_ profileID: UUID) -> [String: String] {
        Dictionary((presets[profileID] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Refaz seleção e pré-edição com as configurações atuais do perfil,
    /// mantendo as escolhas manuais. Fotos já editadas no Lightroom não mudam.
    func reprocess(_ sessionID: UUID) {
        replan(sessionID) { [weak self] report in
            guard report.protected > 0 else { return }
            self?.alert = AppAlert(
                title: "Ajustes atualizados",
                message: "\(Format.photos(report.protected)) já tinham edições suas no Lightroom e ficaram como estavam. As outras foram atualizadas."
            )
        }
    }

    /// Refaz a seleção e a pré-edição do evento em segundo plano (a análise
    /// é a mesma, então é rápido) e grava os XMP que mudaram. Escolhas
    /// manuais e fotos editadas no Lightroom não mudam.
    @discardableResult
    func replan(_ sessionID: UUID, completion: (@MainActor (ImportPipeline.WriteReport) -> Void)? = nil) -> Bool {
        guard let session = session(sessionID), session.status == .ready, tasks[sessionID] == nil,
              let profile = profile(session.profileID) else { return false }
        let token = (replanTokens[sessionID] ?? 0) + 1
        replanTokens[sessionID] = token
        replanning.insert(sessionID)
        let store = profileStore
        let presets = presets[profile.id] ?? []
        let model = models[profile.id]
        let method = reports[profile.id]?.bestMethod
        let corrector = correctors[profile.id]
        let selection = selectionModels[profile.id]
        Task.detached(priority: .userInitiated) { [weak self] in
            var decided = session
            let examples = store.loadExamples(for: profile.id)
            ImportPipeline.decide(&decided, profile: profile, cull: true, edit: true, presets: presets, examples: examples, model: model, preferredMethod: method, corrector: corrector, selection: selection)
            let result = decided
            await MainActor.run {
                // Uma escolha mais nova já está sendo calculada: esta não vale mais.
                guard let self, self.replanTokens[sessionID] == token else { return }
                self.replanning.remove(sessionID)
                self.finishReplan(result, profileID: profile.id, completion: completion)
            }
        }
        return true
    }

    private func finishReplan(_ decided: ImportSession, profileID: UUID, completion: (@MainActor (ImportPipeline.WriteReport) -> Void)?) {
        guard let index = sessions.firstIndex(where: { $0.id == decided.id }), let profile = profile(profileID),
              sessions[index].profileID == profileID, sessions[index].status == .ready, tasks[decided.id] == nil else { return }
        var session = sessions[index]
        // Do cálculo vêm só a decisão automática e o plano; o que você mudou
        // enquanto calculava fica como está.
        let fresh = Dictionary(decided.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for photoIndex in session.photos.indices {
            guard let photo = fresh[session.photos[photoIndex].id] else { continue }
            session.photos[photoIndex].decision = photo.decision
            session.photos[photoIndex].setPlan(photo.plan)
            // XMP de versão antiga reconhecido antes de trocar o plano.
            if session.photos[photoIndex].written == nil, let written = photo.written {
                session.photos[photoIndex].recordWritten(written)
            }
        }
        sessions[index] = session
        saveLater(session.id)
        flashWorkGlow()
        // Os XMP são gravados fora da tela (o evento inteiro é conferido).
        queueSidecars(session.id, ids: nil, delay: .zero) { report in completion?(report) }
    }

    // MARK: - Ajustar a edição de um evento

    /// O que dá para trocar na pré-edição de um evento depois da análise.
    struct EditChoice: Equatable {
        var profileID: UUID
        var styleOverride: UUID?
        var intensity: StyleIntensity
        var cropping: CroppingMode
        var allowMonochrome = true
    }

    func editChoice(for session: ImportSession) -> EditChoice {
        let profileCropping = profile(session.profileID)?.editing.cropping ?? .off
        return EditChoice(profileID: session.profileID, styleOverride: session.styleOverride, intensity: session.intensity ?? .full, cropping: session.cropping ?? profileCropping, allowMonochrome: session.allowMonochrome ?? true)
    }

    /// Troca o perfil, o estilo, a intensidade ou o recorte do evento e refaz
    /// a pré-edição. Nada disso muda o perfil (nem o que ele aprende).
    func applyEditing(_ choice: EditChoice, to sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }), sessions[index].status == .ready,
              let newProfile = profile(choice.profileID) else { return }
        var session = sessions[index]
        if session.profileID != choice.profileID {
            // Trocar o perfil muda a edição; a seleção do evento continua a mesma.
            if session.cullingOverride == nil, let old = profile(session.profileID)?.culling, old != newProfile.culling {
                session.cullingOverride = old
            }
            session.profileID = choice.profileID
        }
        session.styleOverride = choice.styleOverride.flatMap { id in newProfile.styleBook.styles.contains { $0.id == id } ? id : nil }
        session.intensity = choice.intensity == .full ? nil : choice.intensity
        session.cropping = choice.cropping == newProfile.editing.cropping ? nil : choice.cropping
        session.allowMonochrome = choice.allowMonochrome ? nil : false
        sessions[index] = session
        saveLater(session.id)
        replan(sessionID)
    }

    // MARK: - Ajustar a seleção de um evento

    /// Refaz só a seleção do evento com outras configurações. É rápido (usa a
    /// análise guardada); os XMP são regravados logo depois, e fotos já
    /// editadas no Lightroom continuam protegidas.
    func applyCulling(_ settings: CullingSettings, to sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let profile = profile(sessions[index].profileID) else { return }
        sessions[index].cullingOverride = settings == profile.culling ? nil : settings
        saveLater(sessionID)
        let analyses = sessions[index].photos.compactMap(\.analysis)
        let output = profile.output
        let learned = settings.enabled && settings.useLearning ? selectionModels[profile.id] : nil
        let token = (cullingTokens[sessionID] ?? 0) + 1
        cullingTokens[sessionID] = token
        // A conta roda fora da tela (eventos grandes levavam um tempo a cada clique).
        Task.detached(priority: .userInitiated) { [weak self] in
            var decisions = CullingEngine.evaluate(analyses, settings: settings, output: output)
            if let learned { SelectionLearning.apply(learned, to: &decisions, photos: analyses) }
            let result = decisions
            await MainActor.run {
                guard let self, self.cullingTokens[sessionID] == token,
                      let index = self.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
                var session = self.sessions[index]
                for photoIndex in session.photos.indices {
                    if let decision = result[session.photos[photoIndex].id] { session.photos[photoIndex].decision = decision }
                }
                self.sessions[index] = session
                self.flashWorkGlow()
                // Uma pré-edição sendo refeita usava a seleção anterior: refaz com esta.
                if self.replanning.contains(sessionID) { self.replan(sessionID) }
                self.scheduleSidecarWrite(sessionID)
            }
        }
    }

    /// Seleção em uso no evento (a ajustada, senão a do perfil).
    func cullingSettings(for session: ImportSession) -> CullingSettings {
        session.cullingOverride ?? profile(session.profileID)?.culling ?? CullingSettings()
    }

    /// Passa a seleção ajustada do evento para o perfil (vale para os próximos eventos).
    func saveCullingToProfile(from sessionID: UUID) {
        guard let session = session(sessionID), let override = session.cullingOverride, var profile = profile(session.profileID) else { return }
        profile.culling = override
        save(profile)
        if let index = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[index].cullingOverride = nil
            saveLater(sessions[index].id)
        }
    }

    /// Grava os XMP um instante depois da última mudança (enquanto você ajusta, não grava a cada clique).
    private func scheduleSidecarWrite(_ sessionID: UUID) {
        queueSidecars(sessionID, ids: nil, delay: .milliseconds(700))
    }

    /// Grava na hora os XMP e os eventos que estavam esperando.
    func flushPendingWrites() {
        flushSidecarWrites()
        saveAllNow()
    }

    /// Grava os XMP do evento (os que mudaram) e traz as notas que você deu
    /// no Lightroom. `decided`: fotos que você acabou de decidir aqui (a sua
    /// escolha vale mais que a nota antiga do Lightroom).
    @discardableResult
    func writeSidecars(_ session: inout ImportSession, profile: Profile, only ids: Set<String>? = nil, decided: Set<String> = []) -> ImportPipeline.WriteReport {
        let report = ImportPipeline.writeSidecars(&session, profile: profile, presetNames: presetNames(profile.id), only: ids, decided: decided)
        if report.written > 0 { session.sidecarsUpdatedAt = Date() }
        recordLightroomVerdicts(report.fromLightroom, in: session)
        return report
    }

    /// As notas que você deu no Lightroom também ensinam a seleção.
    func recordLightroomVerdicts(_ changes: [(photoID: String, verdict: Verdict)], in session: ImportSession) {
        guard session.status == .ready, !changes.isEmpty else { return }
        let items = changes.compactMap { change -> CullFeedback? in
            guard let photo = session.photos.first(where: { $0.id == change.photoID }) else { return nil }
            return CullFeedback(photo: photo, sessionID: session.id, chosen: change.verdict)
        }
        recordFeedback(items, profileID: session.profileID)
    }

    // MARK: - Correções no Lightroom

    /// Confere os XMP do evento: as notas que você deu no Lightroom viram a
    /// decisão aqui, e as fotos que você editou lá desde o último aprendizado
    /// são contadas (para o aviso de aprender).
    func checkLightroomEdits(_ sessionID: UUID) {
        guard !AppInfo.isDemo, let session = session(sessionID), session.status == .ready, jobs[sessionID]?.isRunning != true else { return }
        let photos = session.photos.filter { $0.analysis != nil }.map { (id: $0.id, reference: $0.sidecarReference) }
        let folder = session.folderURL
        let since = session.learnedAt
        Task.detached(priority: .utility) { [weak self] in
            var found: [String: (status: SidecarStatus, knownHash: String?)] = [:]
            var edited = 0
            for photo in photos {
                let image = folder.appendingPathComponent(photo.id)
                let status = SidecarWriter.status(for: image, reference: photo.reference)
                switch status {
                case .missing, .unchanged:
                    continue
                case .appSettings:
                    break
                case .edited:
                    // Editada antes do último aprendizado: já virou exemplo.
                    let modified = try? Sidecar.sidecarURL(for: image).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    let learned = since.flatMap { since in modified.map { $0 <= since } } ?? false
                    if !learned { edited += 1 }
                }
                found[photo.id] = (status, photo.reference.written?.hash ?? photo.reference.legacyHash)
            }
            let result = found
            let count = edited
            await MainActor.run { self?.applyLightroomChanges(result, edited: count, to: sessionID) }
        }
    }

    private func applyLightroomChanges(_ found: [String: (status: SidecarStatus, knownHash: String?)], edited: Int, to sessionID: UUID) {
        lightroomEdits[sessionID] = edited
        // Uma gravação está para acontecer: ela mesma traz as notas.
        guard !found.isEmpty, !hasSidecarWork(sessionID), jobs[sessionID]?.isRunning != true,
              let index = sessions.firstIndex(where: { $0.id == sessionID }), let profile = profile(sessions[index].profileID) else { return }
        var session = sessions[index]
        var changes: [(photoID: String, verdict: Verdict)] = []
        var changed = false
        for photoIndex in session.photos.indices {
            let photo = session.photos[photoIndex]
            // O app gravou esta foto depois da conferência: a leitura ficou velha.
            guard let entry = found[photo.id], let file = entry.status.file,
                  (photo.written?.hash ?? photo.writtenSidecarHash) == entry.knownHash else { continue }
            let status = entry.status
            if let written = photo.written,
               let verdict = SidecarComposer.verdictChange(from: (written.rating, written.label), to: file, output: profile.output),
               verdict != photo.verdict {
                session.photos[photoIndex].override = verdict
                changes.append((photo.id, verdict))
            }
            // O que foi conferido vira a referência (a mesma mudança não volta a valer).
            if case let .appSettings(_, hash) = status {
                if let adopted = photo.sidecarReference.adopting(file, hash: hash) {
                    session.photos[photoIndex].recordWritten(adopted)
                    changed = true
                }
            } else if let written = photo.written, written.rating != file.rating || written.label != file.label {
                session.photos[photoIndex].written?.rating = file.rating
                session.photos[photoIndex].written?.label = file.label
                changed = true
            }
            if !changes.isEmpty { changed = true }
        }
        guard changed else { return }
        sessions[index] = session
        saveLater(session.id)
        recordLightroomVerdicts(changes, in: session)
    }

    /// Ao voltar para o app: confere o evento aberto (notas do Lightroom e iCloud).
    func refreshSelectedSession() {
        guard case let .session(id)? = selection else { return }
        refreshSession(id)
    }

    /// Ao abrir um evento: traz as notas do Lightroom e confere o iCloud.
    func refreshSession(_ sessionID: UUID) {
        checkLightroomEdits(sessionID)
        refreshCloudStatus(sessionID)
    }

    // MARK: - Lightroom aberto

    private func observeLightroom() {
        refreshLightroomState()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard Lightroom.isLightroom(bundleIdentifier: app?.bundleIdentifier) else { return }
                let terminated = note.name == NSWorkspace.didTerminateApplicationNotification
                MainActor.assumeIsolated { self?.lightroomChanged(terminated: terminated) }
            }
        }
    }

    private func refreshLightroomState() {
        let app = Lightroom.running
        lightroomRunning = app != nil
        lightroomLaunchedAt = app.map { $0.launchDate ?? lightroomLaunchedAt ?? Date() }
    }

    private func lightroomChanged(terminated: Bool) {
        refreshLightroomState()
        // Você fechou o Lightroom (o app estava esperando): abre de novo.
        if terminated, waitingLightroomQuit, !lightroomRunning { finishLightroomReopen() }
    }

    /// O Lightroom aberto ainda não leu os XMP que o app gravou depois que
    /// você abriu o evento lá (ele só lê de novo quando é aberto de novo).
    func lightroomNeedsReopen(_ session: ImportSession) -> Bool {
        guard lightroomRunning, let opened = session.openedInLightroomAt, let updated = session.sidecarsUpdatedAt else { return false }
        return updated > max(opened, lightroomLaunchedAt ?? .distantPast)
    }

    func openInLightroom(_ session: ImportSession) {
        flushPendingWrites()
        let wasRunning = lightroomRunning
        Lightroom.open(folder: session.folderURL)
        // Com o Lightroom já aberto e o evento já visto, ele continua com o
        // que tinha lido (por isso não conta como aberto agora).
        if !wasRunning || session.openedInLightroomAt == nil { markOpenedInLightroom(session.id) }
    }

    /// Fecha e abre de novo o Lightroom, para ele ler os ajustes novos.
    func reopenLightroom(_ sessionID: UUID) {
        guard reopeningLightroom == nil, session(sessionID) != nil else { return }
        flushPendingWrites()
        reopeningLightroom = sessionID
        waitingLightroomQuit = false
        Task { [weak self] in
            let closed = await Lightroom.quit()
            guard let self, self.reopeningLightroom == sessionID else { return }
            self.refreshLightroomState()
            if closed || !self.lightroomRunning {
                self.finishLightroomReopen()
            } else {
                // Não fechou sozinho (uma janela pedindo confirmação, ou o
                // macOS não deixou): abre de novo quando você fechar.
                self.waitingLightroomQuit = true
            }
        }
    }

    func cancelLightroomReopen() {
        reopeningLightroom = nil
        waitingLightroomQuit = false
    }

    private func finishLightroomReopen() {
        guard let sessionID = reopeningLightroom else { return }
        waitingLightroomQuit = false
        Task { [weak self] in
            // Um instante para o Lightroom terminar de fechar.
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.reopeningLightroom == sessionID else { return }
            self.reopeningLightroom = nil
            guard let session = self.session(sessionID) else { return }
            Lightroom.open(folder: session.folderURL, revealInFinder: false)
            self.markOpenedInLightroom(sessionID)
        }
    }

    private func markOpenedInLightroom(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].openedInLightroomAt = Date()
        saveLater(sessions[index].id)
    }

    // MARK: - iCloud

    /// Confere se há fotos do evento só no iCloud (fora do Mac). Se o evento
    /// está para ficar no Mac, já pede o download.
    func refreshCloudStatus(_ sessionID: UUID) {
        guard !AppInfo.isDemo, let session = session(sessionID) else { return }
        let folder = session.folderURL
        let files = session.photos.map(\.id)
        let keep = session.keepDownloaded == true
        Task.detached(priority: .utility) { [weak self] in
            guard ICloud.contains(folder) else {
                await MainActor.run { self?.cloudOnly[sessionID] = nil }
                return
            }
            let missing = ICloud.cloudOnly(in: folder, files: files)
            if keep, !missing.isEmpty { ICloud.download(folder, files: missing) }
            let count = missing.count
            await MainActor.run { self?.cloudOnly[sessionID] = count }
        }
    }

    /// Mantém as fotos do evento neste Mac (e baixa as que estão só na nuvem).
    func keepDownloaded(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].keepDownloaded = true
        saveLater(sessions[index].id)
        let folder = sessions[index].folderURL
        let files = sessions[index].photos.map(\.id)
        Task.detached(priority: .utility) { ICloud.keepDownloaded(folder, files: files) }
        watchDownloads(sessionID)
    }

    /// Deixa o macOS tirar as fotos do Mac quando faltar espaço (ficam no iCloud).
    func allowRemoval(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].keepDownloaded = false
        saveLater(sessions[index].id)
        ICloud.allowRemoval(sessions[index].folderURL)
    }

    /// Baixa as fotos que estão só no iCloud, sem mudar o "Manter no Mac".
    func downloadFromICloud(_ sessionID: UUID) {
        guard let session = session(sessionID) else { return }
        let folder = session.folderURL
        let files = session.photos.map(\.id)
        Task.detached(priority: .utility) { ICloud.download(folder, files: ICloud.cloudOnly(in: folder, files: files)) }
        watchDownloads(sessionID)
    }

    /// Acompanha o download por alguns minutos (o aviso some quando terminar).
    private func watchDownloads(_ sessionID: UUID) {
        cloudWatch[sessionID]?.cancel()
        cloudDownloads.insert(sessionID)
        cloudWatch[sessionID] = Task { [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                self.refreshCloudStatus(sessionID)
                if (self.cloudOnly[sessionID] ?? 0) == 0 { break }
            }
            guard !Task.isCancelled else { return }
            self?.cloudDownloads.remove(sessionID)
            self?.cloudWatch[sessionID] = nil
        }
    }

    // MARK: - Capa dos perfis

    /// Foto que representa o perfil: a melhor do evento mais recente dele.
    func profileCover(_ profileID: UUID) -> URL? {
        for session in sessions where session.profileID == profileID && session.status == .ready {
            let photo = session.photos.first { $0.decision?.isHighlight == true && $0.verdict == .keep }
                ?? session.photos.filter { $0.verdict == .keep && $0.analysis != nil }.max { ($0.decision?.score ?? 0) < ($1.decision?.score ?? 0) }
            if let photo {
                return AppInfo.thumbnailsDirectory(for: session.id).appendingPathComponent(photo.id + ".jpg")
            }
        }
        return nil
    }

    func forgetSession(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        pendingSidecars[id] = nil
        pendingWrites[id]?.cancel()
        pendingWrites[id] = nil
        deleteSessionFile(id)
        try? FileManager.default.removeItem(at: AppInfo.thumbnailsDirectory(for: id))
        if selection == .session(id) { selection = .home }
    }

    // MARK: - Perfis

    func save(_ profile: Profile) {
        var profile = profile
        profile.updatedAt = Date()
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        do {
            try profileStore.save(profile)
        } catch {
            alert = AppAlert(title: "Não foi possível salvar o perfil", message: error.localizedDescription)
        }
    }

    @discardableResult
    func addProfile(copying source: Profile? = nil) -> Profile {
        var profile = source ?? Profile(name: "Novo perfil")
        profile.id = UUID()
        profile.createdAt = Date()
        if let source {
            profile.name = "\(source.name) (cópia)"
            let presetsFolder = profileStore.presetsFolder(for: source.id)
            _ = try? profileStore.importPresets(from: [presetsFolder], into: profile.id)
        }
        save(profile)
        reloadPresetsAndExamples(for: profile.id)
        return profile
    }

    func deleteProfile(_ id: UUID) {
        guard profiles.count > 1 else { return }
        try? profileStore.delete(id)
        profiles.removeAll { $0.id == id }
        presets[id] = nil
        exampleCounts[id] = nil
    }

    func importPresets(_ urls: [URL], into profileID: UUID) {
        do {
            let result = try profileStore.importPresets(from: urls, into: profileID)
            reloadPresetsAndExamples(for: profileID)
            flashWorkGlow()
            // Preset padrão: o primeiro colorido (um P&B deixaria tudo cinza).
            if var profile = profile(profileID), profile.editing.defaultPresetID == nil,
               let first = result.imported.first(where: { !Monochrome.isMonochrome($0) }) ?? result.imported.first {
                profile.editing.defaultPresetID = first.id
                save(profile)
            }
            rematchExamples(of: profileID)
            var message = "\(result.imported.count) preset(s) importado(s)."
            if !result.skipped.isEmpty {
                message += " \(result.skipped.count) arquivo(s) ignorado(s) por não serem presets de revelação."
            }
            alert = AppAlert(title: "Presets", message: message)
        } catch {
            alert = AppAlert(title: "Não foi possível importar", message: error.localizedDescription)
        }
    }

    /// Exemplos lidos antes dos presets (ou de um preset que saiu) ganham o
    /// preset que combina com eles; o perfil é treinado de novo se mudou algo.
    func rematchExamples(of profileID: UUID) {
        let presets = profileStore.loadPresets(for: profileID)
        let examples = profileStore.loadExamples(for: profileID)
        let updated = PresetMatcher.rematch(examples, presets: presets)
        guard updated != examples else { return }
        try? profileStore.saveExamples(updated, for: profileID)
        reloadPresetsAndExamples(for: profileID)
        if updated.count >= LearningTrainer.minimumExamples { train(profileID: profileID, announce: false) }
    }

    /// Pasta onde o Lightroom e o Camera Raw guardam os presets do usuário.
    static var lightroomPresetsFolder: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Adobe/CameraRaw/Settings", isDirectory: true)
    }

    func removePreset(_ preset: LightroomPreset, from profileID: UUID) {
        guard let fileName = preset.fileName else { return }
        try? profileStore.removePreset(fileName: fileName, from: profileID)
        reloadPresetsAndExamples(for: profileID)
        rematchExamples(of: profileID)
    }

    func clearExamples(of profileID: UUID) {
        try? profileStore.saveExamples([], for: profileID)
        reloadPresetsAndExamples(for: profileID)
    }

    // MARK: - Aprendizado

    func learn(fromFolder folder: URL, profileID: UUID) {
        runLearning(profileID: profileID, folder: folder, source: folder.lastPathComponent, knownAnalyses: [:], written: [:])
    }

    /// Aprende com as edições que você fez no Lightroom nas fotos deste evento.
    func learn(fromSession sessionID: UUID) {
        guard let session = session(sessionID) else { return }
        flushPendingWrites()
        var analyses: [String: PhotoAnalysis] = [:]
        var written: [String: SidecarWriter.Reference] = [:]
        for photo in session.photos {
            if let analysis = photo.analysis { analyses[photo.id] = analysis }
            written[photo.id] = photo.sidecarReference
            // Cópias com a versão alternativa que você não mexeu também não são edições suas.
            if let file = photo.alternativeFile, let reference = ImportPipeline.alternativeReference(photo) { written[file] = reference }
        }
        var plans: [String: EditPlan] = [:]
        for photo in session.photos { if let plan = photo.plan { plans[photo.id] = plan } }
        // Fotos que você rejeitou (no app ou no Lightroom) não viram exemplo.
        var rejected: Set<Int> = [-1]
        if profile(session.profileID)?.output.rejectMarking == .oneStar { rejected.insert(1) }
        runLearning(profileID: session.profileID, folder: session.folderURL, source: session.eventName, knownAnalyses: analyses, written: written, rejectedRatings: rejected, intensity: session.intensity ?? .full, appPlans: plans, sessionID: sessionID)
    }

    private func runLearning(profileID: UUID, folder: URL, source: String, knownAnalyses: [String: PhotoAnalysis], written: [String: SidecarWriter.Reference], rejectedRatings: Set<Int> = [-1], intensity: StyleIntensity? = nil, appPlans: [String: EditPlan] = [:], sessionID: UUID? = nil) {
        guard learning == nil else { return }
        learning = LearningState(profileID: profileID, completed: 0, total: 0)
        let pipeline = LearningPipeline(presets: presets[profileID] ?? [], analysis: analysisPlan) { @MainActor [weak self] done, total in
            self?.learning = LearningState(profileID: profileID, completed: done, total: total, startedAt: self?.learning?.startedAt ?? Date())
            if done % 4 == 0 { self?.workPulses += 1 }
        }
        let store = profileStore
        Task { [weak self] in
            var result = await pipeline.learn(from: folder, source: source, knownAnalyses: knownAnalyses, written: written, rejectedRatings: rejectedRatings, intensity: intensity, sessionID: sessionID)
            // O que o app tinha feito em cada foto (para aprender com a diferença).
            var pairs: [(app: DevelopSettings, appPresetID: String?, final: DevelopSettings, finalPresetID: String?)] = []
            for index in result.examples.indices {
                let relative = result.relativePaths[result.examples[index].id] ?? result.examples[index].fileName
                guard let plan = appPlans[relative] else { continue }
                result.examples[index].appSettings = plan.settings
                result.examples[index].appPresetID = plan.presetID
                pairs.append((plan.settings, plan.presetID, result.examples[index].settings, result.examples[index].presetID))
            }
            let total = (try? store.addExamples(result.examples, to: profileID)) ?? 0
            guard let self else { return }
            self.learning = nil
            self.reloadPresetsAndExamples(for: profileID)
            if let sessionID, let index = self.sessions.firstIndex(where: { $0.id == sessionID }) {
                self.sessions[index].learnedAt = Date()
                self.saveLater(self.sessions[index].id)
                self.lightroomEdits[sessionID] = 0
            }
            let recognized = result.examples.filter { $0.presetID != nil }.count
            var message = "\(Format.photos(result.examples.count)) adicionadas como exemplo (o perfil agora tem \(total))."
            if !pairs.isEmpty {
                message += "\n\n" + CorrectionSummary.compute(pairs).text
            }
            if !result.examples.isEmpty {
                message += " Preset reconhecido em \(recognized) delas."
            }
            if result.withDenoise > 0 { message += " Denoise usado em \(result.withDenoise)." }
            if result.skippedUnedited > 0 { message += " \(Format.photos(result.skippedUnedited)) sem edição foram ignoradas." }
            if result.skippedRejected > 0 { message += " \(Format.photos(result.skippedRejected)) rejeitadas foram ignoradas." }
            if total >= LearningTrainer.minimumExamples {
                message += " O perfil está sendo treinado e avaliado em segundo plano."
                self.train(profileID: profileID, announce: false)
            }
            // As suas correções valem para o resto do mesmo evento: refaz a
            // pré-edição das fotos que você ainda não editou.
            let summary = message
            var replanned = false
            if let sessionID, !result.examples.isEmpty {
                replanned = self.replan(sessionID) { [weak self] report in
                    var text = summary
                    if report.written > 0 {
                        text += " \(Format.photos(report.written)) deste evento que você ainda não editou foram atualizadas com as suas correções."
                    }
                    self?.alert = AppAlert(title: "Aprendizado concluído", message: text)
                }
            }
            if !replanned {
                self.alert = AppAlert(title: "Aprendizado concluído", message: summary)
            }
        }
    }

    // MARK: - Treino e avaliação

    /// Calibra a comparação, treina o modelo e mede a precisão com as suas fotos.
    func train(profileID: UUID, announce: Bool = true) {
        guard training == nil, let profile = profile(profileID) else { return }
        let examples = profileStore.loadExamples(for: profileID)
        guard examples.count >= LearningTrainer.minimumExamples else {
            alert = AppAlert(
                title: "Poucos exemplos",
                message: "Para treinar e avaliar são necessárias pelo menos \(LearningTrainer.minimumExamples) fotos editadas. Este perfil tem \(examples.count)."
            )
            return
        }
        training = TrainingState(profileID: profileID, stage: "Preparando", fraction: 0)
        let presets = presets[profileID] ?? []
        let settings = profile.editing
        let store = profileStore
        let profileName = profile.name
        let context = PlanningContext(styleBook: profile.styleBook, recency: profile.editing.recency, now: Date())
        Task.detached(priority: .utility) { [weak self] in
            var lastUpdate = Date.distantPast
            let started = Date()
            var timed = LearningTrainer.run(examples: examples, presets: presets, settings: settings, context: context) { stage, fraction in
                let now = Date()
                guard now.timeIntervalSince(lastUpdate) > 0.15 || fraction >= 1 else { return }
                lastUpdate = now
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.training?.stage != stage { self.workPulses += 1 }
                    self.training = TrainingState(profileID: profileID, stage: stage, fraction: fraction, startedAt: self.training?.startedAt ?? Date())
                }
            }
            timed?.report.duration = Date().timeIntervalSince(started)
            let outcome = timed
            try? store.saveModel(outcome?.model, for: profileID)
            try? store.saveReport(outcome?.report, for: profileID)
            try? store.saveCorrector(outcome?.corrector, for: profileID)
            await MainActor.run {
                guard let self else { return }
                self.training = nil
                if let outcome, var profile = self.profile(profileID) {
                    profile.editing.neighborWeights = outcome.weights
                    self.save(profile)
                }
                self.reloadPresetsAndExamples(for: profileID)
                if let report = outcome?.report {
                    if announce {
                        self.alert = AppAlert(title: "Treino concluído", message: report.shortSummary)
                    } else {
                        // Treino em segundo plano: avisa quando termina.
                        Notifications.post(title: "Perfil \(profileName) atualizado", body: report.shortSummary)
                    }
                }
            }
        }
    }
}
