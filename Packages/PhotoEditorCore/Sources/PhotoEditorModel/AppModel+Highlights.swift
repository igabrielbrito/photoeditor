import Foundation
import PhotoEditorCore

public extension AppModel {
    // MARK: - Destaques e prévia

    /// Quantas fotos a prévia sugere num evento deste tamanho.
    static func suggestedPicks(kept: Int, kind: EventKind = .service) -> Int {
        // Numa conferência ou num casamento, a entrega é maior.
        let isLarge = kind.previewSize == .large
        let wanted = max(12, Double(kept) * (isLarge ? 0.08 : 0.03))
        return min(kept, min(isLarge ? 200 : 60, Int((wanted / 6).rounded(.up)) * 6))
    }

    /// Escolhe as melhores fotos, espalhadas pelos momentos do evento (não muda nada).
    func choosePicks(_ count: Int, in id: UUID, keeping fixed: [String] = [], without removed: Set<String> = []) async -> EventPicks {
        guard await loadPhotos(of: id), let session = session(id) else { return EventPicks() }
        return await Task.detached(priority: .userInitiated) {
            // Primeiro, um pouco de cada parte do evento; depois, as melhores.
            let varied = session.kind == nil ? [] : session.essentials(max(0, count - fixed.count) / 2, without: removed.union(fixed))
            return EventPicks.choose(count, from: session.photos, keeping: fixed + varied, without: removed)
        }.value
    }

    /// Estas passam a ser os destaques do evento, e as outras mantidas deixam de
    /// ser. No Lightroom, elas ficam com as estrelas de destaque.
    func setHighlights(_ photoIDs: [String], in id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.setHighlights(photoIDs, in: id) }) else { return }
        guard let session = session(id), session.isLoaded else { return }
        let chosen = Set(photoIDs)
        let changing = Set(session.photos.filter { $0.isHighlight != chosen.contains($0.id) }.map(\.id))
        let before = changeHighlights(changing, in: id) { $0.highlight = chosen.contains($0.id) }
        guard !before.isEmpty else { return }
        record(UndoStep(name: tr("Marcar Destaques"), event: id, weight: 1 + before.count / 20, change: .highlights(before.map(PhotoHighlight.init))))
    }

    /// Marca (ou tira) o destaque de algumas fotos.
    func setHighlight(_ isHighlight: Bool, for photoIDs: [String], in id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.setHighlight(isHighlight, for: photoIDs, in: id) }) else { return }
        guard let session = session(id), session.isLoaded else { return }
        let ids = Set(photoIDs), changing = Set(session.photos.filter { ids.contains($0.id) && $0.verdict == .keep && $0.isHighlight != isHighlight }.map(\.id))
        let before = changeHighlights(changing, in: id) { $0.highlight = isHighlight }
        guard !before.isEmpty else { return }
        record(UndoStep(name: isHighlight ? tr("Marcar Destaque") : tr("Tirar Destaque"), event: id, weight: 1 + before.count / 20, change: .highlights(before.map(PhotoHighlight.init))))
    }
}

extension AppModel {
    /// Muda os destaques e grava as estrelas nos XMP. Devolve as que mudaram, como eram.
    func changeHighlights(_ ids: Set<String>, in id: UUID, _ change: (inout SessionPhoto) -> Void) -> [SessionPhoto] {
        let before = update(id) { $0.editPhotos(ids, change) } ?? []
        guard !before.isEmpty, let session = session(id) else { return [] }
        update(id) { $0.lastActivityAt = Date() }
        let changed = Set(before.map(\.id))
        // Numa foto editada no Lightroom vão só as estrelas; e as estrelas que
        // você mesmo deu lá continuam.
        let stars = Set(session.photos.filter { changed.contains($0.id) && $0.written?.hasYourStars != true }.map(\.id))
        queueSidecars(id, ids: changed, decided: stars, delay: .milliseconds(400))
        return before
    }
}
