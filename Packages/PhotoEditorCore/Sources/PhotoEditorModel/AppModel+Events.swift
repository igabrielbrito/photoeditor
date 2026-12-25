import Dispatch
import Foundation
import PhotoEditorCore

/// Filas do disco: os eventos e os XMP não disputam com a tela, e fechar o app
/// espera o que está sendo gravado.
enum Disk {
    static let sessions = DispatchQueue(label: "photoeditor.sessions", qos: .userInitiated)
    static let sidecars = DispatchQueue(label: "photoeditor.sidecars", qos: .userInitiated)
    static let other = DispatchQueue(label: "photoeditor.other", qos: .userInitiated, attributes: .concurrent)

    static func run<Value: Sendable>(on queue: DispatchQueue = other, _ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }
}

public extension AppModel {
    // MARK: - Fotos na memória

    /// Só os eventos abertos há pouco ficam com as fotos na memória.
    static let eventsInMemory = 3

    /// Lê as fotos do evento, se ainda não estão na memória.
    /// - Returns: false = o evento saiu da lista ou não abriu.
    @discardableResult
    func loadPhotos(of id: UUID) async -> Bool {
        guard let session = session(id) else { return false }
        if session.isLoaded { return true }
        if let task = loading[id] { return await task.value }
        let store = sessionStore
        let task = Task { [weak self] () -> Bool in
            let full = await Disk.run(on: Disk.sessions) { store.load(id) }
            guard let self else { return false }
            self.loading[id] = nil
            self.showProblems()
            guard let full else { return false }
            return self.update(id, save: false) { session in
                // O resto do evento pode ter mudado enquanto lia.
                guard !session.isLoaded else { return }
                session.photos = full.photos
                session.isLoaded = true
                session.refreshSummary()
            } != nil
        }
        loading[id] = task
        return await task.value
    }

    /// Uma janela está usando o evento: as fotos dele ficam na memória.
    func hold(_ id: UUID) {
        holds[id, default: 0] += 1
        opened(id)
    }

    func letGo(_ id: UUID) {
        let count = (holds[id] ?? 0) - 1
        holds[id] = count > 0 ? count : nil
        releaseUnused()
    }

    /// A revisão deste evento veio para a frente ou deixou de ser a janela em uso
    /// (aí as outras mostram na hora tudo o que mudou).
    func reviewMoved(toFront: Bool, of id: UUID) {
        if toFront {
            frontReview = id
        } else if frontReview == id {
            frontReview = nil
            if showTimer != nil { showChanges() }
        }
    }

    /// Tira o evento da lista. As fotos e os XMP continuam na pasta; a análise
    /// fica guardada por um tempo, para dar para desfazer.
    func forgetSession(_ id: UUID) {
        guard !isBusy(id), session(id) != nil else { return }
        Task { [weak self] in
            guard let self else { return }
            // Fora da lista, não dá mais para perguntar se vale para o perfil.
            if self.session(id)?.learningScope == .pending, let lesson = await self.lesson(of: id), lesson.reviews + lesson.corrections > 0 {
                self.leavingLesson = lesson
            } else {
                await self.forgetNow(id)
            }
        }
    }

    /// A resposta de quando o evento está saindo da lista.
    func remove(_ lesson: EventLesson, using parts: Set<EventLesson.Part>) {
        leavingLesson = nil
        lessons.removeAll { $0.id == lesson.id }
        Task { [weak self] in
            await self?.answerNow(lesson, using: parts)
            await self?.forgetNow(lesson.id)
        }
    }
}

extension AppModel {
    private func forgetNow(_ id: UUID) async {
        guard let name = session(id)?.eventName, let folder = await takeEventOut(id) else { return }
        record(UndoStep(name: name.isEmpty ? tr("Remover Evento da Lista") : tr("Remover “\(name)” da Lista"), change: .bringBack(id, from: folder)))
    }

    // MARK: - Mudar um evento

