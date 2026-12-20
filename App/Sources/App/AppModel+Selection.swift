import Foundation
import PhotoEditorCore

/// Como está o aprendizado da seleção de um perfil.
struct SelectionLearningState: Equatable {
    var outcome: SelectionLearning.Outcome?
    var training = false

    var model: SelectionModel? {
        if case let .trained(model) = outcome { return model }
        return nil
    }
}

extension AppModel {
    // MARK: - Seleção aprendida com as suas revisões

    /// Fotos que você já revisou mudaram: aprende de novo depois de uma pausa
    /// (enquanto você revisa, não treina a cada clique).
    func selectionLabelsChanged(_ profileID: UUID) {
        selectionTraining[profileID]?.cancel()
        selectionTraining[profileID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            self?.trainSelection(profileID)
        }
    }

    /// Aprende com as fotos revisadas de todos os eventos do perfil (em
    /// segundo plano). `thenApplyTo`: evento que recebe o resultado ao terminar.
    func trainSelection(_ profileID: UUID, thenApplyTo sessionID: UUID? = nil) {
        selectionTraining[profileID]?.cancel()
        let ready = sessions.filter { $0.profileID == profileID && $0.status == .ready }
        guard ready.contains(where: { $0.photos.contains { $0.override != nil } }) else {
            selectionLearning[profileID] = SelectionLearningState(outcome: .notEnough(labels: 0, kept: 0, rejected: 0))
            selectionModels[profileID] = nil
            return
        }
        var state = selectionLearning[profileID] ?? SelectionLearningState()
        state.training = true
        selectionLearning[profileID] = state
        selectionTraining[profileID] = Task.detached(priority: .utility) { [weak self] in
            let samples = SelectionLearning.samples(from: ready)
            let outcome = SelectionLearning.train(samples)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                let changed = self.selectionModels[profileID] != outcome.model
                self.selectionModels[profileID] = outcome.model
                self.selectionLearning[profileID] = SelectionLearningState(outcome: outcome)
                self.selectionTraining[profileID] = nil
                if changed, let sessionID { self.applyLearnedSelection(to: sessionID) }
            }
        }
    }

    /// Refaz a seleção do evento com o que foi aprendido (só muda fotos que
    /// você ainda não revisou).
    func applyLearnedSelection(to sessionID: UUID) {
        guard let session = session(sessionID), session.status == .ready, jobs[sessionID]?.isRunning != true else { return }
        let settings = cullingSettings(for: session)
        guard settings.enabled, settings.useLearning, session.photos.contains(where: { $0.override == nil && $0.analysis != nil }) else { return }
        applyCulling(settings, to: sessionID)
    }

    /// A revisão foi fechada: aprende com o que você decidiu e atualiza as
    /// fotos que ainda faltam revisar neste evento.
    func reviewClosed(_ sessionID: UUID) {
        guard let session = session(sessionID) else { return }
        _ = learnFromReviews(profileID: session.profileID)
        trainSelection(session.profileID, thenApplyTo: sessionID)
        flushSidecarWrites()
    }

    /// Fotos do evento que você já revisou.
    func reviewedCount(_ session: ImportSession) -> Int {
        session.photos.reduce(0) { $0 + ($1.override != nil && $1.analysis != nil ? 1 : 0) }
    }

    /// Fotos do evento que ainda faltam revisar.
    func photosLeftToReview(_ session: ImportSession) -> Int {
        session.photos.reduce(0) { $0 + ($1.override == nil && $1.analysis != nil ? 1 : 0) }
    }

    /// Abre a revisão do evento (numa janela própria).
    func requestReview(_ sessionID: UUID, scope: ReviewScope, startID: String? = nil) {
        reviewRequests[sessionID] = ReviewRequest(scope: scope, startID: startID)
    }

    /// Marca como revisadas (do jeito que estão) as fotos que ainda faltam.
    func markAllReviewed(_ sessionID: UUID) {
        guard let session = session(sessionID) else { return }
        let ids = session.photos.filter { $0.override == nil && $0.analysis != nil }.map(\.id)
        guard !ids.isEmpty else { return }
        // Cada foto fica com a decisão que tem agora.
        let keep = ids.filter { id in session.photos.first(where: { $0.id == id })?.verdict == .keep }
        let reject = Set(ids).subtracting(keep)
        if !keep.isEmpty { setVerdict(.keep, for: keep, in: sessionID) }
        if !reject.isEmpty { setVerdict(.reject, for: Array(reject), in: sessionID) }
    }
}

extension SelectionLearning.Outcome {
    var model: SelectionModel? {
        if case let .trained(model) = self { return model }
        return nil
    }
}
