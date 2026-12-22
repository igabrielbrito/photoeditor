import Foundation
import PhotoEditorCore

/// O que um passo do ⌘Z traz de volta.
public enum UndoChange: Sendable {
    /// Decisões suas (manter, rejeitar, marcar como revisada).
    case decisions([PhotoDecision])
    /// A versão da edição que você escolheu em cada foto.
    case versions([PhotoVersion])
    /// Ajustes do evento, com a seleção e a edição que as fotos tinham.
    case event(EventVersion)
    /// Traz de volta um evento tirado da lista (a pasta dele está guardada aqui).
    case bringBack(UUID, from: URL)
    /// Tira o evento da lista de novo.
    case remove(UUID)
    /// Traz de volta um perfil apagado.
    case restoreProfile(UUID, from: URL)
    /// Apaga o perfil de novo.
    case deleteProfile(UUID)
    /// O que o evento passou a ensinar ao perfil (ou deixou de ensinar).
    case lesson(LessonAnswer)

    /// Guarda o que o app calculou (que uma análise nova deixa para trás).
    var isCalculated: Bool {
        if case .event = self { return true }
        return false
    }
}

public typealias UndoStep = UndoHistory<UndoChange>.Step

/// O que acabou de ser desfeito ou refeito (a revisão volta para a foto).
public struct UndoneStep: Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var event: UUID?
    public var photoIDs: [String]
}

public extension AppModel {
    /// Desfaz a última ação (⌘Z). Vários seguidos acontecem um de cada vez.
    func undo() { enqueueUndo { await $0.undoNow() } }

    /// Refaz o que foi desfeito (⇧⌘Z).
    func redo() { enqueueUndo { await $0.redoNow() } }

    /// Desfaz e espera terminar. Devolve o que foi desfeito.
    @discardableResult
    func undoNow() async -> UndoneStep? {
        // Um ajuste que ainda está sendo calculado: basta parar.
        if let (id, calculation) = unfinishedAdjustment {
            cancelCalculation(of: id)
            let step = UndoneStep(name: calculation.name, event: id, photoIDs: [])
            lastUndone = step
            return step
        }
        return await move(from: \.next) { $0.undid($1, inverse: $2) }
    }

    @discardableResult
    func redoNow() async -> UndoneStep? {
        await move(from: \.nextRedo) { $0.redid($1, inverse: $2) }
    }
}

extension AppModel {
    func historyChanged() {
        let running = unfinishedAdjustment
        let undo = running?.calculation.name ?? history.undoName, event = running?.event ?? history.next?.event
        if undoName != undo { undoName = undo }
        if redoName != history.redoName { redoName = history.redoName }
        if nextUndoEvent != event { nextUndoEvent = event }
    }

    func record(_ step: UndoStep) {
        history.record(step) { previous, new in
            guard case let .event(old) = previous, case let .event(newer) = new else { return nil }
            let merged = old.merged(with: newer)
            return (.event(merged), weight: max(1, merged.photos.count))
        }
    }

