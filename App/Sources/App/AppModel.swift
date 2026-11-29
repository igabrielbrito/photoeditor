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
    /// Atualizações do app.
    let updater = Updater()
    /// Brilho da borda depois de um trabalho: assenta colorido e apaga.
    var workGlowSettling = false
    /// Brilho curto para trabalhos rápidos (ajustar a seleção, importar presets).
    var workGlowFlashing = false
    /// Aumenta a cada passo do trabalho (ondulações no brilho).
    var workPulses = 0
    @ObservationIgnored private var workGlowToken = 0
    @ObservationIgnored private var pendingWrites: [UUID: Task<Void, Never>] = [:]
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
        // Uma cópia só, em Aplicativos (depois que a janela abrir).
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            AppLocation.checkAtLaunch()
        }
        startUpdateChecks()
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
        for photoIndex in sessions[index].photos.indices where all || sessions[index].photos[photoIndex].analysis?.tone == nil {
            sessions[index].photos[photoIndex].analysis = nil
            sessions[index].photos[photoIndex].error = nil
        }
        try? sessionStore.save(sessions[index])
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
            try? sessionStore.save(sessions[index])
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
        try? sessionStore.save(session)
    }

    func session(_ id: UUID) -> ImportSession? {
        sessions.first(where: { $0.id == id })
    }

    func profile(_ id: UUID) -> Profile? {
        profiles.first(where: { $0.id == id })
    }

    // MARK: - Revisão

    /// Marca uma foto como mantida/rejeitada (nil = volta à decisão automática)
    /// e atualiza o XMP na hora.
    func setVerdict(_ verdict: Verdict?, for photoIDs: [String], in sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        var session = sessions[index]
        var feedback: [CullFeedback] = []
        for photoID in photoIDs {
            guard let photoIndex = session.photos.firstIndex(where: { $0.id == photoID }) else { continue }
            let automatic = session.photos[photoIndex].decision?.verdict ?? .keep
            session.photos[photoIndex].override = (verdict == automatic) ? nil : verdict
            if session.status == .ready, let item = CullFeedback(photo: session.photos[photoIndex], sessionID: sessionID, chosen: verdict ?? automatic) {
                feedback.append(item)
            }
        }
        recordFeedback(feedback, profileID: session.profileID)
        if let profile = profile(session.profileID), session.status == .ready {
            ImportPipeline.writeSidecars(&session, profile: profile, presetNames: presetNames(profile.id), only: Set(photoIDs))
        }
        sessions[index] = session
        try? sessionStore.save(session)
    }

    /// Na revisão rápida, você confirmou a decisão do app (→): também ensina.
    func confirmVerdict(of photoID: String, in sessionID: UUID) {
        guard let session = session(sessionID), session.status == .ready,
              let photo = session.photos.first(where: { $0.id == photoID }),
              let item = CullFeedback(photo: photo, sessionID: sessionID, chosen: photo.verdict) else { return }
        recordFeedback([item], profileID: session.profileID)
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
        try? profileStore.saveFeedback(list, for: profileID)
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
            let written = ImportPipeline.writeSidecars(&session, profile: profile, presetNames: presetNames(profile.id), only: [photoID])
            if written == 0 {
                alert = AppAlert(
                    title: "XMP não atualizado",
                    message: "\(photoID) já tem edições suas no Lightroom, então o arquivo não foi alterado. A versão escolhida fica guardada aqui."
                )
            }
        }
        sessions[index] = session
        try? sessionStore.save(session)
    }

    /// Nomes dos presets de um perfil (para as palavras-chave "testar …").
    func presetNames(_ profileID: UUID) -> [String: String] {
        Dictionary((presets[profileID] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Refaz seleção e pré-edição com as configurações atuais do perfil,
    /// mantendo as escolhas manuais. Fotos já editadas no Lightroom não mudam.
    func reprocess(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let profile = profile(sessions[index].profileID) else { return }
        var session = sessions[index]
        ImportPipeline.decide(&session, profile: profile, cull: true, edit: true, presets: presets[profile.id] ?? [], examples: profileStore.loadExamples(for: profile.id), model: models[profile.id], preferredMethod: reports[profile.id]?.bestMethod, corrector: correctors[profile.id])
        let written = ImportPipeline.writeSidecars(&session, profile: profile, presetNames: presetNames(profile.id))
        sessions[index] = session
        try? sessionStore.save(session)
        flashWorkGlow()
        let untouched = session.photos.count - written
        if untouched > 0 {
            alert = AppAlert(
                title: "Ajustes atualizados",
                message: "\(Format.photos(written)) atualizadas. \(Format.photos(untouched)) já tinham edições suas no Lightroom e não foram alteradas."
            )
        }
    }

    /// Refaz a pré-edição de um evento com os exemplos atuais, sem avisos.
    /// Fotos editadas no Lightroom não mudam. Devolve quantas foram atualizadas.
    @discardableResult
    func reapplyEdits(_ sessionID: UUID) -> Int {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let profile = profile(sessions[index].profileID), sessions[index].status == .ready else { return 0 }
        var session = sessions[index]
        ImportPipeline.decide(&session, profile: profile, cull: true, edit: true, presets: presets[profile.id] ?? [], examples: profileStore.loadExamples(for: profile.id), model: models[profile.id], preferredMethod: reports[profile.id]?.bestMethod, corrector: correctors[profile.id])
        let written = ImportPipeline.writeSidecars(&session, profile: profile, presetNames: presetNames(profile.id))
        sessions[index] = session
        try? sessionStore.save(session)
        flashWorkGlow()
        return written
    }

    // MARK: - Ajustar a seleção de um evento

    /// Refaz só a seleção do evento com outras configurações. É rápido (usa a
    /// análise guardada); os XMP são regravados logo depois, e fotos já
    /// editadas no Lightroom continuam protegidas.
    func applyCulling(_ settings: CullingSettings, to sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let profile = profile(sessions[index].profileID) else { return }
        var session = sessions[index]
        session.cullingOverride = settings == profile.culling ? nil : settings
        let decisions = CullingEngine.evaluate(session.photos.compactMap(\.analysis), settings: settings, output: profile.output)
        for photoIndex in session.photos.indices {
            if let decision = decisions[session.photos[photoIndex].id] { session.photos[photoIndex].decision = decision }
        }
        sessions[index] = session
        flashWorkGlow()
        scheduleSidecarWrite(sessionID)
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
            try? sessionStore.save(sessions[index])
        }
    }

    /// Grava os XMP um instante depois da última mudança (enquanto você ajusta, não grava a cada clique).
    private func scheduleSidecarWrite(_ sessionID: UUID) {
        pendingWrites[sessionID]?.cancel()
        pendingWrites[sessionID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            self.writeSidecarsNow(sessionID)
        }
    }

    /// Grava na hora os XMP que estavam esperando.
    func flushPendingWrites() {
        for (sessionID, task) in pendingWrites {
            task.cancel()
            writeSidecarsNow(sessionID)
        }
    }

    private func writeSidecarsNow(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }), let profile = profile(sessions[index].profileID) else { return }
        var session = sessions[index]
        if session.status == .ready {
            ImportPipeline.writeSidecars(&session, profile: profile, presetNames: presetNames(profile.id))
        }
        sessions[index] = session
        try? sessionStore.save(session)
        pendingWrites[sessionID] = nil
        workPulses += 1
    }

    // MARK: - Correções no Lightroom

    /// Conta as fotos do evento que você editou no Lightroom (o XMP mudou
    /// depois que o app gravou) desde o último aprendizado.
    func checkLightroomEdits(_ sessionID: UUID) {
        guard !AppInfo.isDemo, let session = session(sessionID), session.status == .ready, jobs[sessionID]?.isRunning != true else { return }
        let photos = session.photos.compactMap { photo -> (String, String)? in photo.writtenSidecarHash.map { (photo.id, $0) } }
        let folder = session.folderURL
        let since = session.learnedAt
        Task.detached(priority: .utility) { [weak self] in
            var count = 0
            for (id, hash) in photos {
                let url = Sidecar.sidecarURL(for: folder.appendingPathComponent(id))
                guard let data = try? Data(contentsOf: url), ContentHash.hex(ContentHash.fnv1a64(data)) != hash else { continue }
                if let since, let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified <= since { continue }
                count += 1
            }
            await self?.setLightroomEdits(count, for: sessionID)
        }
    }

    private func setLightroomEdits(_ count: Int, for sessionID: UUID) {
        lightroomEdits[sessionID] = count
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
        sessionStore.delete(id)
        try? FileManager.default.removeItem(at: AppInfo.thumbnailsDirectory(for: id))
        if selection == .session(id) { selection = .home }
    }

    func openInLightroom(_ session: ImportSession) {
        Lightroom.open(folder: session.folderURL)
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
        runLearning(profileID: profileID, folder: folder, source: folder.lastPathComponent, knownAnalyses: [:], untouched: [:])
    }

    /// Aprende com as edições que você fez no Lightroom nas fotos deste evento.
    func learn(fromSession sessionID: UUID) {
        guard let session = session(sessionID) else { return }
        var analyses: [String: PhotoAnalysis] = [:]
        var untouched: [String: String] = [:]
        for photo in session.photos {
            if let analysis = photo.analysis { analyses[photo.id] = analysis }
            if let hash = photo.writtenSidecarHash { untouched[photo.id] = hash }
            // Cópias com a versão alternativa que você não mexeu também não são edições suas.
            if let file = photo.alternativeFile, let hash = photo.alternativeSidecarHash { untouched[file] = hash }
        }
        var plans: [String: EditPlan] = [:]
        for photo in session.photos { if let plan = photo.plan { plans[photo.id] = plan } }
        runLearning(profileID: session.profileID, folder: session.folderURL, source: session.eventName, knownAnalyses: analyses, untouched: untouched, appPlans: plans, sessionID: sessionID)
    }

    private func runLearning(profileID: UUID, folder: URL, source: String, knownAnalyses: [String: PhotoAnalysis], untouched: [String: String], appPlans: [String: EditPlan] = [:], sessionID: UUID? = nil) {
        guard learning == nil else { return }
        learning = LearningState(profileID: profileID, completed: 0, total: 0)
        let pipeline = LearningPipeline(presets: presets[profileID] ?? [], analysis: analysisPlan) { @MainActor [weak self] done, total in
            self?.learning = LearningState(profileID: profileID, completed: done, total: total, startedAt: self?.learning?.startedAt ?? Date())
            if done % 4 == 0 { self?.workPulses += 1 }
        }
        let store = profileStore
        Task { [weak self] in
            var result = await pipeline.learn(from: folder, source: source, knownAnalyses: knownAnalyses, untouchedHashes: untouched, sessionID: sessionID)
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
                try? self.sessionStore.save(self.sessions[index])
                self.lightroomEdits[sessionID] = 0
            }
            // As suas correções valem para o resto do mesmo evento: refaz a
            // pré-edição das fotos que você ainda não editou.
            var refreshed = 0
            if let sessionID, !result.examples.isEmpty {
                refreshed = self.reapplyEdits(sessionID)
            }
            let recognized = result.examples.filter { $0.presetID != nil }.count
            var message = "\(Format.photos(result.examples.count)) adicionadas como exemplo (o perfil agora tem \(total))."
            if !pairs.isEmpty {
                message += "\n\n" + CorrectionSummary.compute(pairs).text
            }
            if !result.examples.isEmpty {
                message += " Preset reconhecido em \(recognized) delas."
            }
            if refreshed > 0 {
                message += " \(Format.photos(refreshed)) deste evento que você ainda não editou foram atualizadas com as suas correções."
            }
            if result.withDenoise > 0 { message += " Denoise usado em \(result.withDenoise)." }
            if result.skippedUnedited > 0 { message += " \(Format.photos(result.skippedUnedited)) sem edição foram ignoradas." }
            if result.skippedRejected > 0 { message += " \(Format.photos(result.skippedRejected)) rejeitadas foram ignoradas." }
            if total >= LearningTrainer.minimumExamples {
                message += " O perfil está sendo treinado e avaliado em segundo plano."
                self.train(profileID: profileID, announce: false)
            }
            self.alert = AppAlert(title: "Aprendizado concluído", message: message)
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
