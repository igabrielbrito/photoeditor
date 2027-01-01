import Foundation
import PhotoEditorCore

/// Uma cópia para um evento: de onde, e o que fazer com o cartão depois.
struct CopyOrder: Sendable {
    let id = UUID()
    var source: ImportSource
    var volume: URL?
    var ejects: Bool
}

/// O que está rodando num evento: uma ou mais cópias e a análise.
struct EventWork {
    var copies: [UUID: Task<Void, Never>] = [:]
    var copyProgress: [(id: UUID, progress: JobProgress)] = []
    var analysis: Task<Void, Never>?
    var analysisProgress: JobProgress?
    /// Você pausou.
    var isPaused = false
    /// Por que parou, se deu errado.
    var failure: String?
}

/// Liga o trabalho em segundo plano ao evento que está no app.
struct EventJobHost: JobHost {
    let model: AppModel
    let event: UUID
    /// nil = a análise.
    var copy: UUID?

    func current() async -> ImportSession? {
        guard await model.loadPhotos(of: event) else { return nil }
        return await model.session(event)
    }

    func change(_ change: @escaping @Sendable (inout ImportSession) -> Void) async {
        guard await model.loadPhotos(of: event) else { return }
        await model.update(event, change)
    }

    func saveProgress() async { await model.saveNow(event) }
    func show(_ progress: JobProgress) async { await model.show(progress, of: event, copy: copy) }
    func show(_ activity: PipelineEvent) async { await model.show(activity, of: event, copy: copy) }

    func editsStaying(with decided: [SessionPhoto]) async -> Set<String> {
        // Você mandou atualizar também as que editou no Lightroom.
        guard await model.replacingAfterJob[event] == nil, let session = await current() else { return [] }
        return await model.editedChangingSides(in: session, with: decided)
    }

    func writeSidecars(onProgress: @escaping @Sendable (Int) -> Void) async -> SidecarBatch.Report {
        await model.writeSidecarsForJob(event, onProgress: onProgress)
    }
}

public extension AppModel {
    /// Fotos que ainda vão ser copiadas do cartão (nil = nenhuma cópia em andamento).
    var photosLeftToCopy: Int? {
        let copies = running.values.flatMap(\.copyProgress).map(\.progress)
        guard !copies.isEmpty else { return nil }
        return copies.reduce(0) { $0 + max(0, $1.total - $1.completed) }
    }

    // MARK: - Cartões

    /// Um cartão foi conectado ou removido.
    func refreshCards(announce: Bool) {
        let previous = Dictionary(cards.map { ($0.volume, $0) }, uniquingKeysWith: { first, _ in first })
        var inserted: [URL] = []
        cards = mac.cards().map { volume in
            if let known = previous[volume] { return known }
            inserted.append(volume)
            return CameraCard(volume: volume, name: mac.volumeName(volume))
        }
        for volume in inserted { readCard(volume) }
        guard !inserted.isEmpty else { return }
        log.write("cartão conectado")
        guard announce, preferences.showWindowOnCard else { return }
        selection = .home
        mac.showWindow()
    }

    /// Lê o que há no cartão e o que ainda falta importar.
    private func readCard(_ volume: URL) {
        let extensions = currentProfile?.importing.extensions ?? ImportSettings().extensions
        let ledger = ledger
        let folder = volume.appendingPathComponent("DCIM", isDirectory: true)
        Task { [weak self] in
            let contents = await Disk.run { SourceContents.read(folder, extensions: extensions, ledger: ledger) }
            guard let self, let index = self.cards.firstIndex(where: { $0.volume == volume }) else { return }
            self.cards[index].contents = contents
        }
    }

    func eject(_ card: CameraCard) {
        Task { [weak self] in
            do {
                try await self?.mac.eject(card.volume)
                self?.refreshCards(announce: false)
            } catch {
                self?.alert = AppAlert(title: tr("Não foi possível ejetar \(card.name)"), message: error.localizedDescription)
            }
        }
    }

    // MARK: - Pedir uma importação

    func requestImport(card: CameraCard) {
        guard started else { return }
        importRequest = ImportRequest(source: card.dcim, volume: card.volume, isCard: true, title: card.name)
    }

