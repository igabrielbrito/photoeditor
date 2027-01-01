import Foundation
import PhotoEditorCore

/// O próximo passo de um evento. A tela dele põe só um botão em destaque.
public enum EventStep: Equatable, Sendable {
    /// Quantas faltam.
    case review(Int)
    /// Escolhidas que ainda não foram editadas.
    case edit(Int)
    case lightroom
    case conclude
    /// Concluído: nada a fazer.
    case done
}

public extension ImportSession {
    /// Revisar, abrir no Lightroom e concluir, nesta ordem (nil = ainda não há o que fazer).
    var nextStep: EventStep? {
        if isConcluded { return .done }
        if toEdit > 0 { return status == .ready || status == .analyzing ? .edit(toEdit) : nil }
        // Quem escolhe primeiro já olhou as fotos: a revisão uma a uma fica à mão, sem cobrar.
        if choosesFirst != true, summary.toReview > 0 { return .review(summary.toReview) }
        guard summary.decided > 0, status == .ready else { return nil }
        // Depois de abrir no Lightroom com tudo o que você decidiu.
        guard let opened = openedInLightroomAt, opened >= sidecarsUpdatedAt ?? .distantPast else { return .lightroom }
        return .conclude
    }
}

public extension AppModel {
    // MARK: - Evento concluído

    /// Faz uma mudança no evento agora ou, se ele foi concluído, depois de você
    /// confirmar que quer voltar a editar.
    func edit(_ id: UUID, _ action: @escaping @MainActor () -> Void) {
        if canEdit(id, orThen: action) { action() }
    }

    /// Dá para concluir agora? (Nada em andamento, e tudo já escolhido.)
    func canConclude(_ id: UUID) -> Bool {
        guard let session = session(id) else { return false }
        return session.status == .ready && !isBusy(id) && !session.isConcluded && !concluding.contains(id)
    }

    /// Conclui o evento, depois de passar para o perfil o que você ensinou nele.
    /// - Parameter lesson: nil = só conclui (o app pergunta do perfil alguns dias depois).
    @discardableResult
    func conclude(_ id: UUID, teaching lesson: EventLesson?) async -> Bool {
        guard canConclude(id) else { return false }
        if let lesson { await answerNow(lesson, using: Set(lesson.parts)) }
        return await conclude(id)
    }

    /// Conclui o evento: guarda uma versão dele como está e fecha para mudanças.
    @discardableResult
    func conclude(_ id: UUID) async -> Bool {
        guard canConclude(id), await loadPhotos(of: id) else { return false }
        concluding.insert(id)
        defer { concluding.remove(id) }
        await settleCalculation(id)
        // As últimas estrelas que você deu no Lightroom fazem parte do evento.
        if !place.isDemo { await checkLightroom(id) }
        guard !isBusy(id), let session = session(id), session.isLoaded, session.status == .ready, !session.isConcluded else { return false }

        // Fecha já: o que você fizer enquanto grava não fica de fora sem avisar.
        let version = EventConclusion.Version(of: session.summary), before = session.conclusion
        var conclusion = before ?? EventConclusion()
        let old = conclusion.add(version)
        update(id) { $0.conclusion = conclusion }
        criterionOffers[id] = nil

        let store = sessionStore
        let failure = await Disk.run(on: Disk.sessions) { () -> String? in
            do { try store.saveVersion(version.id, of: session) } catch { return error.localizedDescription }
            for version in old { store.deleteVersion(version.id, of: id) }
            return nil
        }
        if let failure {
            update(id) { $0.conclusion = before }
            log.write("\(ActivityLog.label(id)): não concluiu: \(failure)")
            alert = AppAlert(title: tr("O evento não foi concluído"), message: tr("Não deu para guardar a versão dele. \(failure)"))
            return false
        }
        log.write("\(ActivityLog.label(id)): concluído (\(version.kept) mantidas de \(version.photos))")
        flashWorkGlow()
        return true
    }

    /// Volta a editar um evento concluído. A versão concluída continua guardada.
    func reopen(_ id: UUID) {
        guard session(id)?.isConcluded == true else { return }
        update(id) { $0.conclusion?.reopen() }
        log.write("\(ActivityLog.label(id)): voltou a ser editado")
        // O que você mudou no Lightroom enquanto ele estava fechado.
        checkLightroomEdits(id)
    }

    /// Deixa o evento igual a uma versão concluída, e fecha. Dá para desfazer.
    @discardableResult
    func returnToVersion(_ versionID: UUID, of id: UUID) async -> Bool {
        guard !isBusy(id), await loadPhotos(of: id) else { return false }
        await settleCalculation(id)
        let store = sessionStore
        guard var version = await Disk.run({ store.loadVersion(versionID, of: id) }) else {
            alert = AppAlert(title: tr("Não deu para abrir esta versão"), message: tr("O arquivo dela não está mais no Mac, ou está com defeito. O evento continua como estava."))
            return false
        }
        guard !isBusy(id), session(id)?.isLoaded == true, var conclusion = session(id)?.conclusion, conclusion.version(versionID) != nil else { return false }
        conclusion.close(at: versionID)
        version.conclusion = conclusion.state
        var inverse: EventVersion?
        await changingEdits(of: id) { inverse = await apply(version, to: id, keeping: []) }
        guard let inverse else { return false }
        record(UndoStep(name: tr("Voltar à Versão Concluída"), event: id, weight: max(1, inverse.photos.count), change: .event(inverse)))
        criterionOffers[id] = nil
        log.write("\(ActivityLog.label(id)): voltou a uma versão concluída (\(inverse.photos.count) fotos mudaram)")
        return true
    }
}

extension AppModel {
    /// false = o evento foi concluído: o app pergunta, e faz isto se você quiser editar.
    /// - Parameter reopens: false = a própria ação já abre o evento de novo.
    func canEdit(_ id: UUID, reopens: Bool = true, orThen action: @escaping @MainActor () -> Void) -> Bool {
        guard let session = session(id), session.isConcluded, let version = session.conclusion?.current else { return true }
        // Uma pergunta só, por mais que você aperte.
        guard !isAskingToEdit(id) else { return false }
        var question = AppAlert(
            title: tr("Deseja editar este evento?"),
            message: tr("Ele foi concluído \(Format.moment(version.date)). A versão concluída continua guardada, e dá para voltar a ela quando quiser."),
            buttons: [
                AppAlert.Button(tr("Editar"), role: .main) { [weak self] in
                    if reopens { self?.reopen(id) }
                    action()
                },
                AppAlert.Button(tr("Cancelar"), role: .cancel)
            ],
            // A pergunta aparece onde você está.
            review: frontReview == id ? id : nil
        )
        question.editing = id
        alert = question
        return false
    }
}
