import Foundation
import PhotoEditorCore

/// O app aprendeu com as suas revisões: o que mudaria nas fotos que faltam.
public struct CriterionOffer: Equatable, Sendable {
    /// Fotos que você ainda não revisou.
    public var remaining: Int
    /// Rejeitadas que passariam a mantidas.
    public var toKeep: Int
    /// Mantidas que passariam a rejeitadas.
    public var toReject: Int

    public init(remaining: Int, toKeep: Int, toReject: Int) {
        self.remaining = remaining
        self.toKeep = toKeep
        self.toReject = toReject
    }

    public var changes: Int { toKeep + toReject }
}

public extension AppModel {
    /// A revisão foi fechada: guarda e aprende com o que você decidiu, e vê se
    /// o seu critério mudaria alguma das fotos que faltam (só muda se você quiser).
    func reviewClosed(_ id: UUID) {
        Task {
            await learnReviews(of: id)
            await offerCriterion(id)
        }
    }

    /// Aplica às fotos que faltam revisar o que o app aprendeu com você.
    func applyCriterion(to id: UUID) {
        guard let session = session(id) else { return }
        applyCulling(cullingSettings(for: session), to: id, name: "Aplicar o Seu Critério")
    }

    func dismissCriterion(_ id: UUID) { criterionOffers[id] = nil }

    /// Esquece as revisões do perfil e tudo o que foi aprendido com elas (uma
    /// cópia fica guardada em Ajustes).
    func forgetReviews(profileID id: UUID) {
        let store = profileStore, safety = safety
        Task { [weak self] in
            await Disk.run {
                _ = try? safety.backUpProfiles(reason: "antes de esquecer as revisões")
                store.removeAllReviews(for: id)
                store.removeLegacyFeedback(for: id)
                try? store.saveSelection(nil, for: id)
            }
            guard let self else { return }
            if var profile = self.profile(id), !profile.culling.learnedFocusOffsets.isEmpty {
                profile.culling.learnedFocusOffsets = [:]
                self.save(profile)
            }
            for session in self.sessions where session.profileID == id { self.eventLearning[session.id] = nil }
            await self.reloadKnowledge(of: id)
        }
    }

    /// O que o app aprendeu para escolher as fotos deste evento: com as suas
    /// revisões do perfil e, enquanto elas valem só para ele, com as daqui.
    func learningState(for session: ImportSession) -> SelectionLearningState? {
        if session.learningScope != .profile, let own = eventLearning[session.id], own.outcome != nil { return own }
        return selectionLearning[session.profileID]
    }
}

