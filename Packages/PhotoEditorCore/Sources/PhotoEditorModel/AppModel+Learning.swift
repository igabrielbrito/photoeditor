import Foundation
import PhotoEditorCore

public extension AppModel {
    // MARK: - Aprender com as suas edições

    func learn(fromFolder folder: URL, profileID: UUID) {
        guard learning == nil else { return }
        learning = LearningState(profileID: profileID, completed: 0, total: 0)
        Task {
            let request = LearningPipeline.Request(folder: folder, source: folder.lastPathComponent)
            await learn(request, from: await Disk.run { LearningPipeline.read(request) }, profileID: profileID)
        }
    }

    /// Aprende com as edições que você fez no Lightroom nas fotos deste evento.
    func learn(fromSession id: UUID) {
        guard learning == nil, let profileID = session(id)?.profileID, profile(profileID) != nil else { return }
        learning = LearningState(profileID: profileID, completed: 0, total: 0)
        Task { await learnNow(fromSession: id, profileID: profileID) }
    }
}

extension AppModel {
    /// - Parameter quietly: só guarda os exemplos, sem avisar nem refazer o evento.
    func learnNow(fromSession id: UUID, profileID: UUID, quietly: Bool = false) async {
        // O app grava antes o que faltava: o que sobrar de diferente é seu.
        guard await loadPhotos(of: id), let marks = session(id).flatMap(profile(of:))?.output.rejectMarking,
              let (read, mark) = await readingSidecars(id, { _, session in
                  let request = Self.request(for: session, rejectMarking: marks)
                  return (request: request, reading: LearningPipeline.read(request))
              }) else {
            learning = nil
            return
        }
        var reading = read.reading
        // Ele não parou de gravar edições enquanto lia: uma dele não pode ensinar como se fosse sua.
        if let requests = sidecarRequests[id], requests.editsChanged(since: mark) { reading.edits.removeAll { requests.touched($0.relative, since: mark) } }
        // As que a última conferência ainda não tinha visto também são suas.
        if let session = session(id) { lightroomEdited[id, default: []].formUnion(Set(session.photos.map(\.id)).intersection(reading.edits.map(\.relative))) }
        await learn(read.request, from: reading, profileID: profileID, quietly: quietly)
    }

    /// O que o app sabe do evento, para separar as edições suas.
    nonisolated private static func request(for session: ImportSession, rejectMarking: OutputSettings.RejectMarking) -> LearningPipeline.Request {
        var request = LearningPipeline.Request(folder: session.folderURL, source: session.eventName)
        for photo in session.photos {
            if let analysis = photo.timedAnalysis { request.knownAnalyses[photo.id] = analysis }
            request.written[photo.id] = photo.sidecarReference
            if photo.override == .reject { request.rejected.insert(photo.id) }
            // Cópias com a outra versão que você não mexeu também não são edições suas.
            if let file = photo.alternativeFile, let reference = SidecarBatch.alternativeReference(photo) { request.written[file] = reference }
        }
        if rejectMarking == .oneStar { request.rejectedRatings.insert(1) }
        request.intensity = session.intensity ?? .full
        request.event = session.id
        request.scope = session.scopeOfCorrections == .profile ? nil : session.scopeOfCorrections
        return request
    }

