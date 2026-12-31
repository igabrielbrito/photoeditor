import Foundation
import PhotoEditorCore

public extension AppModel {
    /// Pasta onde o Lightroom e o Camera Raw guardam os seus presets.
    nonisolated static var lightroomPresetsFolder: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Adobe/CameraRaw/Settings", isDirectory: true)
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
            log.write("não salvou o perfil: \(error.localizedDescription)")
            alert = AppAlert(title: tr("Não foi possível salvar o perfil"), message: error.localizedDescription)
        }
    }

    @discardableResult
    func addProfile(copying source: Profile? = nil) -> Profile {
        var profile = source ?? Profile(name: tr("Novo Perfil"))
        profile.id = UUID()
        profile.createdAt = Date()
        if let source {
            profile.name = tr("\(source.name) (cópia)")
            _ = try? profileStore.importPresets(from: [profileStore.presetsFolder(for: source.id)], into: profile.id)
        }
        save(profile)
        loadKnowledge(of: profile.id)
        return profile
    }

    /// Apaga um perfil. Os eventos dele continuam com a cópia que guardaram, e
    /// dá para desfazer.
    func deleteProfile(_ id: UUID) {
        guard let profile = profile(id), profiles.count > 1 else { return }
        guard learning?.profileID != id, training?.profileID != id else {
            alert = AppAlert(title: tr("“\(profile.name)” está aprendendo"), message: tr("Espere terminar para apagar o perfil."))
            return
        }
        Task { [weak self] in
            guard let self, let folder = await self.takeProfileOut(id) else { return }
            self.record(UndoStep(name: tr("Apagar “\(profile.name)”"), change: .restoreProfile(id, from: folder)))
        }
    }

    // MARK: - Presets

    func importPresets(_ urls: [URL], into id: UUID) {
        let store = profileStore
        Task { [weak self] in
            let outcome = await Disk.run { Result { try store.importPresets(from: urls, into: id) } }
            guard let self else { return }
            switch outcome {
            case let .failure(error):
                self.alert = AppAlert(title: tr("Não foi possível importar"), message: error.localizedDescription)
            case let .success(result):
                await self.presetsChanged(id)
                self.flashWorkGlow()
                // Preset padrão: o primeiro colorido (um P&B deixaria tudo cinza).
                if var profile = self.profile(id), profile.editing.defaultPresetID == nil,
                   let first = result.imported.first(where: { !Monochrome.isMonochrome($0) }) ?? result.imported.first {
                    profile.editing.defaultPresetID = first.id
                    self.save(profile)
                }
                var message = result.imported.count == 1 ? tr("1 preset importado.") : tr("\(Format.number(result.imported.count)) presets importados.")
                if !result.skipped.isEmpty {
                    message += result.skipped.count == 1 ? tr(" 1 arquivo não é um preset de revelação e ficou de fora.") : tr(" \(Format.number(result.skipped.count)) arquivos não são presets de revelação e ficaram de fora.")
                }
                self.alert = AppAlert(title: tr("Presets"), message: message)
            }
        }
    }

    func removePreset(_ preset: LightroomPreset, from id: UUID) {
        guard let fileName = preset.fileName else { return }
        try? profileStore.removePreset(fileName: fileName, from: id)
        Task { await presetsChanged(id) }
    }

    /// Nomes dos presets de um perfil.
    func presetNames(_ id: UUID) -> [String: String] {
        Dictionary((presets[id] ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Fotos de exemplo

    /// Esquece as fotos de exemplo do perfil (uma cópia fica guardada em Ajustes).
    func clearExamples(of id: UUID) {
        let store = profileStore, safety = safety
        Task { [weak self] in
            await Disk.run {
                _ = try? safety.backUpProfiles(reason: "antes de esquecer os exemplos")
                try? store.saveExamples([], for: id)
                try? store.saveModel(nil, for: id)
                try? store.saveCorrector(nil, for: id)
                try? store.saveReport(nil, for: id)
            }
            await self?.reloadKnowledge(of: id)
        }
    }

    // MARK: - Câmeras e estilos

    /// Câmeras que aparecem nos exemplos e nos eventos do perfil, com quantas fotos.
    func cameras(of id: UUID) -> [CameraCount] {
        CameraCount.merged([exampleCameras[id] ?? []] + sessions.filter { $0.profileID == id }.map(\.summary.cameras))
    }

    /// Separa o perfil em estilos: a câmera com mais fotos fica com "Meu estilo"
    /// e cada outra ganha um estilo com o nome dela (dá para renomear).
    func createStyles(for id: UUID) {
        guard var profile = profile(id), !profile.styleBook.isActive else { return }
        let cameras = cameras(of: id)
        var book = profile.styleBook
        if book.styles.isEmpty { book.styles = [PhotoStyle(name: tr("Meu estilo"))] }
        if let key = cameras.first?.identity.primaryKey { book.assignments[key] = book.styles[0].id }
        for camera in cameras.dropFirst() {
            guard let key = camera.identity.primaryKey else { continue }
            let style = PhotoStyle(name: camera.identity.model.map { tr("Estilo da \($0)") } ?? tr("Estilo da câmera"))
            book.styles.append(style)
            book.assignments[key] = style.id
        }
        if book.styles.count == 1 { book.styles.append(PhotoStyle(name: tr("Outro estilo"))) }
        profile.styleBook = book
        save(profile)
    }

    /// Foto que representa o perfil: a capa do evento mais recente dele.
    func profileCover(_ id: UUID) -> URL? {
        for session in sessions where session.profileID == id && session.status == .ready {
            if let cover = cover(of: session) { return cover }
        }
        return nil
    }

    /// Miniatura da foto que representa o evento.
    func cover(of session: ImportSession) -> URL? {
        session.summary.cover.map { thumbnail($0, in: session.id) }
    }

    /// Miniatura de uma foto do evento.
    func thumbnail(_ photoID: String, in id: UUID) -> URL {
        place.thumbnails(for: id).file(photoID + ".jpg")
    }
}

extension AppModel {
    // MARK: - O que cada perfil sabe

    /// Lê (em segundo plano) os presets e o que o perfil aprendeu.
    @discardableResult
    func loadKnowledge(of id: UUID) -> Task<Void, Never> {
        knowledgeLoads.add(id) { [weak self] in await self?.readKnowledge(of: id) }
    }

    func reloadKnowledge(of id: UUID) async { await loadKnowledge(of: id).value }

    private func readKnowledge(of id: UUID) async {
        let store = profileStore, learned = lessonsLearned[id]
        let known = await Disk.run {
            let presets = store.loadPresets(for: id), examples = store.examplesInfo(for: id), reviews = store.loadReviews(for: id)
            let training = store.loadSelection(for: id), teaching = reviews.teaching(nil)
            let feedback = teaching.flatMap(\.feedback)
            let calibration = feedback.isEmpty ? nil : CullingCalibration.compute(feedback)
            let isBehind = training.map { $0.signature != teaching.signature } ?? !feedback.isEmpty
            return (presets: presets, examples: examples, model: store.loadModel(for: id), corrector: store.loadCorrector(for: id), report: store.loadReport(for: id), training: training, calibration: calibration, isBehind: isBehind)
        }
        showProblems()
        guard profile(id) != nil else { return }
        presets[id] = known.presets
        exampleCounts[id] = known.examples.teaching
        exampleCameras[id] = known.examples.cameras
        models[id] = known.model
        correctors[id] = known.corrector
        reports[id] = known.report
        // Enquanto lia, o app aprendeu com revisões mais novas: vale o que ele já sabe.
        guard lessonsLearned[id] == learned else { return }
        selectionModels[id] = known.training?.model
        selectionLearning[id] = known.training.map { SelectionLearningState(outcome: $0.outcome) }
        reviewResults[id] = known.calibration
        // O app fechou (ou o perfil foi apagado) antes de aprender com todas as revisões guardadas.
        if known.isBehind { Task { await learnFromReviews(profileID: id) } }
    }

    /// Tudo o que serve para escolher e pré-editar as fotos deste evento.
    func knowledge(for session: ImportSession) async -> ProfileKnowledge {
        let id = session.profileID, event = session.id
        await knowledgeLoads.wait(for: id)
        // O evento acabou de trocar de perfil: o que vale só para ele está vindo junto.
        await reviewSaves.wait(for: event)
        let store = profileStore
        // As correções de outros eventos só valem aqui se ensinaram o perfil.
        let examples = await Disk.run { store.loadExamples(for: id).teaching(event) }
        let selection = await selectionModel(for: session)
        return ProfileKnowledge(presets: presets[id] ?? [], examples: examples, model: models[id], method: reports[id]?.bestMethod, corrector: correctors[id], selection: selection)
    }

    /// Exemplos lidos antes dos presets (ou de um preset que saiu) ganham o
    /// preset que combina com eles; o perfil é treinado de novo se mudou algo.
    private func presetsChanged(_ id: UUID) async {
        let store = profileStore
        let total = await Disk.run { () -> Int? in
            let presets = store.loadPresets(for: id), examples = store.loadExamples(for: id)
            let updated = PresetMatcher.rematch(examples, presets: presets)
            guard updated != examples else { return nil }
            try? store.saveExamples(updated, for: id)
            return updated.count
        }
        await reloadKnowledge(of: id)
        if let total, total >= LearningTrainer.minimumExamples { train(profileID: id, announce: false) }
    }

    // MARK: - Apagar e voltar

    /// Tira o perfil do app e guarda a pasta dele. Os eventos dele ficam com uma cópia dos ajustes.
    func takeProfileOut(_ id: UUID) async -> URL? {
        // O que você acabou de ensinar ainda vai para a pasta dele.
        for session in sessions where session.profileID == id { await reviewSaves.wait(for: session.id) }
        guard let profile = profile(id), profiles.count > 1 else { return nil }
        for session in sessions where session.profileID == id { update(session.id) { $0.profileSnapshot = profile } }
        let store = profileStore, folder = newRemovedFolder()
        let moved = await Disk.run { (try? store.delete(id, keepingIn: folder)) != nil }
        guard moved else {
            alert = AppAlert(title: tr("Não foi possível apagar o perfil"), message: tr("O macOS não deixou mover os arquivos dele."))
            return nil
        }
        profiles.removeAll { $0.id == id }
        presets[id] = nil
        exampleCounts[id] = nil
        exampleCameras[id] = nil
        reports[id] = nil
        models[id] = nil
        correctors[id] = nil
        selectionModels[id] = nil
        selectionLearning[id] = nil
        reviewResults[id] = nil
        return folder
    }

    func bringBackProfile(_ id: UUID, from folder: URL) async -> Bool {
        let store = profileStore
        guard let profile = await Disk.run({ (try? store.restore(id, from: folder)) ?? nil }), self.profile(id) == nil else { return false }
        profiles.append(profile)
        profiles.sort { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        await reloadKnowledge(of: id)
        Task { await profilesCameBack([id]) }
        return true
    }

    /// Enquanto estes perfis não estavam aqui, você pode ter revisado os eventos
    /// deles ou passado algum para outro perfil: o que você ensinou vai para o
    /// lugar certo.
    func profilesCameBack(_ ids: [UUID]) async {
        let store = profileStore
        for id in ids {
            let events = await Disk.run { store.eventsWithLessons(in: id) }
            for event in sessions where event.profileID != id && events.contains(event.id) { update(event.id) { $0.reviewsChanged = true } }
        }
        await learnWaitingReviews()
    }
}