    /// Uma pasta escolhida por você. Se ela estiver num cartão, as fotos são sempre copiadas.
    func requestImport(folder: URL) {
        guard started else { return }
        let tools = tools
        Task { [weak self] in
            let onCard = await Disk.run { tools.isOnCard(folder) }
            guard let self else { return }
            let volume = onCard ? self.cards.first { folder.path == $0.volume.path || folder.path.hasPrefix($0.volume.path + "/") }?.volume : nil
            self.importRequest = ImportRequest(source: folder, volume: volume, isCard: onCard, title: folder.lastPathComponent)
        }
    }

    /// O que há na pasta (ou no cartão) e o que falta importar.
    func contents(of request: ImportRequest, profile: Profile?) async -> SourceContents {
        let extensions = profile?.importing.extensions ?? ImportSettings().extensions
        let ledger = ledger
        return await Disk.run { SourceContents.read(request.source, extensions: extensions, ledger: ledger) }
    }

    /// Para onde vão as fotos de um evento novo com esse nome e essa data.
    func destination(eventName: String, date: Date) -> EventDestination {
        EventDestination.find(eventName: eventName, date: date, in: preferences.destinationRoot, events: sessions)
    }

    /// Outra pasta, quando a do nome já está em uso.
    func anotherFolder(eventName: String, date: Date) -> URL {
        EventDestination.another(eventName: eventName, date: date, in: preferences.destinationRoot, events: sessions)
    }

    /// O evento da lista que já usa essa pasta.
    func event(at folder: URL) -> ImportSession? {
        let path = folder.standardizedFileURL.path.lowercased()
        return sessions.first { $0.folderURL.standardizedFileURL.path.lowercased() == path }
    }

    /// Eventos que podem receber mais fotos (importação em partes).
    var appendableSessions: [ImportSession] { sessions.filter { !$0.folderPath.isEmpty } }

    // MARK: - Importar

    /// Começa uma importação. Devolve o evento que recebe as fotos.
    @discardableResult
    func startImport(_ order: ImportOrder) -> UUID? {
        let source = order.source, copies = order.copies
        func copyOrder(_ profile: Profile?, copies: Bool) -> CopyOrder {
            CopyOrder(
                source: ImportSource(
                    folder: source,
                    extensions: profile?.importing.extensions ?? ImportSettings().extensions,
                    copies: copies,
                    skipsImported: order.skipsImported,
                    tagsNamesWithCamera: profile?.importing.resolveNameCollisionsWithCamera ?? true
                ),
                volume: order.volume,
                ejects: order.ejects
            )
        }

        // Trabalhar numa pasta que já é de um evento: são as fotos novas dele.
        if let known = order.appendTo ?? (copies ? nil : event(at: source)?.id), let session = session(known) {
            guard canEdit(known, orThen: { [weak self] in self?.startImport(order) }) else {
                selection = .session(known)
                return nil
            }
            update(known) { session in
                session.addTimings { $0.parts += 1 }
                session.lastActivityAt = Date()
            }
            log.write("\(ActivityLog.label(known)): mais fotos")
            startCopy(copyOrder(profile(of: session), copies: copies), into: known)
            selection = .session(known)
            return known
        }

        guard let profile = profile(order.profileID) ?? currentProfile else { return nil }
        preferences.lastProfileID = profile.id.uuidString
        finishSetup()
        let folder = copies ? order.folder : source
        var session = ImportSession(eventName: order.eventName, folderPath: folder.path, profileID: profile.id, eventDate: order.eventDate, status: .copying)
        order.options.apply(to: &session, profile: profile)
        session.output = profile.output.updatedToCurrentRatings()
        session.profileSnapshot = profile
        // O que você ensinar aqui vale só para o evento, até você dizer que vale
        // para o perfil (o app pergunta alguns dias depois).
        session.learningScope = .pending
        session.timings = ImportTimings(parts: 1)
        session.lastActivityAt = Date()
        if tools.isInCloud(folder) {
            preferences.keepDownloaded = order.keepDownloaded
            if order.keepDownloaded { session.keepDownloaded = true }
        }
        if let root = order.exportRoot {
            let export = root.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
            session.exportFolderPath = export.path
            Task { await Disk.run { try? FileManager.default.createDirectory(at: export, withIntermediateDirectories: true) } }
        }
        let id = session.id
        sessions.insert(session, at: 0)
        log.write("\(ActivityLog.label(id)): importação nova\(copies ? "" : ", na própria pasta")")
        startCopy(copyOrder(profile, copies: copies), into: id)
        selection = .session(id)
        return id
    }