    private func learn(_ request: LearningPipeline.Request, from reading: LearningPipeline.Reading, profileID: UUID, quietly: Bool = false) async {
        await knowledgeLoads.wait(for: profileID)
        let started = Date()
        let pipeline = LearningPipeline(presets: presets[profileID] ?? [], analyzer: tools.analyzer(nil, false, false, true), plan: analysisPlan) { @MainActor [weak self] done, total in
            guard let self, self.learning != nil else { return }
            self.learning = LearningState(profileID: profileID, completed: done, total: total, startedAt: started)
            if done % 4 == 0 { self.workPulses += 1 }
        }
        var result = await pipeline.learn(request, from: reading)
        let plans = request.event.flatMap { session($0) }.map { event in
            Dictionary(event.photos.compactMap { photo in photo.plan.map { (photo.id, $0) } }, uniquingKeysWith: { first, _ in first })
        } ?? [:]
        // O que o app tinha feito em cada foto (para aprender com a diferença).
        var pairs: [(app: DevelopSettings, appPresetID: String?, final: DevelopSettings, finalPresetID: String?)] = []
        for index in result.examples.indices {
            let relative = result.relativePaths[result.examples[index].id] ?? result.examples[index].fileName
            guard let plan = plans[relative] else { continue }
            result.examples[index].appSettings = plan.settings
            result.examples[index].appPresetID = plan.presetID
            pairs.append((plan.settings, plan.presetID, result.examples[index].settings, result.examples[index].presetID))
        }
        let store = profileStore, examples = result.examples
        let saved = await Disk.run { Result { try store.addExamples(examples, to: profileID) } }
        learning = nil
        await reloadKnowledge(of: profileID)
        if case let .failure(error) = saved {
            // Você apagou o perfil enquanto isso: não há o que avisar.
            if profile(profileID) != nil { alert = AppAlert(title: tr("Não foi possível guardar os exemplos"), message: error.localizedDescription) }
            return
        }
        let total = exampleCounts[profileID] ?? 0
        log.write("aprendeu com \(examples.count) fotos (o perfil tem \(total))")
        if let id = request.event {
            update(id) {
                $0.learnedAt = reading.startedAt
                $0.lastActivityAt = Date()
            }
            lightroomEdits[id] = 0
            // Enquanto aprendia, você trocou o perfil do evento ou respondeu para quem isso vale.
            if let now = session(id), now.profileID != profileID {
                moveLessons(of: id)
            } else if let now = session(id), now.scopeOfCorrections != request.scope ?? .profile {
                follow(now.scopeOfCorrections, withCorrectionsOf: id, in: profileID)
            }
        }
        guard !quietly else { return }
        let willTrain = total >= LearningTrainer.minimumExamples && !examples.isEmpty && request.scope == nil
        let summary = Self.summary(of: result, pairs: pairs, scope: request.scope, profile: (profile(profileID)?.name ?? "", total), trains: willTrain)
        if willTrain { train(profileID: profileID, announce: false) }
        // As suas correções valem para o resto do mesmo evento: refaz a
        // pré-edição das fotos que você ainda não editou.
        if let id = request.event, !examples.isEmpty {
            let replanned = replan(id, name: tr("Aprender com as Correções")) { [weak self] report in
                var text = summary
                if report.written > 0 {
                    text += "\n\n" + (report.written == 1
                        ? tr("Com isso, 1 foto deste evento que você ainda não editou foi atualizada.")
                        : tr("Com isso, \(Format.photos(report.written)) deste evento que você ainda não editou foram atualizadas."))
                }
                self?.alert = AppAlert(title: tr("Aprendizado concluído"), message: text)
            }
            if replanned { return }
        }
        alert = AppAlert(title: tr("Aprendizado concluído"), message: summary)
    }

    private static func summary(of result: LearningPipeline.Result, pairs: [(app: DevelopSettings, appPresetID: String?, final: DevelopSettings, finalPresetID: String?)], scope: LearningScope?, profile: (name: String, total: Int), trains: Bool) -> String {
        var parts: [String] = []
        if result.examples.isEmpty {
            parts.append(tr("Nenhuma foto com edição sua foi encontrada."))
        } else {
            let count = result.examples.count, photos = Format.photos(count)
            if scope == nil {
                let total = Format.number(profile.total)
                parts.append(count == 1 ? tr("1 foto virou exemplo (o perfil agora tem \(total)).") : tr("\(photos) viraram exemplo (o perfil agora tem \(total))."))
            } else {
                parts.append(count == 1 ? tr("1 foto virou exemplo deste evento.") : tr("\(photos) viraram exemplo deste evento."))
            }
            let recognized = result.examples.filter { $0.presetID != nil }.count
            parts.append(tr("Preset reconhecido em \(Format.number(recognized))."))
        }
        if result.withDenoise > 0 { parts.append(tr("Denoise usado em \(Format.number(result.withDenoise)).")) }
        func add(_ count: Int, one: String, many: (String) -> String) {
            if count > 0 { parts.append(count == 1 ? one : many(Format.photos(count))) }
        }
        add(result.skippedUnedited, one: tr("1 foto sem edição sua ficou de fora."), many: { tr("\($0) sem edição sua ficaram de fora.") })
        add(result.skippedRejected, one: tr("1 foto rejeitada ficou de fora."), many: { tr("\($0) rejeitadas ficaram de fora.") })
        add(result.failed, one: tr("1 foto não abriu."), many: { tr("\($0) não abriram.") })
        var text = parts.joined(separator: " ")
        if !pairs.isEmpty { text += "\n\n" + CorrectionSummary.compute(pairs).text }
        if trains { text += tr("\n\nO perfil está sendo treinado em segundo plano.") }
        if scope == .pending, !result.examples.isEmpty { text += tr("\n\nPor enquanto, isso vale só para este evento. Daqui a alguns dias, o app pergunta se vale também para o perfil \(profile.name).") }
        return text
    }
}

