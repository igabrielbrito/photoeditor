import Foundation
import PhotoEditorCore

public extension AppModel {
    // MARK: - O que você fez lá

    /// O app voltou para a frente: confere os eventos abertos.
    func becameActive() {
        guard isReady else { return }
        var open = Set(holds.keys)
        if case let .session(id)? = selection { open.insert(id) }
        for id in open { refreshSession(id) }
        if selection == .exports { checkExports() }
        findLessonsLater()
    }

    /// Traz as notas que você deu no Lightroom, confere o iCloud e termina o
    /// que ficou pela metade (a pasta pode ter voltado agora).
    func refreshSession(_ id: UUID) {
        checkLightroomEdits(id)
        if session(id)?.pending?.isEmpty == false { Task { await finishPendingWork(of: id) } }
        Task { await refreshCloudStatus(id) }
    }

    /// Confere os XMP do evento: as notas que você deu no Lightroom viram a
    /// decisão aqui, e as fotos que você editou lá são contadas.
    func checkLightroomEdits(_ id: UUID) {
        guard !place.isDemo else { return }
        // Uma de cada vez: ir e voltar do Lightroom não empilha leituras.
        guard lightroomChecks[id] == nil else {
            lightroomChecks[id] = true
            return
        }
        lightroomChecks[id] = false
        Task {
            repeat {
                lightroomChecks[id] = false
                await checkLightroom(id)
            } while lightroomChecks[id] == true
            lightroomChecks[id] = nil
        }
    }

    /// Fotos do evento que você editou no Lightroom.
    func editedCount(_ id: UUID) -> Int { lightroomEdited[id]?.count ?? 0 }

    // MARK: - Lightroom aberto

