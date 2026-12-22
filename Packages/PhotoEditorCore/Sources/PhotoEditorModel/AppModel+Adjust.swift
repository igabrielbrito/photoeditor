import Foundation
import PhotoEditorCore

/// O que dá para trocar na pré-edição de um evento depois da análise.
public struct EditChoice: Equatable, Sendable {
    public var profileID: UUID
    public var editingEnabled: Bool
    public var styleOverride: UUID?
    public var intensity: StyleIntensity
    public var cropping: CroppingMode
    public var allowMonochrome: Bool

    public init(profileID: UUID, editingEnabled: Bool = true, styleOverride: UUID? = nil, intensity: StyleIntensity = .full, cropping: CroppingMode = .off, allowMonochrome: Bool = true) {
        self.profileID = profileID
        self.editingEnabled = editingEnabled
        self.styleOverride = styleOverride
        self.intensity = intensity
        self.cropping = cropping
        self.allowMonochrome = allowMonochrome
    }
}

/// Um ajuste do evento sendo calculado.
struct Calculation {
    let id = UUID()
    /// Para o ⌘Z ("Ajustar Edição").
    var name: String
    /// Cliques seguidos no mesmo painel são um passo só.
    var group: UUID?
    /// Refaz também a pré-edição (false = só a seleção, que é mais rápido).
    var edits: Bool
    /// Troca também as fotos editadas no Lightroom, guardando os arquivos aqui.
    var backup: URL?
    var startedAt = Date()
    var completions: [@MainActor (SidecarBatch.Report) -> Void] = []
}

public extension AppModel {
    // MARK: - Refazer

    /// Refaz a seleção e a pré-edição com o perfil de agora. As suas decisões
    /// ficam, e as fotos editadas no Lightroom só mudam se você pedir.
    func reprocess(_ id: UUID, replacingEdits: Bool = false) {
        replan(id, name: "Refazer Evento", replacingEdits: replacingEdits) { [weak self] report in
            guard report.protected > 0, !replacingEdits else { return }
            self?.alert = AppAlert(
                title: "Evento atualizado",
                message: "\(Format.photos(report.protected)) com edição sua no Lightroom \(report.protected == 1 ? "ficou como estava" : "ficaram como estavam"). O resto foi atualizado."
            )
        }
    }

    // MARK: - Ajustar a edição

    func editChoice(for session: ImportSession) -> EditChoice {
        let profile = profile(session.profileID) ?? session.profileSnapshot
        return EditChoice(
            profileID: session.profileID,
            editingEnabled: session.editingEnabled ?? profile?.editing.enabled ?? true,
            styleOverride: session.styleOverride,
            intensity: session.intensity ?? .full,
            cropping: session.cropping ?? profile?.editing.cropping ?? .off,
            allowMonochrome: session.allowMonochrome ?? true
        )
    }

    /// Troca o perfil, o estilo, a intensidade ou o recorte do evento e refaz a
    /// pré-edição. Nada disso muda o perfil (nem o que ele aprende).
    func applyEditing(_ choice: EditChoice, to id: UUID, replacingEdits: Bool = false, group: UUID? = nil) {
        guard canAdjust(id), let session = session(id), let newProfile = profile(choice.profileID) else { return }
        remember(id)
        let oldProfile = profile(session.profileID) ?? session.profileSnapshot
        update(id) { event in
            if event.profileID != choice.profileID {
                // Trocar o perfil muda a edição; a seleção do evento continua a mesma.
                if let oldProfile {
                    event.cullingEnabled = event.cullingEnabled ?? oldProfile.culling.enabled
                    if event.cullingOverride == nil, !Self.sameRules(oldProfile.culling, newProfile.culling) { event.cullingOverride = oldProfile.culling }
                }
                event.profileID = choice.profileID
            }
            event.styleOverride = choice.styleOverride.flatMap { id in newProfile.styleBook.styles.contains { $0.id == id } ? id : nil }
            event.intensity = choice.intensity == .full ? nil : choice.intensity
            event.cropping = choice.cropping == newProfile.editing.cropping ? nil : choice.cropping
            event.allowMonochrome = choice.allowMonochrome ? nil : false
            event.editingEnabled = choice.editingEnabled == newProfile.editing.enabled && event.editingEnabled == nil ? nil : choice.editingEnabled
        }
        if session.profileID != choice.profileID { moveReviews(of: id, from: session.profileID, to: choice.profileID) }
        replan(id, name: "Ajustar Edição", group: group, replacingEdits: replacingEdits)
    }

