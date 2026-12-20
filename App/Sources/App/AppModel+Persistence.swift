import Foundation
import PhotoEditorCore

/// XMP de um evento esperando para ser gravados.
struct PendingSidecars {
    /// nil = todas as fotos do evento.
    var ids: Set<String>? = []
    /// Fotos que você acabou de decidir aqui (a sua escolha vale mais que a nota antiga do Lightroom).
    var decided: Set<String> = []
    /// Chamados quando a gravação terminar.
    var completions: [@MainActor (ImportPipeline.WriteReport) -> Void] = []

    mutating func add(_ more: Set<String>?, decided moreDecided: Set<String>) {
        if let more, let current = ids {
            ids = current.union(more)
        } else {
            ids = nil
        }
        decided.formUnion(moreDecided)
    }
}

/// Resultados das gravações em segundo plano, esperando para voltar ao evento.
final class SidecarResults: @unchecked Sendable {
    struct Item {
        var sessionID: UUID
        var before: ImportSession
        var after: ImportSession
        var ids: Set<String>?
        var report: ImportPipeline.WriteReport
        var completions: [@MainActor (ImportPipeline.WriteReport) -> Void]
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

/// Fila única para gravar em disco: os eventos (JSON) e os XMP não disputam o disco
/// com a interface, e fechar o app espera o que está sendo gravado.
enum DiskQueue {
    static let sessions = DispatchQueue(label: "photoeditor.sessions", qos: .utility)
    static let sidecars = DispatchQueue(label: "photoeditor.sidecars", qos: .userInitiated)
}

extension AppModel {
    // MARK: - Salvar os eventos

    /// Salva o evento um instante depois (várias mudanças seguidas viram uma
    /// gravação só, fora da tela). Um evento grande tem dezenas de MB: gravar a
    /// cada clique travava a revisão.
    func saveLater(_ sessionID: UUID) {
        pendingSaves.insert(sessionID)
        guard saveTimer == nil else { return }
        saveTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.saveTimerFired()
        }
    }