    /// O Lightroom abriu ou fechou.
    func lightroomChanged(terminated: Bool) {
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

    /// Grava o que faltava e abre o Lightroom com a pasta do evento à mão.
    func openInLightroom(_ session: ImportSession) {
        let id = session.id
        guard openingLightroom == nil, folderExists(session) else { return }
        openingLightroom = id
        Task { [weak self] in
            guard let self else { return }
            await self.settleSidecars(id)
            self.openingLightroom = nil
            guard let session = self.session(id) else { return }
            self.refreshLightroomState()
            let wasRunning = self.lightroomRunning
            self.log.write("\(ActivityLog.label(id)): abrir no Lightroom (\(wasRunning ? "já aberto" : "fechado"))")
            self.mac.openLightroom(folder: session.folderURL, revealInFinder: true)
            // Com o Lightroom já aberto e o evento já visto, ele continua com o
            // que tinha lido (por isso não conta como aberto agora).
            if !wasRunning || session.openedInLightroomAt == nil { self.update(id) { $0.openedInLightroomAt = Date() } }
        }
    }

    /// Fecha e abre de novo o Lightroom, para ele ler os ajustes novos.
    func reopenLightroom(_ id: UUID) {
        guard reopeningLightroom == nil, let session = session(id), folderExists(session) else { return }
        reopeningLightroom = id
        waitingLightroomQuit = false
        Task { [weak self] in
            guard let self else { return }
            await self.settleSidecars(id)
            let closed = await self.mac.quitLightroom()
            guard self.reopeningLightroom == id else { return }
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
}

/// O que os XMP de um evento dizem agora.
private struct LightroomReading: Sendable {
    var found: [String: SidecarBatch.Change]
    /// Editadas que não deu para ler: a pasta saiu do lugar no meio da leitura.
    var unread: Set<String>
    var isOnCard: Bool
    var oldLens: Set<String>
}

extension AppModel {
    func checkLightroom(_ id: UUID) async {
        let known = lightroomEdited[id] ?? []
        guard session(id)?.isLoaded == true, let (value, mark) = await readingSidecars(id, { tools, session -> LightroomReading? in
            guard FileManager.default.fileExists(atPath: session.folderPath) else { return nil }
            tools.bringSidecars(of: session.photos.map(\.id), in: session.folderURL)
            let found = SidecarBatch.check(session)
            let unread = known.filter { found[$0] == nil && !FileManager.default.fileExists(atPath: session.folderURL.file($0).path) }
            return LightroomReading(found: found, unread: unread, isOnCard: tools.isOnCard(session.folderURL), oldLens: Set(session.photos.filter(\.usesPresetLens).map(\.id)))
        }) else { return }
        noteFolder(of: id, isGone: value == nil)
        // Sem a pasta não há o que conferir: fica o que o app já sabia.
        guard let reading = value else { return }
        // Enquanto lia, o app pode ter aprendido com estas mesmas fotos.
        guard let learnedAt = session(id).map(\.learnedAt) else { return }
        let found = reading.found
        if reading.isOnCard { eventsOnCard.insert(id) } else { eventsOnCard.remove(id) }
        lightroomEdits[id] = found.values.reduce(0) { $0 + ($1.isNewEdit(since: learnedAt) ? 1 : 0) }
        let edited = Set(found.filter { !$0.value.status.isAppOwned }.keys).union(reading.unread)
        lightroomEdited[id] = edited
        lightroomEditedAt[id] = edited.compactMap { found[$0]?.modifiedAt }.max()
        presetLens[id] = reading.oldLens.subtracting(edited)
        // As fotos em que você mexeu aqui enquanto ele lia ficam com a sua
        // decisão: a próxima gravação confere cada uma.
        let news = found.filter { sidecarRequests[id]?.touched($0.key, since: mark) != true }
        // Um evento concluído não muda com as notas dadas depois (elas entram se você voltar a editar).
        guard !news.isEmpty, !isBusy(id), let now = session(id), now.isLoaded, !now.isConcluded, let output = profile(of: now)?.output else { return }
        let decisions = update(id) { $0.merge(lightroom: news, output: output) } ?? []
        guard !decisions.isEmpty else { return }
        log.write("\(ActivityLog.label(id)): \(decisions.count) decisões vieram do Lightroom")
        update(id) { event in
            event.reviewsChanged = true
            // A nota foi dada lá, talvez dias atrás.
            let changed = decisions.compactMap { found[$0.photoID]?.modifiedAt }.max() ?? Date()
            event.lastActivityAt = max(event.lastActivityAt ?? .distantPast, min(changed, Date()))
        }
        learnLater(id)
    }

    /// Lê os XMP do evento em segundo plano sem confundir o que é seu com o que
    /// é do app: o que ele estava gravando termina antes e, se outra edição for
    /// gravada no meio da leitura, ele lê de novo.
    /// - Returns: o que foi lido e a marca dos pedidos de gravação (ver `SidecarRequests`).
    func readingSidecars<Value: Sendable>(_ id: UUID, _ read: @escaping @Sendable (MacTools, ImportSession) -> Value) async -> (value: Value, mark: Int)? {
        var last: (value: Value, mark: Int)?
        for _ in 0..<3 {
            guard await recordInterruptedWrite(id) else { return nil }
            await settleSidecars(id)
            guard let session = session(id), session.isLoaded, session.status == .ready, session.pending?.writes != true, !isBusy(id) else { return nil }
            let mark = sidecarRequests[id]?.done ?? 0, tools = tools
            last = (await Disk.run { read(tools, session) }, mark)
            guard sidecarRequests[id]?.editsChanged(since: mark) == true else { break }
        }
        return last
    }

    func refreshLightroomState() {
        let state = mac.lightroom()
        if lightroomRunning != state.isRunning { lightroomRunning = state.isRunning }
        let launched = state.isRunning ? state.launchedAt ?? lightroomLaunchedAt ?? Date() : nil
        if lightroomLaunchedAt != launched { lightroomLaunchedAt = launched }
    }

    private func finishLightroomReopen() {
        guard let id = reopeningLightroom else { return }
        waitingLightroomQuit = false
        Task { [weak self] in
            // Um instante para o Lightroom terminar de fechar.
            try? await Task.sleep(for: Self.lightroomPause)
            guard let self, self.reopeningLightroom == id else { return }
            self.reopeningLightroom = nil
            guard let session = self.session(id) else { return }
            self.mac.openLightroom(folder: session.folderURL, revealInFinder: false)
            self.update(id) { $0.openedInLightroomAt = Date() }
        }
    }

    nonisolated static var lightroomPause: Duration { .seconds(2) }
}

// MARK: - iCloud

public extension AppModel {
    /// Mantém as fotos do evento neste Mac (e baixa as que estão só na nuvem).
    func keepDownloaded(_ id: UUID) {
        update(id) { $0.keepDownloaded = true }
        setPinned(id, true)
        watchDownloads(id)
    }

    /// Deixa o macOS tirar as fotos do Mac quando faltar espaço (ficam no iCloud).
    func allowRemoval(_ id: UUID) {
        update(id) { $0.keepDownloaded = false }
        setPinned(id, false)
    }

    /// Baixa as fotos que estão só no iCloud, sem mudar o "Manter no Mac".
    func downloadFromICloud(_ id: UUID) { watchDownloads(id) }

    /// Confere se há fotos do evento só no iCloud. Se ele está para ficar no
    /// Mac, já pede o download.
    func refreshCloudStatus(_ id: UUID) async {
        guard !place.isDemo, let session = session(id) else { return }
        let wants = session.keepDownloaded == true || cloudDownloads.contains(id)
        guard await loadPhotos(of: id), let files = self.session(id)?.photos.map(\.id) else { return }
        let tools = tools, folder = session.folderURL
        let missing = await Disk.run { () -> Int? in
            guard tools.isInCloud(folder) else { return nil }
            let missing = tools.onlyInCloud(folder, files)
            if wants, !missing.isEmpty { tools.download(folder, missing) }
            return missing.count
        }
        guard self.session(id) != nil else { return }
        if cloudOnly[id] != missing { cloudOnly[id] = missing }
    }
}

extension AppModel {
    private func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let folder = session(id)?.folderURL else { return }
        let tools = tools
        Task { await Disk.run { tools.setPinned(folder, pinned) } }
    }

    /// Acompanha o download por alguns minutos (o aviso some quando terminar).
    private func watchDownloads(_ id: UUID) {
        cloudWatch[id]?.cancel()
        cloudDownloads.insert(id)
        cloudWatch[id] = Task { [weak self] in
            for _ in 0..<60 {
                guard !Task.isCancelled, let self else { return }
                await self.refreshCloudStatus(id)
                if (self.cloudOnly[id] ?? 0) == 0 { break }
                try? await Task.sleep(for: .seconds(5))
            }
            guard !Task.isCancelled else { return }
            self?.cloudDownloads.remove(id)
            self?.cloudWatch[id] = nil
        }
    }
}