    /// Tudo o que muda um evento passa por aqui.
    @discardableResult
    func update<Value>(_ id: UUID, save: Bool = true, _ change: (inout ImportSession) -> Value) -> Value? {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return nil }
        changing = id
        let value = change(&sessions[index])
        changing = nil
        if save { saveLater(id) }
        return value
    }

    /// Passa a mudança para as outras janelas. A grade, a barra lateral e a barra
    /// de ferramentas de um evento enorme pesam para refazer, e atrás da revisão
    /// ninguém está olhando: elas esperam uma pausa, e a próxima foto vem na hora.
    func showChanges() {
        showTimer?.cancel()
        showTimer = nil
        guard let frontReview, changing == frontReview else {
            shown = sessions
            return
        }
        showTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, let self else { return }
            self.showTimer = nil
            self.shown = self.sessions
        }
    }

    func selectionChanged() {
        guard case let .session(id)? = selection else { return }
        opened(id)
    }

    /// Você abriu o evento: lê as fotos e confere o Lightroom e o iCloud.
    func opened(_ id: UUID) {
        recentlyOpened.removeAll { $0 == id }
        recentlyOpened.insert(id, at: 0)
        recentlyOpened = Array(recentlyOpened.prefix(12))
        guard isReady, !place.isDemo else { return }
        Task { [weak self] in
            guard let self else { return }
            if await self.loadPhotos(of: id) {
                self.refreshSession(id)
                await self.refreshPrints(ofEvent: id)
                if self.eventLearning[id] == nil { await self.learnInEvent(id) }
            }
            self.releaseUnused()
        }
    }

    /// Solta a memória dos eventos que não estão em uso (o que está no disco continua lá).
    func releaseUnused() {
        guard !place.isDemo else { return }
        var keep = Set(recentlyOpened.prefix(Self.eventsInMemory))
        keep.formUnion(holds.keys)
        keep.formUnion(running.keys)
        keep.formUnion(loading.keys)
        keep.formUnion(pendingSaves)
        keep.formUnion(savesInFlight.keys)
        keep.formUnion(pendingSidecars.keys)
        keep.formUnion(sidecarsInFlight.keys)
        keep.formUnion(sidecarHolds.keys)
        keep.formUnion(interruptedChecks.keys)
        keep.formUnion(finishing)
        keep.formUnion(calculations.keys)
        keep.formUnion(reviewSaves.busy)
        keep.formUnion(reviewTimers.keys)
        keep.formUnion(refreshingPrints)
        let store = sessionStore
        for index in sessions.indices where sessions[index].isLoaded && !keep.contains(sessions[index].id) {
            let id = sessions[index].id
            sessions[index] = sessions[index].withoutPhotos
            Disk.sessions.async { store.forget(id) }
        }
    }

    // MARK: - Salvar

    /// Salva o evento um instante depois (várias mudanças seguidas viram uma
    /// gravação só, fora da tela).
    func saveLater(_ id: UUID) {
        pendingSaves.insert(id)
        scheduleSave(after: .seconds(2))
    }

    private func scheduleSave(after delay: Duration) {
        guard saveTimer == nil else { return }
        saveTimer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.saveTimer = nil
            self.send(self.pendingSaves)
        }
    }

    /// Salva o evento agora e espera terminar (o andamento da importação).
    func saveNow(_ id: UUID) async {
        await withCheckedContinuation { continuation in send([id]) { continuation.resume() } }
    }

    /// O evento como vai para o disco, com o que ainda falta terminar nele: se o
    /// app fechar no meio, ele continua daí.
    private func snapshot(_ id: UUID) -> ImportSession? {
        guard var session = session(id) else { return nil }
        var pending = session.pending ?? PendingWork()
        if let running = calculations[id] {
            pending.selects = pending.selects || running.selects
            pending.edits = pending.edits || running.edits
        }
        if hasSidecarWork(id) {
            pending.writes = true
            pending.decided.formUnion(sidecarsInFlight[id]?.decided ?? [])
            pending.decided.formUnion(pendingSidecars[id]?.decided ?? [])
            pending.edited.formUnion(editsToKeep(id))
        }
        session.pending = pending.isEmpty ? nil : pending
        // Ainda não chegaram ao perfil.
        if savingReviews.contains(id) { session.reviewsChanged = true }
        return session
    }

    /// Manda os eventos para o disco, na ordem em que foi chamado (sem esperar).
    func send(_ ids: Set<UUID>, then completion: @escaping @MainActor () -> Void = {}) {
        let snapshots = ids.compactMap(snapshot)
        pendingSaves.subtract(ids)
        guard !snapshots.isEmpty else { return completion() }
        for session in snapshots { savesInFlight[session.id, default: 0] += 1 }
        let store = sessionStore
        Disk.sessions.async { [weak self] in
            var problems: [UUID: String] = [:]
            for session in snapshots {
                do { try store.save(session) } catch { problems[session.id] = error.localizedDescription }
            }
            let failures = problems
            Task { @MainActor [weak self] in
                self?.saved(snapshots.map(\.id), failures: failures)
                completion()
            }
        }
    }

    /// Terminou de salvar. Se não deu (disco cheio), avisa uma vez e continua tentando.
    private func saved(_ ids: [UUID], failures: [UUID: String]) {
        for id in ids {
            let count = (savesInFlight[id] ?? 1) - 1
            savesInFlight[id] = count > 0 ? count : nil
        }
        for id in failures.keys where session(id) != nil { pendingSaves.insert(id) }
        if let reason = failures.values.first {
            log.write("não salvou \(failures.count) eventos: \(reason)")
            if !saveTroubleShown {
                saveTroubleShown = true
                alert = AppAlert(title: tr("Não foi possível salvar"), message: tr("\(reason)\n\nO app continua tentando. Libere espaço no Mac antes de fechar o app, para não perder as últimas escolhas."))
            }
            scheduleSave(after: .seconds(15))
        } else if pendingSaves.isEmpty {
            saveTroubleShown = false
        }
        releaseUnused()
    }

    /// Grava agora tudo o que estava esperando (ao fechar o app).
    func saveAllNow() {
        saveTimer?.cancel()
        saveTimer = nil
        let snapshots = pendingSaves.compactMap(snapshot)
        pendingSaves = []
        let store = sessionStore
        // Espera a gravação em andamento e grava o que falta, na ordem.
        let failed = Disk.sessions.sync { () -> Set<UUID> in
            var failed = Set<UUID>()
            for session in snapshots where (try? store.save(session)) == nil { failed.insert(session.id) }
            return failed
        }
        if !failed.isEmpty {
            log.write("não salvou \(failed.count) eventos")
            pendingSaves = failed
            scheduleSave(after: .seconds(15))
        }
    }

    // MARK: - Arquivos com defeito

    /// Mostra o que não abriu direito e o que foi recuperado.
    func showProblems() {
        let problems = safety.takeProblems()
        guard !problems.isEmpty else { return }
        for problem in problems { log.write("arquivo com defeito: recuperados \(problem.recovered ?? 0), perdidos \(problem.lost ?? 0)") }
        alert = AppAlert(
            title: problems.count == 1 ? tr("Um arquivo do app estava com defeito") : tr("\(problems.count) arquivos do app estavam com defeito"),
            message: problems.prefix(6).map(\.text).joined(separator: "\n\n") + tr("\n\nOs arquivos originais ficaram guardados.")
        )
    }

    // MARK: - Tirar da lista

    /// Tira o evento da lista e guarda a análise dele numa pasta (nil = não deu).
    func takeEventOut(_ id: UUID) async -> URL? {
        guard !isBusy(id), await loadPhotos(of: id) || session(id) != nil else { return nil }
        // O que você ajustou e decidiu há pouco ainda vai para os XMP e para o perfil.
        repeat {
            await settleCalculation(id)
            await settleSidecars(id)
            // O perfil aprende com elas depois, sem segurar o evento na lista.
            startLearning(reviewsOf: id)
            await reviewSaves.wait(for: id)
        } while calculations[id] != nil
        guard !isBusy(id), let session = snapshot(id) else { return nil }
        log.write("\(ActivityLog.label(id)): saiu da lista")
        let store = sessionStore, folder = newRemovedFolder()
        let error = await Disk.run(on: Disk.sessions) { () -> String? in
            do {
                if session.isLoaded { try store.save(session) }
                try store.delete(id, keepingIn: folder)
            } catch {
                return error.localizedDescription
            }
            return nil
        }
        if let error {
            alert = AppAlert(title: tr("Não foi possível remover o evento"), message: error)
            return nil
        }
        dropEvent(id)
        return folder
    }

    /// Tira da lista e solta tudo o que o app guardava dele na memória.
    func dropEvent(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        pendingSaves.remove(id)
        pendingSidecars.removeValue(forKey: id)?.completions.forEach { $0(SidecarBatch.Report()) }
        sidecarTimers.removeValue(forKey: id)?.cancel()
        sidecarRequests[id] = nil
        reviewTimers.removeValue(forKey: id)?.cancel()
        cloudWatch.removeValue(forKey: id)?.cancel()
        calculations[id] = nil
        choicesBefore[id] = nil
        replanning.remove(id)
        jobs[id] = nil
        extraCopies[id] = nil
        live[id] = nil
        lightroomEdits[id] = nil
        lightroomEdited[id] = nil
        presetLens[id] = nil
        eventsOnCard.remove(id)
        foldersGone.remove(id)
        cloudOnly[id] = nil
        cloudDownloads.remove(id)
        reviewRequests[id] = nil
        criterionOffers[id] = nil
        eventLearning[id] = nil
        lightroomEditedAt[id] = nil
        lessons.removeAll { $0.id == id }
        unfinishedCopies[id] = nil
        replacingAfterJob[id] = nil
        if reopeningLightroom == id { cancelLightroomReopen() }
        recentlyOpened.removeAll { $0 == id }
        if selection == .session(id) { selection = .home }
    }

    /// Traz de volta um evento tirado da lista.
    func bringBackEvent(_ id: UUID, from folder: URL) async -> Bool {
        guard session(id) == nil else { return false }
        let store = sessionStore
        guard let back = await Disk.run(on: Disk.sessions, { (try? store.restore(id, from: folder)) ?? nil }) else { return false }
        insert(back)
        return true
    }
}