    // MARK: - Pausar e continuar

    /// Pausa a cópia e a análise. Tudo o que já foi feito fica guardado.
    func pause(_ id: UUID) {
        guard var work = running[id] else { return }
        work.isPaused = true
        running[id] = work
        log.write("\(ActivityLog.label(id)): pausado")
        work.copies.values.forEach { $0.cancel() }
        work.analysis?.cancel()
    }

    /// Continua de onde parou: a cópia (se o cartão ainda está aí) e a análise.
    func resume(_ id: UUID) {
        guard !isBusy(id), let session = session(id) else { return }
        let orders = (unfinishedCopies[id] ?? []).filter { FileManager.default.fileExists(atPath: $0.source.folder.path) }
        guard !orders.isEmpty || folderExists(session) else { return }
        unfinishedCopies[id] = nil
        if orders.isEmpty {
            startAnalysis(id)
        } else {
            for order in orders { startCopy(order, into: id) }
        }
    }

    /// Analisa de novo as fotos e refaz a seleção e a pré-edição. O que você
    /// decidiu continua valendo, e as fotos editadas no Lightroom também.
    /// - Parameters:
    ///   - all: todas as fotos (false = só as analisadas por uma versão antiga do app).
    ///   - replacingEdits: atualiza também as que você editou no Lightroom (o arquivo de antes fica guardado).
    func reanalyze(_ id: UUID, all: Bool = false, replacingEdits: Bool = false) {
        guard canEdit(id, orThen: { [weak self] in self?.reanalyze(id, all: all, replacingEdits: replacingEdits) }) else { return }
        guard !isBusy(id), let session = session(id), folderExists(session) else { return }
        Task { [weak self] in
            guard let self, await self.loadPhotos(of: id), !self.isBusy(id) else { return }
            self.update(id) { session in
                // Analisar tudo de novo é sempre a análise completa.
                if all { session.quickAnalysis = nil }
                session.requestAnalysis { all ? true : $0.analysis != nil && $0.analysis?.tone == nil }
                session.lastActivityAt = Date()
            }
            if replacingEdits { self.replacingAfterJob[id] = self.newEditBackup(for: id) }
            self.startAnalysis(id)
        }
    }

    /// Tenta de novo as fotos que não abriram na análise.
    func retryFailed(_ id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.retryFailed(id) }) else { return }
        guard !isBusy(id), let session = session(id), folderExists(session) else { return }
        Task { [weak self] in
            guard let self, await self.loadPhotos(of: id), !self.isBusy(id) else { return }
            self.update(id) { session in session.requestAnalysis { $0.analysis == nil && $0.error != nil } }
            self.startAnalysis(id)
        }
    }

    /// Esconde o aviso de um trabalho que já terminou.
    func dismissJob(_ id: UUID) {
        guard jobs[id]?.isRunning == false else { return }
        jobs[id] = nil
        live[id] = nil
    }

    /// O cartão das fotos que faltaram está conectado: dá para tentar copiar de novo.
    func canCopyAgain(_ id: UUID) -> Bool {
        !isBusy(id) && (unfinishedCopies[id] ?? []).contains { FileManager.default.fileExists(atPath: $0.source.folder.path) }
    }

    /// Tira o aviso das fotos que não deu para copiar.
    func dismissMissingFiles(_ id: UUID) {
        update(id) { $0.missingFiles = nil }
    }

    /// Você já conferiu que as fotos do cartão estão no Mac.
    func dismissUnfinishedCards(_ id: UUID) {
        update(id) { $0.unfinishedCards = nil }
    }
}

// MARK: - Por dentro

extension AppModel {
    private func begin(_ id: UUID) {
        if running.isEmpty {
            mac.keepAwake(display: preferences.keepDisplayAwake && power.onAC && glowPolicy.enabled, reason: tr("Importando e analisando fotos"))
        }
        if running[id] == nil {
            running[id] = EventWork()
            live[id] = LiveAnalysis()
        }
    }

