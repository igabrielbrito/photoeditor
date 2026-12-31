import Foundation
import PhotoEditorCore

/// XMP de um evento esperando para ser gravados.
struct PendingSidecars {
    /// nil = todas as fotos do evento.
    var ids: Set<String>? = []
    /// Fotos que você acabou de decidir aqui (a sua escolha vale mais que a nota do Lightroom).
    var decided: Set<String> = []
    /// Fotos que você editou no Lightroom e mandou trocar.
    var replacement: Replacement?
    /// Pedido pela importação (que espera o resultado).
    var isForJob = false
    var progress: (@Sendable (Int) -> Void)?
    /// O que uma gravação que parou no meio já tinha feito.
    var partial = SidecarBatch.Report()
    /// Chamados quando a gravação terminar.
    var completions: [@MainActor (SidecarBatch.Report) -> Void] = []

    struct Replacement: Sendable {
        /// nil = todas as fotos do evento.
        var ids: Set<String>?
        /// Onde ficam guardados os arquivos de antes.
        var folder: URL
    }

    mutating func add(_ more: Set<String>?, decided moreDecided: Set<String> = []) {
        if let more, let current = ids { ids = current.union(more) } else { ids = nil }
        decided.formUnion(moreDecided)
    }

    /// Troca também as que você editou no Lightroom (só entre estas), guardando os arquivos aqui.
    mutating func replace(_ more: Set<String>?, keepingIn folder: URL) {
        guard let replacement else {
            self.replacement = Replacement(ids: more, folder: folder)
            return
        }
        var all: Set<String>?
        if let more, let current = replacement.ids { all = current.union(more) }
        self.replacement = Replacement(ids: all, folder: folder)
    }

    /// Pode mudar a edição (e não só as notas das fotos que você acabou de decidir).
    var changesEdits: Bool { SidecarRequests.changesEdits(ids, decided: decided) }

    /// O que ficou de uma gravação que parou no meio volta para a fila.
    mutating func takeBack(_ entry: PendingSidecars, left: Set<String>, report: SidecarBatch.Report) {
        ids = ids.map { $0.union(left) }
        decided.formUnion(entry.decided.intersection(left))
        if let old = entry.replacement {
            replace(old.ids?.intersection(left) ?? left, keepingIn: replacement?.folder ?? old.folder)
        }
        isForJob = isForJob || entry.isForJob
        progress = progress ?? entry.progress
        partial = partial.adding(report)
        completions = entry.completions + completions
    }
}

/// Os pedidos de gravação de um evento, em ordem. Quem lê os XMP em segundo
/// plano descobre por aqui o que o app mudou (ou vai mudar) enquanto lia.
struct SidecarRequests {
    private var asked = 0
    private var taken = 0
    /// Até qual pedido o resultado já voltou para o evento.
    private(set) var done = 0
    private var last: [String: Int] = [:]
    private var lastForAll = 0
    private var lastEdit = 0

    static func changesEdits(_ ids: Set<String>?, decided: Set<String>) -> Bool {
        guard let ids else { return true }
        return !ids.isSubset(of: decided)
    }

    mutating func ask(_ ids: Set<String>?, decided: Set<String> = []) {
        asked += 1
        if let ids {
            for id in ids { last[id] = asked }
        } else {
            last = [:]
            lastForAll = asked
        }
        if Self.changesEdits(ids, decided: decided) { lastEdit = asked }
    }

    mutating func take() { taken = asked }
    mutating func finish() { done = taken }

    /// O app mudou (ou vai mudar) o XMP desta foto depois da marca (um `done` de antes)?
    func touched(_ id: String, since mark: Int) -> Bool { max(last[id] ?? 0, lastForAll) > mark }
    /// O app gravou (ou vai gravar) outra edição depois da marca?
    func editsChanged(since mark: Int) -> Bool { lastEdit > mark }
}

/// Uma gravação em andamento. Dá para mandar parar: a edição mudou de novo.
final class SidecarWrite: @unchecked Sendable {
    /// Fotos que você tinha acabado de decidir.
    let decided: Set<String>
    /// As editadas no Lightroom que ela troca, porque você mandou.
    let replacement: PendingSidecars.Replacement?
    private let lock = NSLock()
    private var stopped = false

    init(_ entry: PendingSidecars) { (decided, replacement) = (entry.decided, entry.replacement) }

    var isStopped: Bool { lock.withLock { stopped } }
    func stop() { lock.withLock { stopped = true } }
}

