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
        applyCulling(cullingSettings(for: session), to: id, name: tr("Aplicar o Seu Critério"))
    }

    func dismissCriterion(_ id: UUID) { criterionOffers[id] = nil }

    /// Esquece as revisões do perfil e tudo o que foi aprendido com elas (uma
    /// cópia fica guardada em Ajustes).
    func forgetReviews(profileID id: UUID) {
        let store = profileStore, safety = safety
        // Na fila: o que o app ainda estiver aprendendo com elas também é esquecido.
        reviewLessons.add(id) { [weak self] in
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

    /// Guarda no perfil as suas revisões do evento e aprende com elas.
    func learnReviews(of id: UUID) async { await startLearning(reviewsOf: id).value }

    /// As revisões entram na fila agora: quem precisar delas espera (ver `knowledge`).
    /// - Parameter isMoving: confere tudo, mesmo sem nenhuma revisão nova (ver `moveLessons`).
    @discardableResult
    func startLearning(reviewsOf id: UUID, isMoving: Bool = false) -> Task<Void, Never> {
        reviewTimers.removeValue(forKey: id)?.cancel()
        let saved = reviewSaves.add(id) { [weak self] in await self?.saveReviews(of: id, isMoving: isMoving) ?? [] }
        return Task { [weak self] in
            for profileID in await saved.value { await self?.learnFromReviews(profileID: profileID, event: id) }
            guard let self else { return }
            if let profileID = self.session(id)?.profileID { await self.reviewLessons.wait(for: profileID) }
            self.releaseUnused()
        }
    }

    /// O evento trocou de perfil ou de resposta: o que você ensinou nele muda de lugar.
    func moveLessons(of id: UUID) {
        eventLearning[id] = nil
        // Se o app fechar antes, ele termina quando abrir.
        update(id) { $0.reviewsChanged = true }
        startLearning(reviewsOf: id, isMoving: true)
    }

    /// As revisões que ainda não foram para o perfil (o app fechou antes, ou o
    /// perfil estava apagado).
    func learnWaitingReviews() async {
        for id in sessions.filter({ $0.reviewsChanged == true }).map(\.id) {
            guard await loadPhotos(of: id), let session = session(id), profile(session.profileID) != nil else { continue }
            follow(session.scopeOfCorrections, withCorrectionsOf: id, in: session.profileID)
            await learnReviews(of: id)
        }
    }

    /// - Returns: os perfis que têm o que aprender.
    private func saveReviews(of id: UUID, isMoving: Bool) async -> Set<UUID> {
        guard let session = session(id), session.isLoaded, isMoving || session.reviewsChanged == true else { return [] }
        let home = profile(session.profileID)?.id, all = profiles.map(\.id), store = profileStore
        savingReviews.insert(id)
        update(id) { $0.reviewsChanged = false }
        let (moved, failure) = await Disk.run { () -> (Set<UUID>, String?) in
            let moved = store.collectLessons(of: id, to: home, scope: session.scopeOfCorrections, from: all)
            guard let home else { return (moved, nil) }
            let reviews = EventReviews(session, previous: store.loadReviews(of: id, for: home))
            do { try store.saveReviews(reviews, for: home) } catch { return (moved, error.localizedDescription) }
            return (moved, nil)
        }
        savingReviews.remove(id)
        if let failure { log.write("não guardou as revisões: \(failure)") }
        // Com o perfil apagado, elas esperam ele voltar (ou o evento ir para outro).
        update(id) { if home == nil || failure != nil { $0.reviewsChanged = true } }
        for profileID in moved { await examplesChanged(in: profileID) }
        return failure == nil ? moved.union([home].compactMap { $0 }) : moved
    }

    /// Correções mudaram de perfil ou de resposta: se agora são outras que
    /// ensinam este, ele treina de novo.
    func examplesChanged(in profileID: UUID) async {
        let count = exampleCounts[profileID]
        await reloadKnowledge(of: profileID)
        if exampleCounts[profileID] != count { Task { await trainWhenIdle(profileID) } }
    }

    /// Aprende com todas as revisões do perfil: o limite de foco de cada câmera
    /// e como você escolhe. Uma vez de cada vez.
    func learnFromReviews(profileID id: UUID, event: UUID? = nil) async {
        await reviewLessons.add(id) { [weak self] in await self?.learnNow(reviewsOf: id, event: event) }.value
    }

    private func learnNow(reviewsOf id: UUID, event: UUID?) async {
        let store = profileStore
        let (reviews, result) = await Disk.run { () -> ([EventReviews], CullingCalibration.Result?) in
            let reviews = store.loadReviews(for: id)
            let feedback = reviews.teaching(nil).flatMap(\.feedback)
            return (reviews, feedback.isEmpty ? nil : CullingCalibration.compute(feedback))
        }
        guard var profile = profile(id) else { return }
        lessonsLearned[id, default: 0] += 1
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
        if let event, session(event)?.profileID == id { await learnNow(inEvent: event) }
    }

    /// O que o app aprendeu com as suas revisões e vale neste evento.
    func selectionModel(for session: ImportSession) async -> SelectionModel? {
        await learnInEvent(session.id)
        return learningState(for: session)?.model ?? selectionModels[session.profileID]
    }

    /// Revisões que ainda valem só no evento: ele aprende com elas e com as do perfil.
    func learnInEvent(_ id: UUID) async {
        guard let session = session(id), session.learningScope != .profile, eventLearning[id] == nil else { return }
        await reviewSaves.wait(for: id)
        await reviewLessons.add(session.profileID) { [weak self] in
            if self?.eventLearning[id] == nil { await self?.learnNow(inEvent: id) }
        }.value
    }

    private func learnNow(inEvent id: UUID) async {
        guard let session = session(id), session.learningScope != .profile else { return }
        let store = profileStore, profileID = session.profileID
        let outcome = await Task.detached(priority: .utility) { () -> SelectionLearning.Outcome? in
            guard store.loadReviews(of: id, for: profileID) != nil else { return nil }
            return SelectionLearning.train(SelectionLearning.samples(from: store.loadReviews(for: profileID).teaching(id)))
        }.value
        // O evento trocou de perfil ou de resposta enquanto aprendia: outra conta vem aí.
        guard let now = self.session(id), now.learningScope != .profile, now.profileID == profileID else { return }
        eventLearning[id] = SelectionLearningState(outcome: outcome)
    }

    /// - Returns: false = as mesmas revisões de antes (dão sempre o mesmo resultado).
    private func trainSelection(_ id: UUID, with reviews: [EventReviews]) async -> Bool {
        let signature = reviews.signature, store = profileStore
        let known = await Disk.run { store.loadSelection(for: id) }.flatMap { $0.signature == signature ? $0 : nil }
        let training: SelectionTraining
        if let known {
            training = known
        } else {
            selectionLearning[id, default: SelectionLearningState()].training = true
            let outcome = await Task.detached(priority: .utility) { SelectionLearning.train(SelectionLearning.samples(from: reviews)) }.value
            guard profile(id) != nil else { return false }
            training = SelectionTraining(outcome: outcome, signature: signature)
            await Disk.run { try? store.saveSelection(training, for: id) }
        }
        guard profile(id) != nil else { return false }
        lessonsLearned[id, default: 0] += 1
        selectionModels[id] = training.model
        selectionLearning[id] = SelectionLearningState(outcome: training.outcome)
        return known == nil
    }

    /// Conta quantas fotos ainda não revisadas mudariam com o que o app aprendeu.
    func offerCriterion(_ id: UUID) async {
        criterionOffers[id] = nil
        guard let session = session(id), session.isLoaded, session.status == .ready, !isBusy(id), session.summary.toReview > 0, let profile = profile(of: session) else { return }
        let settings = EventProcessor.culling(for: session, profile: profile), learned = await selectionModel(for: session)
        guard settings.enabled, learned != nil || !settings.learnedFocusOffsets.isEmpty else { return }
        let edited = lightroomEdited[id] ?? []
        let offer = await Disk.run {
            let decisions = EventProcessor.select(session.photos.analyses, settings: settings, output: profile.output, learned: learned)
            var offer = CriterionOffer(remaining: 0, toKeep: 0, toReject: 0)
            for photo in session.photos where photo.override == nil && photo.highlight != true {
                guard let decision = decisions[photo.id] else { continue }
                offer.remaining += 1
                // As que você editou no Lightroom não mudam de lado sozinhas.
                guard decision.verdict != photo.verdict, !edited.contains(photo.id) else { continue }
                if decision.verdict == .keep { offer.toKeep += 1 } else { offer.toReject += 1 }
            }
            return offer
        }
        guard offer.changes > 0, self.session(id) != nil, !isBusy(id) else { return }
        criterionOffers[id] = offer
    }
}

extension SelectionLearning.Outcome {
    var model: SelectionModel? {
        if case let .trained(model) = self { return model }
        return nil
    }
}