    private func environment(for id: UUID) -> JobEnvironment {
        let log = log, tools = tools, hangs = place.logs, label = ActivityLog.label(id)
        return JobEnvironment(
            freeSpace: tools.freeSpace,
            cameraModel: tools.cameraModel,
            onlyInCloud: tools.onlyInCloud,
            download: tools.download,
            log: { log.write("\(label): \($0)") },
            captureHang: { tools.captureHang(hangs) }
        )
    }

    // MARK: Copiar

    private func startCopy(_ order: CopyOrder, into id: UUID) {
        begin(id)
        unfinishedCopies[id, default: []].append(order)
        running[id]?.copyProgress.append((order.id, JobProgress(phase: .scanning)))
        update(id) { event in
            if !event.wasFinished { event.status = .copying }
            // Se o app fechar no meio, ele sabe que ficou cartão para trás.
            if order.source.copies {
                let path = order.source.folder.path
                event.unfinishedCards = (event.unfinishedCards ?? []).filter { $0 != path } + [path]
            }
        }
        refreshJob(id)
        let host = EventJobHost(model: self, event: id, copy: order.id)
        let intake = PhotoIntake(source: order.source, ledger: ledger, environment: environment(for: id), host: host)
        running[id]?.copies[order.id] = Task { [weak self] in
            do {
                self?.copyEnded(order, in: id, .success(try await intake.run()))
            } catch {
                self?.copyEnded(order, in: id, .failure(error))
            }
        }
    }

    private func forgetCard(_ path: String, in id: UUID) {
        guard session(id)?.unfinishedCards?.contains(path) == true else { return }
        update(id) { event in
            let left = (event.unfinishedCards ?? []).filter { $0 != path }
            event.unfinishedCards = left.isEmpty ? nil : left
        }
    }

    private func copyEnded(_ order: CopyOrder, in id: UUID, _ outcome: Result<PhotoIntake.Result, Error>) {
        running[id]?.copies[order.id] = nil
        running[id]?.copyProgress.removeAll { $0.id == order.id }
        guard let session = session(id) else {
            settle(id)
            return
        }
        switch outcome {
        case let .success(result):
            // (Os arquivos com defeito têm o aviso deles.)
            forgetCard(order.source.folder.path, in: id)
            if result.isComplete {
                unfinishedCopies[id]?.removeAll { $0.id == order.id }
                if order.ejects, let volume = order.volume { ejectAfterCopy(volume) }
            } else {
                // Na hora, com o cartão ainda na mão (o aviso também fica no evento).
                let warning = Self.missingPhotos(result)
                alert = warning
                mac.notify(title: warning.title, body: warning.message)
            }
            if session.keepDownloaded == true {
                let folder = session.folderURL, tools = tools
                Task { await Disk.run { tools.setPinned(folder, true) } }
            }
            if order.source.copies { rereadCards() }
            if running[id]?.isPaused == true { settle(id) } else { startAnalysis(id) }
        case let .failure(error):
            if !(error is CancellationError) {
                log.write("\(ActivityLog.label(id)): a cópia parou (\(error.localizedDescription))")
                let isAlone = running[id]?.analysis == nil && running[id]?.copies.isEmpty == true
                if isAlone {
                    running[id]?.failure = error.localizedDescription
                } else {
                    // As outras fotos do evento continuam.
                    alert = AppAlert(title: tr("O cartão não foi copiado"), message: error.localizedDescription)
                }
                if case .noPhotos? = error as? JobError { unfinishedCopies[id]?.removeAll { $0.id == order.id } }
            }
            settle(id)
        }
    }

    /// O que dizer quando a cópia termina sem todas as fotos.
    nonisolated static func missingPhotos(_ result: PhotoIntake.Result) -> AppAlert {
        let missing = result.missing, isOne = missing.count == 1
        let title = isOne ? tr("1 foto não foi copiada") : tr("\(Format.photos(missing.count)) não foram copiadas")
        if let reason = result.interruption {
            return AppAlert(title: title, message: tr("\(reason) Conecte o cartão de novo e clique em Importar: o app copia só o que falta. As fotos que chegaram já estão sendo analisadas."))
        }
        var list = missing.prefix(3).map { "\($0.name): \($0.reason)" }
        if missing.count > 3 { list.append(tr("e mais \(Format.number(missing.count - 3))")) }
        let advice = isOne
            ? tr("Antes de formatar o cartão, veja se dá para salvar esta foto de outro jeito. As outras já estão no Mac, e a análise continua.")
            : tr("Antes de formatar o cartão, veja se dá para salvar estas fotos de outro jeito. As outras já estão no Mac, e a análise continua.")
        return AppAlert(title: title, message: list.joined(separator: "\n") + "\n\n" + advice)
    }

