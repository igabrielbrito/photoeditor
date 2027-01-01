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
    /// O que é refeito: cada ajuste muda só o que diz.
    var selects: Bool
    var edits: Bool
    /// Troca também as fotos editadas no Lightroom, guardando os arquivos aqui.
    var backup: URL?
    /// Continuação de um ajuste que ficou pela metade quando o app fechou (não dá para desfazer).
    var isResumed = false
    /// Quando você pediu: o que fizer depois é desfeito antes.
    var startedAt = Date()
    var work: Task<Void, Never>?
    var completions: [@MainActor (SidecarBatch.Report) -> Void] = []

    /// Um ajuste que ainda não terminou dá lugar a este, com o que ele tinha prometido.
    mutating func join(_ running: Calculation) {
        selects = selects || running.selects
        edits = edits || running.edits
        backup = backup ?? running.backup
        completions = running.completions + completions
    }
}

public extension AppModel {
    // MARK: - Refazer

    /// Refaz a seleção e a pré-edição com o perfil de agora. As suas decisões
    /// ficam, e as fotos editadas no Lightroom só mudam se você pedir.
    func reprocess(_ id: UUID, replacingEdits: Bool = false) {
        guard canEdit(id, orThen: { [weak self] in self?.reprocess(id, replacingEdits: replacingEdits) }) else { return }
        replan(id, name: tr("Refazer Evento"), selecting: true, replacingEdits: replacingEdits) { [weak self] report in
            guard report.protected > 0, !replacingEdits else { return }
            self?.alert = AppAlert(
                title: tr("Evento atualizado"),
                message: report.protected == 1
                    ? tr("1 foto com edição sua no Lightroom ficou como estava. O resto foi atualizado.")
                    : tr("\(Format.photos(report.protected)) com edição sua no Lightroom ficaram como estavam. O resto foi atualizado.")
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
        guard canEdit(id, orThen: { [weak self] in self?.applyEditing(choice, to: id, replacingEdits: replacingEdits, group: group) }) else { return }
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
        if session.profileID != choice.profileID { moveLessons(of: id) }
        replan(id, name: tr("Ajustar Edição"), group: group, replacingEdits: replacingEdits)
    }

    // MARK: - Ajustar a seleção

    /// Seleção em uso no evento (a ajustada, senão a do perfil).
    func cullingSettings(for session: ImportSession) -> CullingSettings {
        EventProcessor.culling(for: session, profile: profile(session.profileID) ?? session.profileSnapshot)
    }

    /// Refaz só a seleção do evento com outras configurações (usa a análise
    /// guardada, então é rápido). Suas decisões não mudam.
    func applyCulling(_ settings: CullingSettings, to id: UUID, name: String = tr("Ajustar Seleção"), group: UUID? = nil) {
        guard canEdit(id, orThen: { [weak self] in self?.applyCulling(settings, to: id, name: name, group: group) }) else { return }
        guard canAdjust(id), let session = session(id), let profile = profile(of: session) else { return }
        remember(id)
        update(id) { event in
            var rules = settings
            rules.enabled = profile.culling.enabled
            event.cullingOverride = Self.sameRules(rules, profile.culling) ? nil : rules
            event.cullingEnabled = settings.enabled == profile.culling.enabled && event.cullingEnabled == nil ? nil : settings.enabled
        }
        criterionOffers[id] = nil
        var calculation = Calculation(name: name, group: group, selects: true, edits: false)
        if let running = calculations[id] {
            // Com uma pré-edição sendo refeita, as duas terminam (e são desfeitas) juntas.
            if running.edits, !running.isResumed { (calculation.name, calculation.group) = (running.name, running.group) }
            calculation.join(running)
        }
        calculate(id, calculation)
    }

    /// Muda o tipo do evento ou o tamanho da prévia e refaz a seleção. Suas
    /// decisões (e as fotos já editadas) não mudam.
    func setKind(_ kind: EventKind, size: PreviewSize?, of id: UUID) {
        guard canEdit(id, orThen: { [weak self] in self?.setKind(kind, size: size, of: id) }) else { return }
        guard canAdjust(id), let session = session(id) else { return }
        let size = size == kind.previewSize ? nil : size
        guard session.kind != kind || session.previewSize != size else { return }
        remember(id)
        update(id) { event in
            event.kind = kind
            event.previewSize = size
        }
        applyCulling(cullingSettings(for: session), to: id, name: tr("Mudar o Tipo do Evento"))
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
        // Num evento concluído, nem o que o app faz sozinho muda as fotos.
        return !session.isConcluded
    }

    /// Guarda as escolhas de antes, para desfazer (o primeiro ajuste que ainda não terminou vale).
    private func remember(_ id: UUID) {
        guard choicesBefore[id] == nil, let session = session(id) else { return }
        choicesBefore[id] = EventChoices(session)
    }

    /// Refaz a pré-edição do evento em segundo plano (a análise é a mesma, então
    /// é rápido) e grava os XMP que mudaram.
    /// - Parameter selecting: refaz também a seleção das fotos que você não revisou.
    @discardableResult
    func replan(_ id: UUID, name: String, group: UUID? = nil, selecting: Bool = false, replacingEdits: Bool = false, completion: (@MainActor (SidecarBatch.Report) -> Void)? = nil) -> Bool {
        guard canAdjust(id), let session = session(id) else { return false }
        guard profile(session.profileID) != nil else {
            alert = AppAlert(title: tr("O perfil deste evento foi apagado"), message: tr("Escolha outro em Ajustar Edição para refazer a pré-edição."))
            choicesBefore[id] = nil
            return false
        }
        remember(id)
        var calculation = Calculation(name: name, group: group, selects: selecting, edits: true)
        if replacingEdits { calculation.backup = newEditBackup(for: id) }
        if let completion { calculation.completions.append(completion) }
        if let running = calculations[id] { calculation.join(running) }
        calculate(id, calculation)
        return true
    }

    /// O cálculo anterior deste evento, se ainda não terminou, não vale mais.
    func calculate(_ id: UUID, _ order: Calculation) {
        var calculation = order
        // Uma ação nova: o que tinha sido desfeito já não volta.
        if !calculation.isResumed, history.canRedo { history.forgetUndone() }
        // O que ficou pela metade da última vez termina junto.
        if let pending = session(id)?.pending {
            calculation.selects = calculation.selects || pending.selects
            calculation.edits = calculation.edits || pending.edits
        }
        calculation.work = Task { [weak self, calculation] in await self?.work(on: calculation, of: id) }
        calculations[id] = calculation
        if calculation.edits { replanning.insert(id) }
        // Se o app fechar no meio, ele termina quando abrir de novo.
        saveLater(id)
    }

    private func work(on calculation: Calculation, of id: UUID) async {
        guard let session = session(id), let profile = profile(of: session) else {
            if calculations[id]?.id == calculation.id { drop(id) }
            return
        }
        let decided: [SessionPhoto]
        if calculation.edits {
            let knowledge = await knowledge(for: session), selects = calculation.selects
            decided = await Disk.run {
                var event = session
                EventProcessor.decide(&event, profile: profile, knowledge: knowledge, selecting: selects)
                return event.photos
            }
        } else {
            let settings = EventProcessor.culling(for: session, profile: profile), learned = await selectionModel(for: session)
            decided = await Disk.run {
                let decisions = EventProcessor.select(in: session, settings: settings, output: profile.output, learned: learned)
                return session.photos.compactMap { photo in
                    guard let decision = decisions[photo.id], decision != photo.decision else { return nil }
                    var photo = photo
                    photo.decision = decision
                    return photo
                }
            }
        }
        // As que você editou no Lightroom só mudam de lado se você mandou trocar.
        var edited = Set<String>()
        if calculation.backup == nil { edited = await editedChangingSides(in: session, with: decided) }
        // Você mudou de ideia enquanto calculava: esta conta não vale mais.
        guard calculations[id]?.id == calculation.id else { return }
        // Com uma gravação grande no meio, ela para: o que falta dela já ficou velho.
        await changingEdits(of: id) {
            guard calculations[id]?.id == calculation.id else { return }
            finish(calculation, of: id, with: decided, keeping: edited)
        }
    }

    /// As fotos que você editou no Lightroom e que estas contas mudariam de lado
    /// (ver `ImportSession.edited(among:)`).
    func editedChangingSides(in session: ImportSession, with decided: [SessionPhoto]) async -> Set<String> {
        let known = lightroomEdited[session.id] ?? [], tools = tools
        return await Disk.run {
            let changing = session.changingSides(with: decided)
            guard !changing.isEmpty else { return [] }
            tools.bringSidecars(of: changing, in: session.folderURL)
            return session.edited(among: changing, known: known)
        }
    }

    /// Espera o ajuste que está sendo calculado neste evento.
    func settleCalculation(_ id: UUID) async {
        while let current = calculations[id] {
            await current.work?.value
            guard calculations[id]?.id != current.id else { return }
        }
    }

    /// O ajuste não vai mais acontecer.
    private func drop(_ id: UUID) {
        calculations[id] = nil
        replanning.remove(id)
        choicesBefore[id] = nil
    }

    private func finish(_ calculation: Calculation, of id: UUID, with decided: [SessionPhoto], keeping edited: Set<String>) {
        guard let session = session(id), session.isLoaded else { return drop(id) }
        calculations[id] = nil
        replanning.remove(id)
        let choices = choicesBefore.removeValue(forKey: id) ?? EventChoices(session)
        let before = session.photos
        // Do cálculo vêm só a decisão automática e a edição; o que você mudou
        // enquanto isso fica como está.
        update(id) { event in
            event.merge(decided: decided, plans: calculation.edits, keeping: edited)
            if calculation.edits, let live = self.profile(event.profileID) { event.profileSnapshot = live }
            if calculation.selects { event.pending?.selects = false }
            if calculation.edits { event.pending?.edits = false }
            if !calculation.isResumed { event.lastActivityAt = Date() }
        }
        guard let now = self.session(id) else { return }
        var version = EventVersion(choices: choices, photos: calculation.backup == nil ? now.versions(changedSince: before) : before)
        if let backup = calculation.backup { version.edits = .restore(Set(before.map(\.id)), from: backup) }
        if !calculation.isResumed, !version.photos.isEmpty || choices != EventChoices(now) {
            record(UndoStep(name: calculation.name, event: id, weight: max(1, version.photos.count), group: calculation.group, date: calculation.startedAt, change: .event(version)))
        }
        flashWorkGlow()
        let completions = calculation.completions
        queueSidecars(id, ids: nil, backup: calculation.backup, delay: calculation.edits ? .zero : .milliseconds(700)) { report in
            for completion in completions { completion(report) }
        }
    }

    /// O ajuste que ainda está sendo calculado, se foi a última coisa que você fez.
    var unfinishedAdjustment: (event: UUID, calculation: Calculation)? {
        guard let (id, calculation) = calculations.filter({ !$0.value.isResumed }).max(by: { $0.value.startedAt < $1.value.startedAt }),
              calculation.startedAt > history.next?.date ?? .distantPast else { return nil }
        return (id, calculation)
    }

    /// ⌘Z com o ajuste ainda sendo calculado: para e volta às escolhas de antes.
    func cancelCalculation(of id: UUID) {
        let choices = choicesBefore[id]
        drop(id)
        guard let choices, let session = session(id) else { return }
        let profileID = session.profileID
        update(id) { $0.restore(choices) }
        if profileID != choices.profileID { moveLessons(of: id) }
        // O que faltava da última vez ia terminar junto com ele.
        if session.pending?.isEmpty == false { Task { await finishPendingWork(of: id) } }
    }
}
