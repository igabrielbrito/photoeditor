import Foundation
import PhotoEditorCore

/// XMP de um evento esperando para ser gravados.
struct PendingSidecars {
    /// nil = todas as fotos do evento.
    var ids: Set<String>? = []
    /// Fotos que você acabou de decidir aqui (a sua escolha vale mais que a nota do Lightroom).
    var decided: Set<String> = []
    /// Troca também as fotos que você editou no Lightroom, guardando os arquivos aqui.
    var backup: URL?
    /// Pedido pela importação (que espera o resultado).
    var isForJob = false
    var progress: (@Sendable (Int) -> Void)?
    /// Chamados quando a gravação terminar.
    var completions: [@MainActor (SidecarBatch.Report) -> Void] = []

    mutating func add(_ more: Set<String>?, decided moreDecided: Set<String>) {
        if let more, let current = ids { ids = current.union(more) } else { ids = nil }
        decided.formUnion(moreDecided)
    }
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
        var completions: [@MainActor (SidecarBatch.Report) -> Void]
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
    ///   - backup: troca também as fotos editadas no Lightroom, e guarda os arquivos de antes aqui.
    func queueSidecars(_ id: UUID, ids: Set<String>?, decided: Set<String> = [], backup: URL? = nil, delay: Duration = .milliseconds(500), completion: (@MainActor (SidecarBatch.Report) -> Void)? = nil) {
        guard session(id) != nil else {
            completion?(SidecarBatch.Report())
            return
        }
        var entry = pendingSidecars[id] ?? PendingSidecars()
        entry.add(ids, decided: decided)
        if let backup { entry.backup = backup }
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
            entry.add(nil, decided: [])
            entry.isForJob = true
            entry.progress = onProgress
            if let backup = replacingAfterJob.removeValue(forKey: id) { entry.backup = backup }
            entry.completions.append { continuation.resume(returning: $0) }
            pendingSidecars[id] = entry
            sidecarTimers.removeValue(forKey: id)?.cancel()
            startSidecarWrite(id)
        }
    }

    /// Há XMP esperando ou sendo gravados neste evento.
    func hasSidecarWork(_ id: UUID) -> Bool {
        pendingSidecars[id] != nil || sidecarsInFlight.contains(id)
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
        guard let entry = pendingSidecars[id], !sidecarsInFlight.contains(id) else { return nil }
        guard let session = session(id), let profile = profile(of: session) else {
            // O evento ou o perfil não existe mais.
            pendingSidecars[id] = nil
            entry.completions.forEach { $0(SidecarBatch.Report()) }
            return nil
        }
        // Com a análise no meio, só ela grava (no fim); num evento pausado, espera terminar.
        guard session.isLoaded, entry.isForJob || (session.status == .ready && !isBusy(id)) else { return nil }
        pendingSidecars[id] = nil
        let options = SidecarBatch.Options(
            presetNames: presetNames(profile.id),
            creatorTool: place.creatorTool,
            only: entry.ids,
            decided: entry.decided,
            replacingEdits: entry.backup != nil,
            backupFolder: entry.backup
        )
        return (SidecarOrder(session: session, profile: profile, options: options), entry)
    }

    nonisolated private static func write(_ order: SidecarOrder, _ entry: PendingSidecars, tools: MacTools) -> SidecarResults.Item {
        var after = order.session
        let folder = order.session.folderURL, isOnCard = tools.isOnCard(folder)
        if !isOnCard { tools.bringSidecars(of: entry.ids.map(Array.init) ?? order.session.photos.map(\.id), in: folder) }
        let report = isOnCard ? SidecarBatch.Report() : SidecarBatch.write(&after, profile: order.profile, options: order.options) { entry.progress?($0) }
        func touched(_ photos: [SessionPhoto]) -> [SessionPhoto] {
            guard let ids = entry.ids else { return photos }
            return photos.filter { ids.contains($0.id) }
        }
        return .init(event: order.session.id, before: touched(order.session.photos), after: touched(after.photos), report: report, isOnCard: isOnCard, completions: entry.completions)
    }

    /// Espera terminar o que está para ser gravado neste evento.
    func settleSidecars(_ id: UUID) async {
        guard hasSidecarWork(id), session(id)?.status == .ready, !isBusy(id) else { return }
        await withCheckedContinuation { continuation in
            queueSidecars(id, ids: [], delay: .zero) { _ in continuation.resume() }
        }
    }

    private func startSidecarWrite(_ id: UUID) {
        if pendingSidecars[id] != nil, let session = session(id), !session.isLoaded {
            // O evento saiu da memória: lê de novo e grava.
            Task { [weak self] in
                guard let self else { return }
                if await self.loadPhotos(of: id) {
                    self.startSidecarWrite(id)
                } else {
                    self.pendingSidecars.removeValue(forKey: id)?.completions.forEach { $0(SidecarBatch.Report()) }
                }
            }
            return
        }
        guard let (order, entry) = takeSidecars(id) else { return }
        sidecarsInFlight.insert(id)
        let results = sidecarResults, tools = tools
        Disk.sidecars.async { [weak self] in
            results.add(Self.write(order, entry, tools: tools))
            Task { @MainActor [weak self] in self?.collectSidecarResults() }
        }
    }

    /// Traz para o evento o que foi gravado em segundo plano.
    func collectSidecarResults() {
        for item in sidecarResults.takeAll() {
            sidecarsInFlight.remove(item.event)
            merge(item)
            for completion in item.completions { completion(item.report) }
            // Mudanças feitas durante a gravação: grava de novo.
            if sidecarTimers[item.event] == nil { startSidecarWrite(item.event) }
        }
        releaseUnused()
    }

    private func merge(_ item: SidecarResults.Item) {
        guard !item.isOnCard else { return }
        update(item.event) { session in
            let verdicts = session.merge(written: item.after, startedFrom: item.before)
            if item.report.written > 0 { session.sidecarsUpdatedAt = Date() }
            if !verdicts.isEmpty {
                session.reviewsChanged = true
                session.lastActivityAt = Date()
            }
        }
        if item.report.written > 0 { workPulses += 1 }
        if item.report.failed > 0 { sidecarsFailed(item) }
    }

    private func sidecarsFailed(_ item: SidecarResults.Item) {
        let reason = item.report.firstError ?? "O macOS não deixou gravar."
        log.write("\(ActivityLog.label(item.event)): \(item.report.failed) XMP não gravados (\(reason))")
        guard Date().timeIntervalSince(lastSidecarAlert) > 60 else { return }
        lastSidecarAlert = Date()
        alert = AppAlert(
            title: "Os ajustes de \(Format.photos(item.report.failed)) não foram gravados",
            message: "\(reason)\n\nConfira se a pasta do evento está no lugar e se há espaço no disco. Depois, use Refazer no evento."
        )
    }

    /// Grava na hora os XMP que estavam esperando (e espera os que estão sendo gravados).
    func flushSidecarWrites() {
        Disk.sidecars.sync {}
        collectSidecarResults()
        for id in Array(pendingSidecars.keys) {
            sidecarTimers.removeValue(forKey: id)?.cancel()
            // `collectSidecarResults` pode ter começado outra gravação deste evento.
            if sidecarsInFlight.contains(id) {
                Disk.sidecars.sync {}
                collectSidecarResults()
            }
            guard let (order, entry) = takeSidecars(id) else { continue }
            let tools = tools
            sidecarResults.add(Disk.sidecars.sync { Self.write(order, entry, tools: tools) })
            collectSidecarResults()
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