    // MARK: - Ajustar a seleção

    /// Seleção em uso no evento (a ajustada, senão a do perfil).
    func cullingSettings(for session: ImportSession) -> CullingSettings {
        EventProcessor.culling(for: session, profile: profile(session.profileID) ?? session.profileSnapshot)
    }

    /// Refaz só a seleção do evento com outras configurações (usa a análise
    /// guardada, então é rápido). Suas decisões não mudam.
    func applyCulling(_ settings: CullingSettings, to id: UUID, name: String = "Ajustar Seleção", group: UUID? = nil) {
        guard canAdjust(id), let session = session(id), let profile = profile(of: session) else { return }
        remember(id)
        update(id) { event in
            var rules = settings
            rules.enabled = profile.culling.enabled
            event.cullingOverride = Self.sameRules(rules, profile.culling) ? nil : rules
            event.cullingEnabled = settings.enabled == profile.culling.enabled && event.cullingEnabled == nil ? nil : settings.enabled
        }
        criterionOffers[id] = nil
        // Uma pré-edição sendo refeita usava a seleção anterior: refaz com esta.
        if let running = calculations[id], running.edits {
            calculate(id, running)
        } else {
            calculate(id, Calculation(name: name, group: group, edits: false))
        }
    }

    /// Passa a seleção ajustada do evento para o perfil (vale para os próximos eventos).
    func saveCullingToProfile(from id: UUID) {
        guard let session = session(id), let override = session.cullingOverride, var profile = profile(session.profileID) else { return }
        var rules = override
        rules.learnedFocusOffsets = profile.culling.learnedFocusOffsets
        rules.enabled = profile.culling.enabled
        profile.culling = rules
        save(profile)
        update(id) { $0.cullingOverride = nil }
    }

    /// As duas escolhem do mesmo jeito (o que o app aprendeu não conta: vem sempre do perfil).
    nonisolated static func sameRules(_ lhs: CullingSettings, _ rhs: CullingSettings) -> Bool {
        var lhs = lhs
        lhs.learnedFocusOffsets = rhs.learnedFocusOffsets
        return lhs == rhs
    }
}

extension AppModel {
    /// Dá para mudar os ajustes do evento agora?
    private func canAdjust(_ id: UUID) -> Bool {
        guard let session = session(id), session.isLoaded, session.status == .ready, !isBusy(id) else { return false }
        return true
    }

    /// Guarda as escolhas de antes, para desfazer (o primeiro ajuste que ainda não terminou vale).
    private func remember(_ id: UUID) {
        guard choicesBefore[id] == nil, let session = session(id) else { return }
        choicesBefore[id] = EventChoices(session)
    }

    /// Refaz a seleção e a pré-edição do evento em segundo plano (a análise é a
    /// mesma, então é rápido) e grava os XMP que mudaram.
    @discardableResult
    func replan(_ id: UUID, name: String, group: UUID? = nil, replacingEdits: Bool = false, completion: (@MainActor (SidecarBatch.Report) -> Void)? = nil) -> Bool {
        guard canAdjust(id), let session = session(id) else { return false }
        guard profile(session.profileID) != nil else {
            alert = AppAlert(title: "O perfil deste evento foi apagado", message: "Escolha outro em Ajustar Edição para refazer a pré-edição.")
            choicesBefore[id] = nil
            return false
        }
        remember(id)
        var calculation = Calculation(name: name, group: group, edits: true)
        if replacingEdits { calculation.backup = newEditBackup(for: id) }
        if let completion { calculation.completions.append(completion) }
        // Um cálculo que ainda não terminou dá lugar a este, com o que ele tinha prometido.
        if let running = calculations[id], running.edits {
            calculation.backup = calculation.backup ?? running.backup
            calculation.completions = running.completions + calculation.completions
        }
        calculate(id, calculation)
        return true
    }

