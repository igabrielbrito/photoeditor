import Foundation
import PhotoEditorCore

public extension AppModel {
    // MARK: - Manter e rejeitar

    /// Mantém ou rejeita fotos (nil = volta à decisão do app) e atualiza os XMP
    /// logo depois. Foto que você decidiu fica travada: mudar a seleção ou
    /// analisar de novo não muda mais a decisão, mesmo quando ela é igual à do app.
    func setVerdict(_ verdict: Verdict?, for photoIDs: [String], in id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.setVerdict(verdict, for: photoIDs, in: id) }) else { return }
        guard session(id)?.isLoaded == true else { return }
        let before = change(Set(photoIDs), in: id) { photo in
            photo.override = verdict
            photo.reviewedInBulk = nil
            // De volta ao app, ele também escolhe se é destaque.
            if verdict == nil { photo.highlight = nil }
        }
        guard !before.isEmpty else { return }
        let photos = before.count == 1 ? tr("Foto") : tr("\(Format.number(before.count)) Fotos")
        let name: String
        switch verdict {
        case .keep: name = tr("Manter \(photos)")
        case .reject: name = tr("Rejeitar \(photos)")
        case nil: name = tr("Voltar à Decisão do App")
        }
        record(UndoStep(name: name, event: id, weight: 1 + before.count / 20, change: .decisions(before.map(PhotoDecision.init))))
    }

    /// Na revisão, você concordou com a decisão do app: ela fica como sua.
    func confirmVerdict(of photoID: String, in id: UUID) {
        guard let photo = session(id)?.photos.first(where: { $0.id == photoID }) else { return }
        setVerdict(photo.verdict, for: [photoID], in: id)
    }

    /// Tira da fila de revisão as fotos que faltam, do jeito que estão. Elas
    /// não ensinam a seleção: a resposta foi do app, não sua.
    func markAllReviewed(_ id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.markAllReviewed(id) }) else { return }
        guard session(id)?.isLoaded == true, let before = update(id, { $0.markRestReviewed() }), !before.isEmpty else { return }
        update(id) { $0.lastActivityAt = Date() }
        record(UndoStep(name: tr("Marcar \(Format.number(before.count)) como Revisadas"), event: id, weight: 1 + before.count / 20, change: .decisions(before.map(PhotoDecision.init))))
    }

    /// Troca a pré-edição de uma foto por outra versão (P&B, colorida, outro
    /// preset). A escolha vale também quando o evento for refeito.
    func useAlternative(_ alternativeID: String, for photoID: String, in id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.useAlternative(alternativeID, for: photoID, in: id) }) else { return }
        guard session(id)?.isLoaded == true else { return }
        let before = changeVersion(of: [photoID], in: id, { $0.useAlternative(alternativeID) }) { [weak self] report in
            guard report.protected > 0 else { return }
            self?.alert = AppAlert(
                title: tr("A foto não mudou no Lightroom"),
                message: tr("\(photoID) já tem uma edição sua no Lightroom, então o app não mexeu nela. A versão escolhida fica guardada aqui.")
            )
        }
        guard !before.isEmpty else { return }
        record(UndoStep(name: tr("Trocar Versão"), event: id, change: .versions(before.map(PhotoVersion.init))))
    }

    // MARK: - Revisão

    /// Abre a revisão do evento (numa janela própria).
    func requestReview(_ id: UUID, scope: ReviewScope, startID: String? = nil) {
        reviewRequests[id] = ReviewRequest(scope: scope, startID: startID)
    }

    /// Abre a foto grande a partir da grade: com as fotos escolhidas, se forem
    /// várias, ou com as que o filtro mostra.
    func requestReview(_ id: UUID, filter: EventFilter, visible: [String], selection: GridSelection) {
        let chosen = selection.ordered(in: visible)
        if chosen.count > 1 {
            reviewRequests[id] = ReviewRequest(scope: .chosen, chosen: chosen, startID: chosen.first)
        } else if let scope = filter.scope {
            reviewRequests[id] = ReviewRequest(scope: scope, startID: selection.current)
        } else {
            reviewRequests[id] = ReviewRequest(scope: .chosen, chosen: visible, startID: selection.current)
        }
    }

    /// As fotos de uma revisão, na ordem do evento. Enquanto outro cartão é
    /// analisado, as fotos dele esperam: elas entram no fim, já escolhidas.
    func reviewQueue(_ scope: ReviewScope, of id: UUID) -> [String] {
        let isBusy = isBusy(id)
        return (session(id)?.photos ?? []).filter { scope.matches($0) && ($0.isDecided || !isBusy) }.map(\.id)
    }
}

extension AppModel {
    /// Muda a decisão de fotos do evento, grava os XMP e ensina o app depois de
    /// uma pausa. Devolve as que mudaram, como eram.
    func change(_ ids: Set<String>, in id: UUID, _ change: (inout SessionPhoto) -> Void) -> [SessionPhoto] {
        let before = update(id) { session -> [SessionPhoto] in
            let before = session.editPhotos(ids, change)
            if !before.isEmpty {
                session.reviewsChanged = true
                session.lastActivityAt = Date()
            }
            return before
        } ?? []
        guard !before.isEmpty else { return [] }
        let changed = Set(before.map(\.id))
        // Decidir e passar para a próxima é instantâneo: o disco vem depois.
        queueSidecars(id, ids: changed, decided: changed, delay: .milliseconds(400))
        learnLater(id)
        return before
    }

    /// Muda a versão da edição de fotos do evento e grava os XMP. Devolve as que mudaram, como eram.
    func changeVersion(of ids: Set<String>, in id: UUID, _ change: (inout SessionPhoto) -> Void, completion: (@MainActor (SidecarBatch.Report) -> Void)? = nil) -> [SessionPhoto] {
        let before = update(id) { $0.editPhotos(ids, change) } ?? []
        guard !before.isEmpty else { return [] }
        update(id) { $0.lastActivityAt = Date() }
        queueSidecars(id, ids: Set(before.map(\.id)), delay: .milliseconds(300), completion: completion)
        return before
    }
}