    /// A cópia foi conferida: o cartão já pode sair, mesmo com a análise no meio.
    private func ejectAfterCopy(_ volume: URL) {
        Task { [weak self] in
            do {
                try await self?.mac.eject(volume)
                self?.log.write("cartão ejetado depois da cópia")
                self?.refreshCards(announce: false)
            } catch {
                self?.alert = AppAlert(title: tr("A cópia terminou, mas o cartão não foi ejetado"), message: tr("\(error.localizedDescription)\n\nAs fotos já estão no Mac. Ejete o cartão pelo app ou pelo Finder antes de tirar."))
            }
        }
    }

    /// O que falta importar mudou.
    private func rereadCards() {
        for card in cards { readCard(card.volume) }
    }

    // MARK: Analisar

    func startAnalysis(_ id: UUID) {
        // A análise que já está rodando pega sozinha as fotos que chegaram.
        guard running[id]?.analysis == nil, let session = session(id) else {
            settle(id)
            return
        }
        begin(id)
        update(id, save: false) { $0.status = .analyzing }
        running[id]?.analysisProgress = session.editsChosen == true && session.summary.waiting == 0
            ? JobProgress(phase: .editing, total: session.toEdit)
            : JobProgress(phase: .analyzing, total: session.summary.waiting)
        refreshJob(id)
        if session.summary.waiting > 40 { askToNotify() }
        running[id]?.analysis = Task { [weak self] in
            do {
                try await self?.analyze(id)
                self?.analysisEnded(id, nil)
            } catch {
                self?.analysisEnded(id, error)
            }
        }
    }