    private func enqueueUndo(_ work: @escaping @MainActor (AppModel) async -> Void) {
        let previous = undoWork
        undoWork = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await work(self)
        }
    }

    private func move(from next: KeyPath<UndoHistory<UndoChange>, UndoStep?>, _ commit: (inout UndoHistory<UndoChange>, UndoStep, UndoChange?) -> Void) async -> UndoneStep? {
        guard let step = history[keyPath: next] else {
            mac.beep()
            return nil
        }
        if let id = step.event, session(id) != nil {
            await loadPhotos(of: id)
            // A análise está usando o evento: os ajustes esperam ela terminar.
            if step.change.isCalculated, isBusy(id) {
                mac.beep()
                return nil
            }
        }
        // Enquanto esperava a vez, você fez outra coisa: esse passo não é mais o
        // próximo, e continua na história.
        var isNext = history[keyPath: next]?.id == step.id
        var applied: (inverse: UndoChange, photos: [String])?
        if case let .event(version) = step.change, let id = step.event {
            // Uma gravação no meio para antes: o que falta dela já não vale.
            await changingEdits(of: id) {
                let edited = await editsStaying(with: version, in: id)
                // Conferir é a última coisa antes de mudar o evento. Um ajuste
                // que você começou enquanto isso também vale mais que este passo.
                isNext = history[keyPath: next]?.id == step.id && calculations[id]?.isResumed ?? true
                if isNext { applied = await apply(version, to: id, keeping: edited) }
            }
        } else if isNext {
            applied = await apply(step)
        }
        guard isNext else { return nil }
        commit(&history, step, applied?.inverse)
        guard let applied else {
            mac.beep()
            return nil
        }
        let undone = UndoneStep(name: step.name, event: step.event, photoIDs: applied.photos)
        lastUndone = undone
        return undone
    }

    /// Aplica um passo. Devolve o contrário dele e as fotos que mudaram (nil = não dá mais).
    /// O que pode ficar para depois não segura a volta: enquanto isso você faz
    /// outra coisa, e ela entraria na história antes deste passo.
    private func apply(_ step: UndoStep) async -> (inverse: UndoChange, photos: [String])? {
        switch step.change {
        case let .decisions(old):
            guard let id = step.event, session(id)?.isLoaded == true else { return nil }
            let versions = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let before = change(Set(versions.keys), in: id) { photo in versions[photo.id]?.apply(to: &photo) }
            return (.decisions(before.map(PhotoDecision.init)), old.map(\.id))
        case let .versions(old):
            guard let id = step.event, session(id)?.isLoaded == true else { return nil }
            let versions = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let before = changeVersion(of: Set(versions.keys), in: id) { photo in versions[photo.id]?.apply(to: &photo) }
            return (.versions(before.map(PhotoVersion.init)), old.map(\.id))
        case .event:
            return nil // Ver `move`.
        case let .bringBack(id, folder):
            guard await bringBackEvent(id, from: folder) else { return nil }
            return (.remove(id), [])
        case let .remove(id):
            guard let folder = await takeEventOut(id) else { return nil }
            return (.bringBack(id, from: folder), [])
        case let .restoreProfile(id, folder):
            guard await bringBackProfile(id, from: folder) else { return nil }
            return (.deleteProfile(id), [])
        case let .deleteProfile(id):
            guard let folder = await takeProfileOut(id) else { return nil }
            return (.restoreProfile(id, from: folder), [])
        case let .lesson(answer):
            guard let id = step.event, let work = apply(answer, to: id) else { return nil }
            Task {
                await work.value
                // Sem resposta de novo: a pergunta volta para o Início.
                await findLessons()
            }
            return (.lesson(answer.reversed), [])
        }
    }

    /// As fotos que você editou no Lightroom depois deste passo não mudam de lado
    /// com ele (a não ser que ele troque a edição delas).
    private func editsStaying(with version: EventVersion, in id: UUID) async -> Set<String> {
        guard let session = session(id), session.isLoaded else { return [] }
        let edited = await editedChangingSides(in: session, with: version.photos)
        if case let .replace(ids)? = version.edits { return edited.subtracting(ids) }
        return edited
    }

    /// O evento volta a ter os ajustes, a seleção e a edição de antes, e os XMP também.
    private func apply(_ version: EventVersion, to id: UUID, keeping edited: Set<String>) async -> (inverse: UndoChange, photos: [String])? {
        guard let session = session(id), session.isLoaded, var inverse = update(id, { $0.apply(version, keeping: edited) }) else { return nil }
        update(id) { $0.lastActivityAt = Date() }
        // O que o app estava terminando sozinho recomeça, com as escolhas que voltaram.
        if let running = calculations[id] {
            var again = Calculation(name: running.name, selects: false, edits: false, isResumed: true)
            again.join(running)
            calculate(id, again)
        }
        if version.choices.profileID != session.profileID { moveLessons(of: id) }
        switch version.edits {
        case let .restore(ids, folder):
            // Os arquivos que você tinha editado no Lightroom voltam como eram,
            // e os que ainda esperavam a troca já não vão ser trocados.
            let event = session.folderURL, photos = session.photos.filter { ids.contains($0.id) }
            let waiting = pendingSidecars[id]?.replacement.map { $0.ids ?? Set(photos.map(\.id)) } ?? []
            pendingSidecars[id]?.replacement = nil
            sidecarRequests[id, default: SidecarRequests()].ask(nil)
            let restored = await Disk.run(on: Disk.sidecars) { SidecarBatch.restoreEdits(of: photos, in: event, from: folder) }
            update(id) { $0.restoreSidecarRecords(of: restored, from: version.photos) }
            inverse.edits = .replace(restored.union(waiting))
            queueSidecars(id, ids: nil, delay: .zero) { [weak self] _ in self?.checkLightroomEdits(id) }
        case let .replace(ids):
            let backup = newEditBackup(for: id)
            inverse.edits = .restore(ids, from: backup)
            // O que o app sabia sobre os XMP que vai trocar, para desfazer de novo.
            let known = Set(inverse.photos.map(\.id))
            inverse.photos += session.photos.filter { ids.contains($0.id) && !known.contains($0.id) }
            queueSidecars(id, ids: ids, backup: backup, delay: .zero) { [weak self] _ in
                self?.queueSidecars(id, ids: nil, delay: .zero)
            }
        case nil:
            queueSidecars(id, ids: nil, delay: .milliseconds(300))
        }
        flashWorkGlow()
        return (.event(inverse), version.photos.map(\.id))
    }
}