    private func saveTimerFired() {
        saveTimer = nil
        guard !pendingSaves.isEmpty else { return }
        // Uma gravação ainda em andamento: tenta de novo daqui a pouco.
        if saveInFlight {
            let pending = pendingSaves
            pendingSaves = []
            for id in pending { saveLater(id) }
            return
        }
        let snapshots = pendingSaves.compactMap { id in sessions.first(where: { $0.id == id }) }
        pendingSaves = []
        guard !snapshots.isEmpty else { return }
        saveInFlight = true
        let store = sessionStore
        DiskQueue.sessions.async { [weak self] in
            for session in snapshots { try? store.save(session) }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.saveInFlight = false } }
        }
    }

    /// Grava agora tudo o que estava esperando (ao fechar o app, antes de abrir o Lightroom).
    func saveAllNow() {
        saveTimer?.cancel()
        saveTimer = nil
        let snapshots = pendingSaves.compactMap { id in sessions.first(where: { $0.id == id }) }
        pendingSaves = []
        let store = sessionStore
        // Espera a gravação em andamento e grava o que falta, na ordem.
        DiskQueue.sessions.sync {
            for session in snapshots { try? store.save(session) }
        }
        saveFeedbackNow()
    }

    /// Apaga o evento do disco (depois de qualquer gravação pendente dele).
    func deleteSessionFile(_ id: UUID) {
        pendingSaves.remove(id)
        let store = sessionStore
        DiskQueue.sessions.async { store.delete(id) }
    }

    // MARK: - Salvar as revisões

    func saveFeedbackLater(_ profileID: UUID) {
        let first = pendingFeedback.isEmpty
        pendingFeedback.insert(profileID)
        guard first else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.saveFeedbackNow(inBackground: true)
        }
    }

    func saveFeedbackNow(inBackground: Bool = false) {
        guard !pendingFeedback.isEmpty else { return }
        let lists = pendingFeedback.map { ($0, feedback(for: $0)) }
        pendingFeedback = []
        let store = profileStore
        let work = { for (id, list) in lists { try? store.saveFeedback(list, for: id) } }
        if inBackground { DiskQueue.sessions.async(execute: work) } else { DiskQueue.sessions.sync(execute: work) }
    }

    // MARK: - Gravar os XMP em segundo plano

    /// Grava os XMP de um evento um instante depois, fora da tela.
    /// `ids` nil = todas as fotos (só as que mudaram são regravadas).
    func queueSidecars(_ sessionID: UUID, ids: Set<String>?, decided: Set<String> = [], delay: Duration = .milliseconds(500), completion: (@MainActor (ImportPipeline.WriteReport) -> Void)? = nil) {
        var entry = pendingSidecars[sessionID] ?? PendingSidecars()
        entry.add(ids, decided: decided)
        if let completion { entry.completions.append(completion) }
        pendingSidecars[sessionID] = entry
        pendingWrites[sessionID]?.cancel()
        pendingWrites[sessionID] = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.startSidecarWrite(sessionID)
        }
    }

    /// Há XMP esperando ou sendo gravados neste evento.
    func hasSidecarWork(_ sessionID: UUID) -> Bool {
        pendingWrites[sessionID] != nil || pendingSidecars[sessionID] != nil || sidecarsInFlight.contains(sessionID)
    }

    private func startSidecarWrite(_ sessionID: UUID) {
        pendingWrites[sessionID] = nil
        // Uma gravação de cada vez por evento; a próxima começa quando esta terminar.
        guard !sidecarsInFlight.contains(sessionID) else { return }
        guard let entry = pendingSidecars.removeValue(forKey: sessionID),
              let session = session(sessionID), session.status == .ready,
              let profile = profile(session.profileID) else { return }
        sidecarsInFlight.insert(sessionID)
        let names = presetNames(profile.id)
        let results = sidecarResults
        DiskQueue.sidecars.async { [weak self] in
            var after = session
            let report = ImportPipeline.writeSidecars(&after, profile: profile, presetNames: names, only: entry.ids, decided: entry.decided)
            results.add(.init(sessionID: sessionID, before: session, after: after, ids: entry.ids, report: report, completions: entry.completions))
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.collectSidecarResults() } }
        }
    }

    /// Traz para o evento o que foi gravado em segundo plano.
    func collectSidecarResults() {
        for item in sidecarResults.takeAll() {
            sidecarsInFlight.remove(item.sessionID)
            mergeWritten(item)
            for completion in item.completions { completion(item.report) }
            // Mudanças feitas durante a gravação: grava de novo.
            if pendingSidecars[item.sessionID] != nil, pendingWrites[item.sessionID] == nil {
                startSidecarWrite(item.sessionID)
            }
        }
    }

    private func mergeWritten(_ item: SidecarResults.Item) {
        guard let index = sessions.firstIndex(where: { $0.id == item.sessionID }) else { return }
        var live = sessions[index]
        let before = Dictionary(item.before.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(item.after.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var fromLightroom: [(photoID: String, verdict: Verdict)] = []
        for photoIndex in live.photos.indices {
            let id = live.photos[photoIndex].id
            if let ids = item.ids, !ids.contains(id) { continue }
            guard let old = before[id], let new = after[id] else { continue }
            // O que está no disco agora.
            live.photos[photoIndex].written = new.written
            live.photos[photoIndex].writtenSidecarHash = new.writtenSidecarHash
            live.photos[photoIndex].alternativeFile = new.alternativeFile
            live.photos[photoIndex].alternativeWritten = new.alternativeWritten
            live.photos[photoIndex].alternativeSidecarHash = new.alternativeSidecarHash
            // Nota dada no Lightroom (só se você não mudou a foto aqui enquanto gravava).
            if new.override != old.override, live.photos[photoIndex].override == old.override {
                live.photos[photoIndex].override = new.override
                if let verdict = new.override { fromLightroom.append((id, verdict)) }
            }
        }
        if item.report.written > 0 { live.sidecarsUpdatedAt = Date() }
        sessions[index] = live
        recordLightroomVerdicts(fromLightroom, in: live)
        saveLater(item.sessionID)
        workPulses += 1
    }

    /// Grava na hora os XMP que estavam esperando (e espera os que estão sendo gravados).
    func flushSidecarWrites() {
        DiskQueue.sidecars.sync {}
        collectSidecarResults()
        for (sessionID, task) in pendingWrites {
            task.cancel()
            pendingWrites[sessionID] = nil
        }
        for (sessionID, entry) in pendingSidecars {
            pendingSidecars[sessionID] = nil
            guard let index = sessions.firstIndex(where: { $0.id == sessionID }), sessions[index].status == .ready,
                  let profile = profile(sessions[index].profileID) else { continue }
            var session = sessions[index]
            let report = writeSidecars(&session, profile: profile, only: entry.ids, decided: entry.decided)
            sessions[index] = session
            saveLater(sessionID)
            for completion in entry.completions { completion(report) }
        }
    }
}