extension AppModel {
    /// Você decidiu alguma foto: aprende depois de uma pausa (enquanto revisa,
    /// nada roda a cada clique).
    func learnLater(_ id: UUID) {
        reviewTimers[id]?.cancel()
        reviewTimers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self else { return }
            self.reviewTimers[id] = nil
            await self.learnReviews(of: id)
        }
    }

    /// Guarda no perfil as suas revisões do evento e aprende com elas, uma vez de cada vez.
    func learnReviews(of id: UUID) async {
        reviewTimers.removeValue(forKey: id)?.cancel()
        let previous = reviewWork[id]
        let work = Task { [weak self] in
            await previous?.value
            await self?.saveReviews(of: id)
        }
        reviewWork[id] = work
        await work.value
        if reviewWork[id] == work { reviewWork[id] = nil }
        releaseUnused()
    }

    private func saveReviews(of id: UUID) async {
        guard let session = session(id), session.isLoaded, session.reviewsChanged == true, profile(session.profileID) != nil else { return }
        let profileID = session.profileID, store = profileStore
        update(id) { $0.reviewsChanged = false }
        let failure = await Disk.run { () -> String? in
            let reviews = EventReviews(session, previous: store.loadReviews(of: id, for: profileID))
            guard !reviews.photos.isEmpty else {
                store.removeReviews(of: id, for: profileID)
                return nil
            }
            do { try store.saveReviews(reviews, for: profileID) } catch { return error.localizedDescription }
            return nil
        }
        if let failure {
            log.write("não guardou as revisões: \(failure)")
            update(id) { $0.reviewsChanged = true }
            return
        }
        await learnFromReviews(profileID: profileID, event: id)
    }

    /// Aprende com todas as revisões do perfil: o limite de foco de cada câmera
    /// e como você escolhe.
    func learnFromReviews(profileID id: UUID, event: UUID? = nil) async {
        let store = profileStore
        let (reviews, result) = await Disk.run { () -> ([EventReviews], CullingCalibration.Result?) in
            let reviews = store.loadReviews(for: id)
            let feedback = reviews.teaching(nil).flatMap(\.feedback)
            return (reviews, feedback.isEmpty ? nil : CullingCalibration.compute(feedback))
        }
        guard var profile = profile(id) else { return }
        reviewResults[id] = result
        let offsets = result?.focusOffsets ?? [:]
        if profile.culling.learnedFocusOffsets != offsets {
            profile.culling.learnedFocusOffsets = offsets
            save(profile)
            flashWorkGlow()
        }
        if await trainSelection(id, with: reviews.teaching(nil)) {
            // Os eventos com critério próprio partem do que o perfil sabe.
            for session in sessions where session.profileID == id { eventLearning[session.id] = nil }
        }
        if let event { await learnInEvent(event) }
    }

    /// O que o app aprendeu com as suas revisões e vale neste evento.
    func selectionModel(for session: ImportSession) async -> SelectionModel? {
        if session.learningScope != .profile, eventLearning[session.id] == nil { await learnInEvent(session.id) }
        return learningState(for: session)?.model ?? selectionModels[session.profileID]
    }

    /// Revisões que ainda valem só no evento: ele aprende com elas e com as do perfil.
    func learnInEvent(_ id: UUID) async {
        guard let session = session(id), session.learningScope != .profile else { return }
        let store = profileStore, profileID = session.profileID
        let outcome = await Task.detached(priority: .utility) { () -> SelectionLearning.Outcome? in
            guard store.loadReviews(of: id, for: profileID) != nil else { return nil }
            return SelectionLearning.train(SelectionLearning.samples(from: store.loadReviews(for: profileID).teaching(id)))
        }.value
        guard self.session(id)?.learningScope != .profile else { return }
        eventLearning[id] = SelectionLearningState(outcome: outcome)
    }

    /// - Returns: false = as mesmas revisões de antes (dão sempre o mesmo resultado).
    private func trainSelection(_ id: UUID, with reviews: [EventReviews]) async -> Bool {
        let signature = reviews.signature, store = profileStore
        guard await Disk.run({ store.loadSelection(for: id)?.signature }) != signature else { return false }
        selectionLearning[id, default: SelectionLearningState()].training = true
        let outcome = await Task.detached(priority: .utility) { SelectionLearning.train(SelectionLearning.samples(from: reviews)) }.value
        guard profile(id) != nil else { return false }
        let training = SelectionTraining(outcome: outcome, signature: signature)
        await Disk.run { try? store.saveSelection(training, for: id) }
        selectionModels[id] = training.model
        selectionLearning[id] = SelectionLearningState(outcome: outcome)
        return true
    }

    /// Conta quantas fotos ainda não revisadas mudariam com o que o app aprendeu.
    func offerCriterion(_ id: UUID) async {
        criterionOffers[id] = nil
        guard let session = session(id), session.isLoaded, session.status == .ready, !isBusy(id), session.summary.toReview > 0, let profile = profile(of: session) else { return }
        let settings = EventProcessor.culling(for: session, profile: profile), learned = await selectionModel(for: session)
        guard settings.enabled, learned != nil || !settings.learnedFocusOffsets.isEmpty else { return }
        let offer = await Disk.run {
            let decisions = EventProcessor.select(session.photos.compactMap(\.analysis), settings: settings, output: profile.output, learned: learned)
            var offer = CriterionOffer(remaining: 0, toKeep: 0, toReject: 0)
            for photo in session.photos where photo.override == nil {
                guard let decision = decisions[photo.id] else { continue }
                offer.remaining += 1
                if decision.verdict != photo.verdict { if decision.verdict == .keep { offer.toKeep += 1 } else { offer.toReject += 1 } }
            }
            return offer
        }
        guard offer.changes > 0, self.session(id) != nil, !isBusy(id) else { return }
        criterionOffers[id] = offer
    }

    /// O evento trocou de perfil: o que você revisou nele vai junto, e também as
    /// correções que valem só para ele.
    func moveReviews(of event: UUID, from old: UUID, to new: UUID) {
        let store = profileStore
        eventLearning[event] = nil
        Task { [weak self] in
            await Disk.run {
                store.moveReviews(of: event, from: old, to: new)
                try? store.moveExamples(of: event, from: old, to: new)
            }
            guard let self else { return }
            for id in [old, new] where self.profile(id) != nil {
                await self.learnFromReviews(profileID: id, event: id == new ? event : nil)
                await self.reloadKnowledge(of: id)
            }
        }
    }
}

extension SelectionLearning.Outcome {
    var model: SelectionModel? {
        if case let .trained(model) = self { return model }
        return nil
    }
}