// MARK: - Treino e avaliação

public extension AppModel {
    /// Calibra a comparação, treina o modelo e mede a precisão com as suas fotos.
    func train(profileID: UUID, announce: Bool = true) {
        guard training == nil, profile(profileID) != nil else { return }
        training = TrainingState(profileID: profileID, stage: tr("Preparando"), fraction: 0)
        Task { await trainNow(profileID: profileID, announce: announce) }
    }
}

extension AppModel {
    /// - Parameters:
    ///   - announce: mostra o resultado numa janela (você pediu).
    ///   - notify: sem janela, avisa pela Central de Notificações.
    func trainNow(profileID: UUID, announce: Bool, notify: Bool = true) async {
        defer { training = nil }
        await knowledgeLoads.wait(for: profileID)
        let store = profileStore
        let examples = await Disk.run { store.loadExamples(for: profileID).teaching(nil) }
        guard let profile = profile(profileID) else { return }
        guard examples.count >= LearningTrainer.minimumExamples else {
            if announce {
                alert = AppAlert(title: tr("Poucos exemplos"), message: tr("Para treinar são necessárias pelo menos \(LearningTrainer.minimumExamples) fotos editadas por você. Este perfil tem \(examples.count)."))
            }
            if hasTraining(profileID) {
                // As correções que tinham treinado o perfil não valem mais para ele.
                await Disk.run {
                    try? store.saveModel(nil, for: profileID)
                    try? store.saveReport(nil, for: profileID)
                    try? store.saveCorrector(nil, for: profileID)
                }
                await reloadKnowledge(of: profileID)
            }
            return
        }
        log.write("treino com \(examples.count) exemplos")
        let presets = presets[profileID] ?? [], settings = profile.editing, started = Date()
        let context = PlanningContext(styleBook: profile.styleBook, recency: profile.editing.recency, now: started)
        let analyzer = tools.analyzer(nil, false, true, true)
        let outcome = await Task.detached(priority: .utility) { [weak self] in
            let revision = analyzer.printRevision
            var lastUpdate = Date.distantPast
            var outcome = LearningTrainer.run(examples: examples, presets: presets, settings: settings, context: context, printRevision: revision) { stage, fraction in
                let now = Date()
                guard now.timeIntervalSince(lastUpdate) > 0.15 || fraction >= 1 else { return }
                lastUpdate = now
                Task { @MainActor [weak self] in
                    guard let self, self.training?.profileID == profileID else { return }
                    if self.training?.stage != stage { self.workPulses += 1 }
                    self.training = TrainingState(profileID: profileID, stage: stage, fraction: fraction, startedAt: started)
                }
            }
            outcome?.report.duration = Date().timeIntervalSince(started)
            return outcome
        }.value
        await Disk.run {
            try? store.saveModel(outcome?.model, for: profileID)
            try? store.saveReport(outcome?.report, for: profileID)
            try? store.saveCorrector(outcome?.corrector, for: profileID)
        }
        // O perfil de agora: você pode ter mudado um ajuste dele durante o treino.
        guard var updated = self.profile(profileID) else { return }
        if let outcome {
            updated.editing.neighborWeights = outcome.weights
            save(updated)
        }
        await reloadKnowledge(of: profileID)
        guard let report = outcome?.report else { return }
        log.write("treino pronto em \(Int(Date().timeIntervalSince(started))) s")
        if announce {
            alert = AppAlert(title: tr("Treino concluído"), message: report.shortSummary)
        } else if notify {
            mac.notify(title: tr("Perfil \(updated.name) atualizado"), body: report.shortSummary)
        }
    }
}