/// Resultados das gravações em segundo plano, esperando para voltar ao evento.
final class SidecarResults: @unchecked Sendable {
    struct Item {
        var event: UUID
        var before: [SessionPhoto]
        var after: [SessionPhoto]
        var report: SidecarBatch.Report
        /// O evento está num cartão: nada foi gravado.
        var isOnCard: Bool
        /// A pasta do evento não está no lugar: nada foi gravado.
        var isFolderGone: Bool
        var entry: PendingSidecars
    }

    private let lock = NSLock()
    private var items: [Item] = []

    func add(_ item: Item) {
        lock.lock(); defer { lock.unlock() }
        items.append(item)
    }

    func takeAll() -> [Item] {
        lock.lock(); defer { lock.unlock() }
        let taken = items
        items = []
        return taken
    }
}

extension AppModel {
    /// Grava os XMP de um evento um instante depois, fora da tela.
    /// - Parameters:
    ///   - ids: nil = todas as fotos (só as que mudaram são regravadas).
    ///   - backup: troca também as que você editou no Lightroom, e guarda os arquivos de antes aqui.
    func queueSidecars(_ id: UUID, ids: Set<String>?, decided: Set<String> = [], backup: URL? = nil, delay: Duration = .milliseconds(500), completion: (@MainActor (SidecarBatch.Report) -> Void)? = nil) {
        guard session(id) != nil else {
            completion?(SidecarBatch.Report())
            return
        }
        var entry = pendingSidecars[id] ?? PendingSidecars()
        entry.add(ids, decided: decided)
        sidecarRequests[id, default: SidecarRequests()].ask(ids, decided: decided)
        if let backup { entry.replace(ids, keepingIn: backup) }
        if let completion { entry.completions.append(completion) }
        pendingSidecars[id] = entry
        sidecarTimers[id]?.cancel()
        sidecarTimers[id] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.sidecarTimers[id] = nil
            self.startSidecarWrite(id)
        }
    }

    /// A gravação no fim da análise: espera a vez na mesma fila das outras.
    func writeSidecarsForJob(_ id: UUID, onProgress: @escaping @Sendable (Int) -> Void) async -> SidecarBatch.Report {
        await withCheckedContinuation { continuation in
            var entry = pendingSidecars[id] ?? PendingSidecars()
            entry.add(nil)
            sidecarRequests[id, default: SidecarRequests()].ask(nil)
            entry.isForJob = true
            entry.progress = onProgress
            if let backup = replacingAfterJob.removeValue(forKey: id) { entry.replace(nil, keepingIn: backup) }
            entry.completions.append { continuation.resume(returning: $0) }
            pendingSidecars[id] = entry
            sidecarTimers.removeValue(forKey: id)?.cancel()
            startSidecarWrite(id)
        }
    }

    /// Há XMP esperando ou sendo gravados neste evento.
    func hasSidecarWork(_ id: UUID) -> Bool {
        pendingSidecars[id] != nil || sidecarsInFlight[id] != nil
    }

    /// O trabalho do evento terminou (ou parou): grava o que você decidiu enquanto isso.
    func writeWaitingSidecars(_ id: UUID) {
        guard pendingSidecars[id] != nil, sidecarTimers[id] == nil else { return }
        startSidecarWrite(id)
    }

    private struct SidecarOrder: Sendable {
        var session: ImportSession
        var profile: Profile
        var options: SidecarBatch.Options
    }

    /// O que gravar agora neste evento (nil = ainda não dá: espera).
    private func takeSidecars(_ id: UUID) -> (order: SidecarOrder, entry: PendingSidecars)? {
        guard let entry = pendingSidecars[id], sidecarsInFlight[id] == nil else { return nil }
        guard let session = session(id), let profile = profile(of: session) else {
            // O evento ou o perfil não existe mais.
            dropPendingSidecars(id)
            return nil
        }
        // Com a análise no meio, só ela grava (no fim); num evento pausado, espera terminar.
        guard session.isLoaded, entry.isForJob || (session.status == .ready && !isBusy(id)) else { return nil }
        // Antes, o app vê o que ele mesmo gravou quando fechou no meio.
        guard session.pending?.writes != true else { return nil }
        pendingSidecars[id] = nil
        sidecarRequests[id]?.take()
        return (SidecarOrder(session: session, profile: profile, options: sidecarOptions(entry, profile: profile)), entry)
    }

    private func sidecarOptions(_ entry: PendingSidecars, profile: Profile) -> SidecarBatch.Options {
        SidecarBatch.Options(
            presetNames: presetNames(profile.id),
            creatorTool: place.creatorTool,
            only: entry.ids,
            decided: entry.decided,
            replacingEdits: entry.replacement != nil,
            replaceable: entry.replacement?.ids,
            backupFolder: entry.replacement?.folder
        )
    }

    /// O que estava na fila não vai mais ser gravado (agora).
    private func dropPendingSidecars(_ id: UUID) {
        guard let entry = pendingSidecars.removeValue(forKey: id) else { return }
        sidecarRequests[id]?.take()
        sidecarRequests[id]?.finish()
        entry.completions.forEach { $0(entry.partial) }
    }

    nonisolated private static func write(_ order: SidecarOrder, _ entry: PendingSidecars, _ work: SidecarWrite, tools: MacTools) -> SidecarResults.Item {
        var after = order.session, report = SidecarBatch.Report()
        let folder = order.session.folderURL, isOnCard = tools.isOnCard(folder)
        let isFolderGone = !isOnCard && !FileManager.default.fileExists(atPath: folder.path)
        if !isOnCard, !isFolderGone {
            tools.bringSidecars(of: entry.ids.map(Array.init) ?? order.session.photos.map(\.id), in: folder)
            report = SidecarBatch.write(&after, profile: order.profile, options: order.options, shouldStop: { work.isStopped }) { entry.progress?($0) }
        }
        func touched(_ photos: [SessionPhoto]) -> [SessionPhoto] {
            guard let ids = entry.ids else { return photos }
            return photos.filter { ids.contains($0.id) }
        }
        return .init(event: order.session.id, before: touched(order.session.photos), after: touched(after.photos), report: report, isOnCard: isOnCard, isFolderGone: isFolderGone, entry: entry)
    }

    /// Espera terminar o que está para ser gravado neste evento.
    func settleSidecars(_ id: UUID) async {
        guard hasSidecarWork(id), session(id)?.status == .ready, !isBusy(id) else { return }
        await withCheckedContinuation { continuation in
            queueSidecars(id, ids: [], delay: .zero) { _ in continuation.resume() }
        }
    }

    private func startSidecarWrite(_ id: UUID) {
        guard pendingSidecars[id] != nil, sidecarHolds[id] == nil else { return }
        if let session = session(id), !session.isLoaded || session.pending?.writes == true {
            // O evento saiu da memória (lê de novo e grava), ou o app fechou no
            // meio da última gravação (vê o que ficou pronto e grava o resto).
            Task { [weak self] in
                guard let self else { return }
                if await self.loadPhotos(of: id), await self.recordInterruptedWrite(id) {
                    self.startSidecarWrite(id)
                } else {
                    // Ainda sem a pasta: o que você decidiu também espera por ela.
                    self.keepForLater(id, decided: self.pendingSidecars[id]?.decided ?? [])
                    self.dropPendingSidecars(id)
                }
            }
            return
        }
        guard let (order, entry) = takeSidecars(id) else { return }
        let results = sidecarResults, tools = tools, work = SidecarWrite(entry)
        sidecarsInFlight[id] = work
        // O evento vai para o disco antes dos XMP: se o app fechar no meio, ele
        // sabe o que estava gravando. (Uma decisão sua não precisa: ela está no XMP.)
        let isNoted = entry.changesEdits
        if isNoted { send([id]) }
        Disk.sidecars.async { [weak self] in
            if isNoted { Disk.sessions.sync {} }
            results.add(Self.write(order, entry, work, tools: tools))
            Task { @MainActor [weak self] in self?.collectSidecarResults() }
        }
    }

    /// Para a gravação em andamento e segura a fila enquanto a edição do evento
    /// muda: o que faltava é gravado depois, já com a edição nova.
    func changingEdits<Value>(of id: UUID, _ change: () async -> Value) async -> Value {
        sidecarHolds[id, default: 0] += 1
        if let work = sidecarsInFlight[id] {
            work.stop()
            await withCheckedContinuation { sidecarWaiters[id, default: []].append($0) }
        }
        let value = await change()
        let holds = (sidecarHolds[id] ?? 1) - 1
        sidecarHolds[id] = holds > 0 ? holds : nil
        if holds == 0, sidecarTimers[id] == nil { startSidecarWrite(id) }
        return value
    }

    /// Traz para o evento o que foi gravado em segundo plano.
    func collectSidecarResults() {
        for item in sidecarResults.takeAll() {
            let id = item.event
            sidecarsInFlight[id] = nil
            if let left = item.report.left, session(id) != nil {
                // Parou no meio, a pedido: o resto volta para a fila, com quem espera por ele.
                merge(item, isLast: false)
                pendingSidecars[id, default: PendingSidecars()].takeBack(item.entry, left: left, report: item.report)
                sidecarRequests[id, default: SidecarRequests()].ask(left, decided: item.entry.decided)
            } else {
                merge(item, isLast: pendingSidecars[id] == nil)
                let report = item.entry.partial.adding(item.report)
                for completion in item.entry.completions { completion(report) }
            }
            sidecarWaiters.removeValue(forKey: id)?.forEach { $0.resume() }
            // Mudanças feitas durante a gravação: grava de novo.
            if sidecarTimers[id] == nil { startSidecarWrite(id) }
        }
        releaseUnused()
    }

    /// - Parameter isLast: não falta gravar mais nada neste evento.
    private func merge(_ item: SidecarResults.Item, isLast: Bool) {
        let id = item.event
        sidecarRequests[id]?.finish()
        if !item.isOnCard { noteFolder(of: id, isGone: item.isFolderGone) }
        if item.isFolderGone {
            // Os XMP ficam para quando a pasta voltar.
            log.write("\(ActivityLog.label(id)): a pasta não está no lugar, os XMP esperam por ela")
            keepForLater(id, decided: item.entry.decided)
            return
        }
        let isDone = isLast && calculations[id] == nil && session(id)?.pending?.isEmpty == true
        guard !item.isOnCard || isDone else { return }
        update(id) { session in
            let verdicts = session.merge(written: item.after, startedFrom: item.before)
            if item.report.written > 0 { session.sidecarsUpdatedAt = Date() }
            if !verdicts.isEmpty {
                session.reviewsChanged = true
                session.lastActivityAt = Date()
            }
            if isDone { session.pending = nil }
        }
        if item.report.written > 0 { workPulses += 1 }
        if item.report.failed > 0 { sidecarsFailed(item) }
        // As que você mandou trocar deixaram de ser edições suas.
        if !item.report.replaced.isEmpty {
            lightroomEdited[id]?.subtract(item.report.replaced)
            checkLightroomEdits(id)
        }
    }

    /// Os XMP do evento ficam para quando der (ver `finishPendingWork`).
    private func keepForLater(_ id: UUID, decided: Set<String>) {
        let edited = editsToKeep(id)
        update(id) { event in
            event.pending = (event.pending ?? PendingWork()).with {
                $0.writes = true
                $0.decided.formUnion(decided)
                $0.edited.formUnion(edited)
            }
        }
    }

    /// As fotos que você editou no Lightroom, menos as que mandou trocar.
    func editsToKeep(_ id: UUID) -> Set<String> {
        var edited = lightroomEdited[id] ?? []
        for replacement in [sidecarsInFlight[id]?.replacement, pendingSidecars[id]?.replacement].compactMap({ $0 }) {
            edited = replacement.ids.map { edited.subtracting($0) } ?? []
        }
        return edited
    }

    private func sidecarsFailed(_ item: SidecarResults.Item) {
        let reason = item.report.firstError ?? tr("O macOS não deixou gravar.")
        log.write("\(ActivityLog.label(item.event)): \(item.report.failed) XMP não gravados (\(reason))")
        guard Date().timeIntervalSince(lastSidecarAlert) > 60 else { return }
        lastSidecarAlert = Date()
        alert = AppAlert(
            title: tr("Os ajustes de \(Format.photos(item.report.failed)) não foram gravados"),
            message: tr("\(reason)\n\nConfira se a pasta do evento está no lugar e se há espaço no disco. Depois, use Refazer no evento.")
        )
    }

    /// Grava na hora os XMP que estavam esperando (e espera os que estão sendo gravados).
    func flushSidecarWrites() {
        Disk.sidecars.sync {}
        collectSidecarResults()
        for id in Array(pendingSidecars.keys) {
            sidecarTimers.removeValue(forKey: id)?.cancel()
            startSidecarWrite(id)
            // Uma gravação pode começar outra (o que chegou enquanto ela rodava).
            while sidecarsInFlight[id] != nil {
                Disk.sidecars.sync {}
                collectSidecarResults()
            }
        }
    }
}

public extension AppModel {
    /// Grava na hora os XMP e os eventos que estavam esperando (antes de abrir
    /// o Lightroom, de atualizar e de fechar o app).
    func flushPendingWrites() {
        flushSidecarWrites()
        saveAllNow()
    }
}
