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
        if AppInfo.isDemo {
            DemoData.install(into: self)
            return
        }
        volumeMonitor.onChange = { [weak self] in self?.refreshCards(announce: true) }
        volumeMonitor.start()
        refreshCards(announce: false)
        Notifications.requestAuthorization()
    }

    /// Esconde o aviso de uma importação que já terminou.
    func dismissJob(_ id: UUID) {
        guard jobs[id]?.isRunning == false else { return }
        jobs[id] = nil
    }

    func reloadPresetsAndExamples(for id: UUID) {
        presets[id] = profileStore.loadPresets(for: id)
        exampleCounts[id] = profileStore.loadExamples(for: id).count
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
        let sessionID = UUID()
        let profileID = configuration.profile.id
        preferences.lastProfileID = profileID.uuidString
        preferences.lastCull = configuration.cull
        preferences.lastEdit = configuration.edit

        let placeholder = ImportSession(
            id: sessionID,
            eventName: configuration.eventName,
            folderPath: configuration.source.path,
            profileID: profileID,
            eventDate: configuration.eventDate,
            status: .copying
        )
        sessions.insert(placeholder, at: 0)
        jobs[sessionID] = JobProgress(phase: .scanning)
        selection = .session(sessionID)

        let pipeline = ImportPipeline(
            configuration: configuration,
            sessionID: sessionID,
            presets: presets[profileID] ?? [],
            examples: profileStore.loadExamples(for: profileID),
            progress: { @MainActor [weak self] progress in
                self?.jobs[sessionID] = progress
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
            self?.tasks[sessionID] = nil
        }
    }

    private func finishFailed(_ id: UUID, phase: JobProgress.Phase) {
        jobs[id] = JobProgress(phase: phase)
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            sessions[index].status = .failed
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
        for photoID in photoIDs {
            guard let photoIndex = session.photos.firstIndex(where: { $0.id == photoID }) else { continue }
            let automatic = session.photos[photoIndex].decision?.verdict ?? .keep
            session.photos[photoIndex].override = (verdict == automatic) ? nil : verdict
        }
        if let profile = profile(session.profileID), session.status == .ready {
            ImportPipeline.writeSidecars(&session, profile: profile, only: Set(photoIDs))
        }
        sessions[index] = session
        try? sessionStore.save(session)
    }

    /// Refaz seleção e pré-edição com as configurações atuais do perfil,
    /// mantendo as escolhas manuais. Fotos já editadas no Lightroom não mudam.
    func reprocess(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let profile = profile(sessions[index].profileID) else { return }
        var session = sessions[index]
        ImportPipeline.decide(&session, profile: profile, cull: true, edit: true, presets: presets[profile.id] ?? [], examples: profileStore.loadExamples(for: profile.id))
        let written = ImportPipeline.writeSidecars(&session, profile: profile)
        sessions[index] = session
        try? sessionStore.save(session)
        let untouched = session.photos.count - written
        if untouched > 0 {
            alert = AppAlert(
                title: "Ajustes atualizados",
                message: "\(Format.photos(written)) atualizadas. \(Format.photos(untouched)) já tinham edições suas no Lightroom e não foram alteradas."
            )
        }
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
            if var profile = profile(profileID), profile.editing.defaultPresetID == nil, let first = result.imported.first {
                profile.editing.defaultPresetID = first.id
                save(profile)
            }
            var message = "\(result.imported.count) preset(s) importado(s)."
            if !result.skipped.isEmpty {
                message += " \(result.skipped.count) arquivo(s) ignorado(s) por não serem presets de revelação."
            }
            alert = AppAlert(title: "Presets", message: message)
        } catch {
            alert = AppAlert(title: "Não foi possível importar", message: error.localizedDescription)
        }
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
    }

    func clearExamples(of profileID: UUID) {
        try? profileStore.saveExamples([], for: profileID)
        reloadPresetsAndExamples(for: profileID)
    }

    // MARK: - Aprendizado

    func learn(fromFolder folder: URL, profileID: UUID) {
        runLearning(profileID: profileID, folder: folder, knownAnalyses: [:], untouched: [:])
    }

    /// Aprende com as edições que você fez no Lightroom nas fotos deste evento.
    func learn(fromSession sessionID: UUID) {
        guard let session = session(sessionID) else { return }
        var analyses: [String: PhotoAnalysis] = [:]
        var untouched: [String: String] = [:]
        for photo in session.photos {
            if let analysis = photo.analysis { analyses[photo.id] = analysis }
            if let hash = photo.writtenSidecarHash { untouched[photo.id] = hash }
        }
        runLearning(profileID: session.profileID, folder: session.folderURL, knownAnalyses: analyses, untouched: untouched)
    }

    private func runLearning(profileID: UUID, folder: URL, knownAnalyses: [String: PhotoAnalysis], untouched: [String: String]) {
        guard learning == nil else { return }
        learning = LearningState(profileID: profileID, completed: 0, total: 0)
        let pipeline = LearningPipeline(presets: presets[profileID] ?? []) { @MainActor [weak self] done, total in
            self?.learning = LearningState(profileID: profileID, completed: done, total: total)
        }
        let store = profileStore
        Task { [weak self] in
            let result = await pipeline.learn(from: folder, knownAnalyses: knownAnalyses, untouchedHashes: untouched)
            let total = (try? store.addExamples(result.examples, to: profileID)) ?? 0
            guard let self else { return }
            self.learning = nil
            self.reloadPresetsAndExamples(for: profileID)
            let recognized = result.examples.filter { $0.presetID != nil }.count
            var message = "\(Format.photos(result.examples.count)) adicionadas como exemplo (o perfil agora tem \(total))."
            if !result.examples.isEmpty {
                message += " Preset reconhecido em \(recognized) delas."
            }
            if result.skippedUnedited > 0 { message += " \(Format.photos(result.skippedUnedited)) sem edição foram ignoradas." }
            if result.skippedRejected > 0 { message += " \(Format.photos(result.skippedRejected)) rejeitadas foram ignoradas." }
            self.alert = AppAlert(title: "Aprendizado concluído", message: message)
        }
    }
}