    private func analyze(_ id: UUID) async throws {
        // Se o app fechou enquanto gravava, primeiro ele vê o que já tinha gravado.
        guard await loadPhotos(of: id), await recordInterruptedWrite(id) || session(id) != nil, let session = session(id) else { throw JobError.eventGone }
        guard let profile = profile(of: session) else { throw JobError.eventGone }
        let knowledge = await knowledge(for: session)
        try Task.checkCancellation()
        let plan = analysisPlan, animation = glowPolicy.label
        update(id, save: false) { event in
            event.addTimings {
                $0.analysisMode = plan.label
                $0.animation = animation
            }
            if let live = self.profile(event.profileID) { event.profileSnapshot = live }
        }
        let thumbnails = place.thumbnails(for: id)
        await Disk.run { try? FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true) }
        let measuresFocus = EventProcessor.measuresFocus(EventProcessor.culling(for: session, profile: profile))
        let work = EventAnalysis(
            profile: profile,
            knowledge: knowledge,
            analyzer: tools.analyzer(thumbnails, measuresFocus, session.quickAnalysis == true, session.choosesFirst != true),
            thumbnails: thumbnails,
            concurrency: plan.concurrency,
            priority: plan.priority,
            environment: environment(for: id),
            host: EventJobHost(model: self, event: id)
        )
        try await work.run()
    }

    private func analysisEnded(_ id: UUID, _ error: Error?) {
        running[id]?.analysis = nil
        running[id]?.analysisProgress = nil
        guard let session = session(id) else {
            settle(id)
            return
        }
        if let error {
            replacingAfterJob[id] = nil
            if !(error is CancellationError) {
                log.write("\(ActivityLog.label(id)): a análise parou (\(error.localizedDescription))")
                running[id]?.failure = error.localizedDescription
                if case .hanging? = error as? JobError {
                    alert = AppAlert(
                        title: tr("A análise parou"),
                        message: tr("O macOS parou de responder em várias fotos seguidas. O que já foi analisado está guardado.\n\nReinicie o Mac e clique em Continuar. Se acontecer de novo, use Ajuda > Salvar Diagnóstico.")
                    )
                }
            }
        } else {
            // A seleção foi feita de novo com o evento inteiro: os ajustes de
            // antes não voltam mais (as suas decisões, sim).
            history.forget(event: id) { $0.isCalculated }
            update(id, save: false) { $0.pending?.selects = false; $0.pending?.edits = false }
            if session.summary.waiting > 0, running[id]?.isPaused != true {
                // Chegaram mais fotos no último instante.
                startAnalysis(id)
                return
            }
        }
        settle(id)
    }

    // MARK: Terminar

    /// Um pedaço do trabalho acabou. Se foi o último, o evento fica pronto (ou pausado).
    private func settle(_ id: UUID) {
        guard let work = running[id] else { return }
        guard work.copies.isEmpty, work.analysis == nil else {
            refreshJob(id)
            return
        }
        running[id] = nil
        extraCopies[id] = nil
        if running.isEmpty { mac.allowSleep() }
        defer {
            writeWaitingSidecars(id)
            releaseUnused()
        }
        guard let session = session(id) else {
            jobs[id] = nil
            live[id] = nil
            unfinishedCopies[id] = nil
            return
        }
        let photos = session.isLoaded ? session.photos.count : session.summary.photos
        if photos == 0 {
            // Nada foi copiado: não deixa um evento vazio na lista.
            jobs[id] = nil
            live[id] = nil
            unfinishedCopies[id] = nil
            dropEvent(id)
            if let failure = work.failure { alert = AppAlert(title: tr("A importação não começou"), message: failure) }
            return
        }
        let isComplete = !work.isPaused && work.failure == nil
        update(id) { event in
            if isComplete, event.status != .ready, event.wasFinished { event.status = .ready }
            if !isComplete { event.status = event.wasFinished ? .ready : .paused }
        }
        if isComplete {
            jobs[id] = JobProgress(phase: .done, completed: photos, total: photos)
            finished(id)
        } else {
            jobs[id] = work.failure.map { JobProgress(phase: .failed($0)) }
            if work.failure == nil { live[id] = nil }
        }
    }

    private func finished(_ id: UUID) {
        guard let session = session(id) else { return }
        log.write("\(ActivityLog.label(id)): pronto, \(session.summary.kept) mantidas, \(session.summary.rejected) rejeitadas, \(session.summary.failed) com erro")
        if session.toEdit > 0 {
            let chosen = Format.photos(session.toEdit)
            mac.notify(title: tr("A seleção de \(session.eventName) está pronta"), body: tr("O app separou \(chosen). Confira e clique em Editar."))
            return
        }
        var body = "\(Format.kept(session.summary.kept)), \(Format.rejected(session.summary.rejected))."
        if session.summary.failed > 0 { body += tr(" \(Format.photos(session.summary.failed)) com erro.") }
        mac.notify(title: tr("\(session.eventName) está pronto"), body: body + tr(" Já pode abrir no Lightroom."))
        checkLightroomEdits(id)
        // Você revisou enquanto o app analisava: o seu critério pode mudar as que faltam.
        Task { await offerCriterion(id) }
    }

    /// Pede para mandar notificações só quando há uma análise longa pela frente.
    private func askToNotify() {
        guard !askedToNotify else { return }
        askedToNotify = true
        mac.askToNotify()
    }

    // MARK: Andamento

    func show(_ progress: JobProgress, of id: UUID, copy: UUID?) {
        guard var work = running[id] else { return }
        if let copy {
            guard let index = work.copyProgress.firstIndex(where: { $0.id == copy }) else { return }
            work.copyProgress[index].progress = progress
        } else {
            guard let current = work.analysisProgress else { return }
            // Avisos fora de ordem não fazem a barra voltar.
            if current.phase == progress.phase, current.phaseStartedAt == progress.phaseStartedAt, progress.completed < current.completed { return }
            work.analysisProgress = progress
        }
        running[id] = work
        refreshJob(id)
    }

    func show(_ activity: PipelineEvent, of id: UUID, copy: UUID?) {
        guard let work = running[id] else { return }
        // Com a análise na tela, a cópia do outro cartão não troca a linha de status.
        if copy != nil, work.analysis != nil { return }
        live[id]?.apply(activity)
    }

    /// A análise aparece na frente da cópia de outro cartão.
    private func refreshJob(_ id: UUID) {
        guard let work = running[id] else { return }
        let copying = work.copyProgress.first?.progress
        if let progress = work.analysisProgress ?? copying { jobs[id] = progress }
        extraCopies[id] = work.analysisProgress == nil ? nil : copying
    }
}
