import Foundation
import PhotoEditorCore

/// O app fechou (ou o Mac desligou) no meio de um ajuste ou de uma gravação:
/// quando abre de novo, ele termina o que faltava, sem perguntar nada.
extension AppModel {
    /// Quantas vezes o app tenta sozinho. Se é isso que o derruba, ele para de insistir.
    nonisolated static var finishAttempts: Int { 2 }

    /// Depois de abrir: um evento de cada vez.
    func finishPendingWork() async {
        for id in sessions.filter({ $0.status == .ready && $0.pending?.isEmpty == false }).map(\.id) { await finishPendingWork(of: id) }
        // As revisões que ainda não tinham ido para o perfil.
        for id in sessions.filter({ $0.reviewsChanged == true }).map(\.id) where await loadPhotos(of: id) { await learnReviews(of: id) }
    }

    /// Termina o que ficou pela metade neste evento: a seleção e a edição com os
    /// ajustes que você já tinha escolhido, e os XMP.
    func finishPendingWork(of id: UUID) async {
        guard !finishing.contains(id), (session(id)?.pending?.attempts ?? 0) < Self.finishAttempts else { return }
        finishing.insert(id)
        defer {
            finishing.remove(id)
            releaseUnused()
        }
        guard await loadPhotos(of: id), await recordInterruptedWrite(id), session(id)?.status == .ready else { return }
        log.write("\(ActivityLog.label(id)): terminar o que ficou pela metade")
        // A tentativa vai para o disco antes de começar: se é isso que derruba o app, ela conta.
        update(id) { $0.pending?.attempts += 1 }
        await saveNow(id)
        guard let session = session(id), !isBusy(id) else { return }
        if let pending = session.pending, pending.selects || pending.edits, calculations[id] == nil, profile(of: session) != nil {
            calculate(id, Calculation(name: "", selects: pending.selects, edits: pending.edits, isResumed: true))
            await settleCalculation(id)
        }
        await settleSidecars(id)
    }

    /// O app fechou no meio de uma gravação? Antes de gravar ou conferir de
    /// novo, ele vê quais XMP já tinham ficado prontos. Os outros ficam na fila.
    /// - Returns: false = não dá para gravar neste evento agora (ele saiu da
    ///   lista, ou a pasta não está no lugar).
    func recordInterruptedWrite(_ id: UUID) async -> Bool {
        if let check = interruptedChecks[id] { return await check.value }
        guard let session = session(id) else { return false }
        guard session.pending?.writes == true else { return true }
        let check = Task { [weak self] in await self?.readInterruptedWrite(id) ?? false }
        interruptedChecks[id] = check
        let isReady = await check.value
        interruptedChecks[id] = nil
        return isReady
    }

    private func readInterruptedWrite(_ id: UUID) async -> Bool {
        guard await loadPhotos(of: id), let session = session(id), let profile = profile(of: session) else { return false }
        await profileLoads[session.profileID]?.value
        let options = SidecarBatch.Options(presetNames: presetNames(profile.id), creatorTool: place.creatorTool), tools = tools, folder = session.folderURL
        let found = await Disk.run(on: Disk.sidecars) { () -> [String: WrittenSidecar]? in
            guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
            tools.bringSidecars(of: session.photos.map(\.id), in: folder)
            return SidecarBatch.unrecorded(session, profile: profile, options: options)
        }
        noteFolder(of: id, isGone: found == nil)
        guard let found, self.session(id) != nil else { return false }
        if !found.isEmpty { log.write("\(ActivityLog.label(id)): \(found.count) XMP já estavam gravados") }
        update(id) { event in
            event.editPhotos(Set(found.keys)) { photo in
                if let record = found[photo.id] { photo.recordWritten(record) }
            }
        }
        // O resto entra na fila (num evento pausado, ela espera o fim da análise).
        let decided = self.session(id)?.pending?.decided ?? []
        pendingSidecars[id, default: PendingSidecars()].add(nil, decided: decided)
        sidecarRequests[id, default: SidecarRequests()].ask(nil, decided: decided)
        update(id) { event in
            event.pending?.writes = false
            event.pending?.decided = []
        }
        return true
    }

    /// A pasta do evento ainda está lá? Se não, avisa.
    func folderExists(_ session: ImportSession) -> Bool {
        let isThere = FileManager.default.fileExists(atPath: session.folderPath)
        noteFolder(of: session.id, isGone: !isThere)
        if !isThere {
            alert = AppAlert(title: "Pasta do evento não encontrada", message: "A pasta \(session.folderURL.lastPathComponent) foi movida ou apagada, ou está num disco que não está conectado.")
        }
        return isThere
    }

    /// A pasta do evento saiu do lugar (um disco desconectado) ou voltou.
    func noteFolder(of id: UUID, isGone: Bool) {
        guard session(id) != nil, foldersGone.contains(id) != isGone else { return }
        if isGone { foldersGone.insert(id) } else { foldersGone.remove(id) }
    }
}