    private func calculate(_ id: UUID, _ order: Calculation) {
        // Outro número: o resultado do cálculo anterior não vale mais.
        let calculation = Calculation(name: order.name, group: order.group, edits: order.edits, backup: order.backup, completions: order.completions)
        calculations[id] = calculation
        if calculation.edits { replanning.insert(id) }
        Task { [weak self] in
            guard let self, let session = self.session(id), let profile = self.profile(of: session) else { return }
            let decided: [SessionPhoto]
            if calculation.edits {
                let knowledge = await self.knowledge(for: session)
                decided = await Disk.run {
                    var event = session
                    EventProcessor.decide(&event, profile: profile, knowledge: knowledge)
                    return event.photos
                }
            } else {
                let settings = EventProcessor.culling(for: session, profile: profile), learned = self.selectionModel(for: session)
                decided = await Disk.run {
                    let decisions = EventProcessor.select(session.photos.compactMap(\.analysis), settings: settings, output: profile.output, learned: learned)
                    return session.photos.compactMap { photo in
                        guard let decision = decisions[photo.id], decision != photo.decision else { return nil }
                        var photo = photo
                        photo.decision = decision
                        return photo
                    }
                }
            }
            // Você mudou de ideia enquanto calculava: esta conta não vale mais.
            guard self.calculations[id]?.id == calculation.id else { return }
            self.finish(calculation, of: id, with: decided)
        }
    }

    private func finish(_ calculation: Calculation, of id: UUID, with decided: [SessionPhoto]) {
        calculations[id] = nil
        replanning.remove(id)
        guard let session = session(id), session.isLoaded else {
            choicesBefore[id] = nil
            return
        }
        let choices = choicesBefore.removeValue(forKey: id) ?? EventChoices(session)
        let before = session.photos
        // Do cálculo vêm só a decisão automática e a edição; o que você mudou
        // enquanto isso fica como está.
        update(id) { event in
            event.merge(decided: decided, plans: calculation.edits)
            if calculation.edits, let live = self.profile(event.profileID) { event.profileSnapshot = live }
            event.lastActivityAt = Date()
        }
        guard let now = self.session(id) else { return }
        var version = EventVersion(choices: choices, photos: calculation.backup == nil ? now.versions(changedSince: before) : before)
        if let backup = calculation.backup { version.edits = .restore(Set(before.map(\.id)), from: backup) }
        if !version.photos.isEmpty || choices != EventChoices(now) {
            record(UndoStep(name: calculation.name, event: id, weight: max(1, version.photos.count), group: calculation.group, change: .event(version)))
        }
        flashWorkGlow()
        let completions = calculation.completions
        queueSidecars(id, ids: nil, backup: calculation.backup, delay: calculation.edits ? .zero : .milliseconds(700)) { report in
            for completion in completions { completion(report) }
        }
    }

    /// ⌘Z com um ajuste ainda sendo calculado: para e volta às escolhas de antes.
    func cancelCalculation() -> UUID? {
        guard let id = calculations.max(by: { $0.value.startedAt < $1.value.startedAt })?.key else { return nil }
        calculations[id] = nil
        replanning.remove(id)
        if let choices = choicesBefore.removeValue(forKey: id), let session = session(id) {
            let profileID = session.profileID
            update(id) { $0.restore(choices) }
            if profileID != choices.profileID { moveReviews(of: id, from: profileID, to: choices.profileID) }
        }
        return id
    }
}
