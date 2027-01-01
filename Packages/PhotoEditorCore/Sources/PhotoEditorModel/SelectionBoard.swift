import Foundation
import PhotoEditorCore

/// A seleção do evento, parte por parte: o que está na prévia, o que mais há e
/// o que falta.
public struct SelectionBoard: Equatable, Sendable {
    public struct Section: Identifiable, Equatable, Sendable {
        public var part: EventCoverage.Part
        /// As escolhidas que aparecem aqui (cada foto aparece numa parte só).
        public var chosen: [String]
        /// Todas as que servem para esta parte, para acrescentar ou tirar.
        public var all: [String]

        public var id: PhotoCategory { part.category }
    }

    public var kind: EventKind
    public var coverage: EventCoverage
    public var sections: [Section]
    /// O app conseguiu separar bem as pessoas deste evento.
    public var knowsPeople: Bool

    /// Pode levar um ou dois segundos num evento grande: chame fora da tela.
    public init(_ session: ImportSession) {
        let map = session.map, coverage = EventCoverage(session, map: map)
        var chosen: [PhotoCategory: [String]] = [:], all: [PhotoCategory: [String]] = [:]
        for photo in session.photos where photo.analysis != nil && photo.isDecided {
            if photo.verdict == .keep, let category = map.primary(photo.id) { chosen[category, default: []].append(photo.id) }
            for category in map.categories[photo.id] ?? [] { all[category, default: []].append(photo.id) }
        }
        kind = map.kind
        self.coverage = coverage
        knowsPeople = map.people.isReliable
        sections = coverage.parts.map { Section(part: $0, chosen: chosen[$0.category] ?? [], all: all[$0.category] ?? []) }
            // Uma parte vazia só aparece se faz falta.
            .filter { !$0.chosen.isEmpty || $0.part.state != .ok }
    }

    /// O que muda o quadro: quais fotos estão escolhidas.
    public static func revision(of session: ImportSession) -> Int {
        var hasher = Hasher()
        hasher.combine(session.kind)
        for photo in session.photos where photo.isDecided {
            hasher.combine(photo.id)
            hasher.combine(photo.verdict)
        }
        return hasher.finalize()
    }
}

public extension AppModel {
    /// Põe (ou tira) fotos da seleção, sem abrir a revisão. Tirar uma foto boa
    /// daqui é questão de quantidade, e não ensina o app a rejeitar as parecidas.
    func choose(_ isChosen: Bool, _ photoIDs: [String], in id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.choose(isChosen, photoIDs, in: id) }) else { return }
        guard session(id)?.isLoaded == true else { return }
        let wanted: Verdict = isChosen ? .keep : .reject
        let before = change(Set(photoIDs), in: id) { photo in
            guard photo.verdict != wanted else { return }
            let wasGood = photo.decision.map { $0.verdict == .keep || $0.rejectReasons == [.notChosen] } ?? true
            photo.override = wanted
            if !isChosen { photo.highlight = nil }
            photo.reviewedInBulk = wasGood ? true : nil
        }
        guard !before.isEmpty else { return }
        record(UndoStep(name: isChosen ? tr("Adicionar à Seleção") : tr("Tirar da Seleção"), event: id, weight: 1 + before.count / 20, change: .decisions(before.map(PhotoDecision.init))))
    }

    /// Dá para mandar editar as escolhidas agora?
    func canEditChosen(_ id: UUID) -> Bool {
        guard let session = session(id) else { return false }
        return session.toEdit > 0 && session.status == .ready && !isBusy(id) && !session.isConcluded
    }

    /// Edita só as escolhidas que ainda não têm edição. As que já têm ficam como estão.
    func editChosen(_ id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.editChosen(id) }) else { return }
        guard canEditChosen(id), let session = session(id), folderExists(session) else { return }
        Task { [weak self] in await self?.editChosenNow(id) }
    }
}

extension AppModel {
    func editChosenNow(_ id: UUID) async {
        // A última mudança na seleção vale.
        await settleCalculation(id)
        guard await loadPhotos(of: id), canEditChosen(id) else { return }
        update(id) { event in
            event.editsChosen = true
            event.isUnfinished = true
            event.lastActivityAt = Date()
        }
        log.write("\(ActivityLog.label(id)): editar \(session(id)?.toEdit ?? 0) escolhidas")
        startAnalysis(id)
    }
}
