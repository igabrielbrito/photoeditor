import Foundation
import PhotoEditorCore

public extension AppModel {
    /// Dá para criar um perfil a partir deste evento agora?
    func canCreateProfile(from id: UUID) -> Bool {
        guard let session = session(id), profile(session.profileID) != nil else { return false }
        return session.status == .ready && !isBusy(id) && !session.isConcluded && learning == nil
    }

    /// O nome que o app sugere para o perfil novo.
    func suggestedProfileName(from id: UUID) -> String {
        let name = session(id)?.eventName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? tr("Novo Perfil") : name
    }

    /// Cria um perfil que já sabe o que o perfil deste evento sabe e aprende
    /// também com o que você editou aqui. O evento passa a usar o novo; o de
    /// antes continua como estava, sem nada deste evento.
    func createProfile(named name: String, from id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.createProfile(named: name, from: id) }) else { return }
        Task { [weak self] in await self?.createProfileNow(named: name, from: id) }
    }
}

extension AppModel {
    @discardableResult
    func createProfileNow(named name: String, from id: UUID) async -> Profile? {
        await settleCalculation(id)
        guard canCreateProfile(from: id), await loadPhotos(of: id), let old = session(id).flatMap({ profile($0.profileID) }) else { return nil }
        // O que você editou no Lightroom e o app ainda não leu também vai.
        learning = LearningState(profileID: old.id, completed: 0, total: 0)
        await learnNow(fromSession: id, profileID: old.id, quietly: true)
        await reviewSaves.wait(for: id)
        guard let session = session(id), session.profileID == old.id, !isBusy(id) else { return nil }

        var new = old
        new.id = UUID()
        new.createdAt = Date()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        new.name = trimmed.isEmpty ? suggestedProfileName(from: id) : trimmed
        // Os ajustes que este evento tem de diferente passam a ser os do perfil novo.
        EditingDefaults(session, profile: old).apply(to: &new.editing)
        new.editing.enabled = session.editingEnabled ?? old.editing.enabled
        if var rules = session.cullingOverride {
            rules.enabled = old.culling.enabled
            rules.learnedFocusOffsets = old.culling.learnedFocusOffsets
            new.culling = rules
        }
        let store = profileStore, source = old.id, target = new.id
        // O perfil só aparece quando tudo o que ele sabe já está no disco.
        let failure = await Disk.run { [new] () -> String? in
            do {
                try store.save(new)
                try store.copyKnowledge(from: source, to: target, without: id)
                return nil
            } catch { return error.localizedDescription }
        }
        if let failure {
            log.write("não criou o perfil a partir do evento: \(failure)")
            alert = AppAlert(title: tr("Não foi possível criar o perfil"), message: failure)
            return nil
        }
        save(new)
        await reloadKnowledge(of: target)

        // As edições e as escolhas deste evento vão para o perfil novo, e já valem nele.
        update(id) { event in
            event.cullingOverride = nil
            event.learningScope = .profile
            event.correctionsScope = nil
        }
        var choice = editChoice(for: session)
        choice.profileID = target
        applyEditing(choice, to: id)
        await settleCalculation(id)
        await reviewSaves.wait(for: id)
        // Voltar para o perfil de antes é em Ajustar Edição: um ⌘Z levaria para
        // ele o que você ensinou aqui.
        history.forget(event: id) { $0.isCalculated }
        lessons.removeAll { $0.id == id }
        log.write("\(ActivityLog.label(id)): perfil novo criado a partir do evento")
        flashWorkGlow()
        alert = AppAlert(
            title: tr("Perfil “\(new.name)” criado"),
            message: tr("Ele começa com tudo o que o \(old.name) sabe e com o que você editou neste evento. As fotos novas daqui já usam ele, e o \(old.name) continua como estava.")
        )
        return profile(target)
    }
}
