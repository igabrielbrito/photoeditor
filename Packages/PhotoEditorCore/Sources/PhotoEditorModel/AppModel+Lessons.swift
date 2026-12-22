import Foundation
import PhotoEditorCore

/// O que você ensinou num evento e ainda vale só para ele. Alguns dias depois,
/// quando o trabalho provavelmente já foi entregue, o app pergunta se vale
/// também para o perfil.
public struct EventLesson: Equatable, Sendable, Identifiable {
    /// O que dá para passar para o perfil.
    public enum Part: CaseIterable, Identifiable, Sendable {
        case reviews, corrections, selection, editing

        public var id: Self { self }
    }

    /// O evento.
    public var id: UUID
    public var eventName: String
    public var profileName: String
    /// Ainda sem resposta (senão, você abriu a pergunta de novo).
    public var isPending: Bool
    /// Fotos que você revisou uma a uma.
    public var reviews: Int
    /// Fotos que você editou no Lightroom.
    public var corrections: Int
    /// O que a seleção do evento tem de diferente do perfil ("foco mínimo").
    public var selection: [String]
    /// O que a edição do evento tem de diferente do perfil ("sem P&B").
    public var editing: [String]

    public init(id: UUID, eventName: String, profileName: String, isPending: Bool = true, reviews: Int = 0, corrections: Int = 0, selection: [String] = [], editing: [String] = []) {
        self.id = id
        self.eventName = eventName
        self.profileName = profileName
        self.isPending = isPending
        self.reviews = reviews
        self.corrections = corrections
        self.selection = selection
        self.editing = editing
    }

    public var parts: [Part] { Part.allCases.filter(has) }

    private func has(_ part: Part) -> Bool {
        switch part {
        case .reviews: return reviews > 0
        case .corrections: return corrections > 0
        case .selection: return !selection.isEmpty
        case .editing: return !editing.isEmpty
        }
    }
}

/// Um valor antes e depois de uma mudança.
public struct Exchange<Value: Equatable & Sendable>: Equatable, Sendable {
    public var old: Value
    public var new: Value

    public init(old: Value, new: Value) {
        self.old = old
        self.new = new
    }

    var reversed: Exchange { Exchange(old: new, new: old) }
}

/// Como um evento novo começa, na parte da edição.
struct EditingDefaults: Equatable, Sendable {
    var intensity: StyleIntensity
    var cropping: CroppingMode
    var allowMonochrome: Bool

    func apply(to settings: inout EditingSettings) {
        settings.intensity = intensity
        settings.cropping = cropping
        settings.allowMonochrome = allowMonochrome
    }

    /// O que muda em relação ao perfil, em poucas palavras.
    func differences(from profile: EditingDefaults) -> [String] {
        var parts: [String] = []
        if intensity != profile.intensity { parts.append("intensidade \(intensity.label.lowercased())") }
        if cropping != profile.cropping { parts.append("recorte: \(cropping.label.lowercased())") }
        if allowMonochrome != profile.allowMonochrome { parts.append(allowMonochrome ? "com P&B" : "sem P&B") }
        return parts
    }
}

extension EditingDefaults {
    init(_ settings: EditingSettings) {
        self.init(intensity: settings.intensity, cropping: settings.cropping, allowMonochrome: settings.allowMonochrome)
    }

    /// O que vale num evento.
    init(_ session: ImportSession, profile: Profile) {
        self.init(intensity: session.intensity ?? .full, cropping: session.cropping ?? profile.editing.cropping, allowMonochrome: session.allowMonochrome ?? true)
    }
}

/// A sua resposta, com o que ela mudou no evento e no perfil (para desfazer).
public struct LessonAnswer: Equatable, Sendable {
    struct Scopes: Equatable, Sendable {
        var reviews: LearningScope
        var corrections: LearningScope?
    }

    var profileID: UUID
    var scopes: Exchange<Scopes>
    /// As regras só do evento, que passam a ser as do perfil.
    var rules: Exchange<CullingSettings?>?
    var culling: Exchange<CullingSettings>?
    var editing: Exchange<EditingDefaults>?

    var reversed: LessonAnswer {
        LessonAnswer(profileID: profileID, scopes: scopes.reversed, rules: rules?.reversed, culling: culling?.reversed, editing: editing?.reversed)
    }
}

public extension AppModel {
    /// O que o evento tem para ensinar ao perfil, depois de conferir o Lightroom (nil = nada).
    func lesson(of id: UUID) async -> EventLesson? {
        guard await loadPhotos(of: id) else { return nil }
        await settleSidecars(id)
        await checkLightroom(id)
        guard let session = session(id), session.isLoaded, session.status == .ready, let profile = profile(session.profileID) else { return nil }
        let store = profileStore, profileID = profile.id
        let waiting = await Disk.run { store.examplesInfo(for: profileID).onlyInEvent?[id] ?? 0 }
        let rules = cullingSettings(for: session)
        let lesson = EventLesson(
            id: id,
            eventName: session.eventName.isEmpty ? "Sem nome" : session.eventName,
            profileName: profile.name,
            isPending: session.learningScope == .pending,
            reviews: session.learningScope == .profile ? 0 : session.photos.reduce(0) { $0 + ($1.isReviewedByHand ? 1 : 0) },
            // As que já ensinaram o perfil não contam; as novas, sim.
            corrections: session.scopeOfCorrections == .profile ? lightroomEdits[id] ?? 0 : max(editedCount(id), waiting),
            selection: session.cullingOverride == nil ? [] : rules.differences(from: profile.culling),
            editing: EditingDefaults(session, profile: profile).differences(from: EditingDefaults(profile.editing))
        )
        return lesson.parts.isEmpty ? nil : lesson
    }

    /// Eventos do perfil com fotos revisadas que ainda valem só para eles.
    func eventsStillAside(of profileID: UUID) -> [ImportSession] {
        sessions.filter { $0.profileID == profileID && $0.learningScope == .pending && $0.status == .ready && $0.summary.reviewed > 0 }
    }

    /// A sua resposta: o que passa a valer também para o perfil. O resto fica
    /// só no evento, e o app não pergunta de novo.
    func answer(_ lesson: EventLesson, using parts: Set<EventLesson.Part>) { startAnswer(lesson, using: parts) }
}

extension AppModel {
    /// Quanto o app espera depois da última vez que você mexeu no evento.
    nonisolated static var lessonDelay: TimeInterval { 3 * 86_400 }

    /// Procura, de vez em quando, os eventos que já podem ensinar o perfil.
    func findLessonsLater() {
        guard isReady, lessonWork == nil, Date().timeIntervalSince(lessonsCheckedAt) > 3600 else { return }
        lessonWork = Task { [weak self] in
            await self?.findLessons()
            self?.lessonWork = nil
        }
    }

    func findLessons(now: Date = Date()) async {
        guard !place.isDemo, !dataIsNewer else { return }
        lessonsCheckedAt = now
        let limit = now.addingTimeInterval(-Self.lessonDelay)
        func isDue(_ session: ImportSession) -> Bool {
            session.learningScope == .pending && session.status == .ready && !isBusy(session.id) && lastActivity(in: session) < limit
        }
        for id in sessions.filter(isDue).map(\.id) {
            let lesson = await lesson(of: id)
            // A conferência pode ter achado uma edição recente no Lightroom.
            guard let lesson, let session = session(id), isDue(session) else { continue }
            if let index = lessons.firstIndex(where: { $0.id == id }) {
                if lessons[index] != lesson { lessons[index] = lesson }
            } else {
                log.write("\(ActivityLog.label(id)): perguntar se vale para o perfil")
                lessons.append(lesson)
            }
        }
        // Você voltou a mexer no evento (ou respondeu por outro caminho).
        lessons.removeAll { lesson in !(session(lesson.id).map(isDue) ?? false) }
        releaseUnused()
    }

    /// A última vez que você mexeu no evento, aqui ou no Lightroom.
    private func lastActivity(in session: ImportSession) -> Date {
        [session.lastActivityAt ?? session.timings?.finishedAt ?? session.createdAt, lightroomEditedAt[session.id]].compactMap { $0 }.max() ?? session.createdAt
    }

    @discardableResult
    func startAnswer(_ lesson: EventLesson, using parts: Set<EventLesson.Part>) -> Task<Void, Never> {
        lessons.removeAll { $0.id == lesson.id }
        return Task { await answerNow(lesson, using: parts) }
    }

    func answerNow(_ lesson: EventLesson, using parts: Set<EventLesson.Part>) async {
        let id = lesson.id
        await settleCalculation(id)
        guard let profileID = session(id)?.profileID, await loadPhotos(of: id), !isBusy(id) else { return }
        if parts.contains(.corrections), (lightroomEdits[id] ?? 0) > 0, learning == nil {
            learning = LearningState(profileID: profileID, completed: 0, total: 0)
            await learnNow(fromSession: id, profileID: profileID, quietly: true)
            // Um ajuste que você fez enquanto isso entra antes na história.
            await settleCalculation(id)
        }
        guard let session = session(id), session.profileID == profileID, let profile = profile(profileID) else { return }

        /// O que não aparecia na pergunta segue a resposta.
        func scope(_ part: EventLesson.Part, now: LearningScope) -> LearningScope {
            if lesson.parts.contains(part) { return parts.contains(part) ? .profile : .event }
            return now == .pending ? (parts.isEmpty ? .event : .profile) : now
        }
        let reviews = scope(.reviews, now: session.learningScope), corrections = scope(.corrections, now: session.scopeOfCorrections)
        var answer = LessonAnswer(
            profileID: profileID,
            scopes: Exchange(
                old: LessonAnswer.Scopes(reviews: session.learningScope, corrections: session.correctionsScope),
                new: LessonAnswer.Scopes(reviews: reviews, corrections: corrections == reviews ? nil : corrections)
            )
        )
        if parts.contains(.selection), var rules = session.cullingOverride {
            answer.rules = Exchange(old: rules, new: nil)
            rules.enabled = profile.culling.enabled
            answer.culling = Exchange(old: profile.culling, new: rules)
        }
        if parts.contains(.editing) {
            answer.editing = Exchange(old: EditingDefaults(profile.editing), new: EditingDefaults(session, profile: profile))
        }
        log.write("\(ActivityLog.label(id)): \(parts.isEmpty ? "vale só no evento" : "vale para o perfil")")
        guard let work = apply(answer, to: id) else { return }
        record(UndoStep(name: parts.isEmpty ? "Usar Só Neste Evento" : "Usar no Perfil", event: id, change: .lesson(answer.reversed)))
        if !parts.isEmpty { flashWorkGlow() }
        await work.value
    }

    /// Aplica (ou desfaz) uma resposta. O que você mexeu no evento ou no perfil
    /// depois dela fica como está.
    /// - Returns: o que ainda vai para o disco (nil = o evento trocou de perfil ou saiu da lista).
    func apply(_ answer: LessonAnswer, to id: UUID) -> Task<Void, Never>? {
        let profileID = answer.profileID
        guard session(id)?.profileID == profileID, var profile = profile(profileID) else { return nil }
        update(id) { event in
            if let rules = answer.rules, event.cullingOverride == rules.old { event.cullingOverride = rules.new }
            event.learningScope = answer.scopes.new.reviews
            event.correctionsScope = answer.scopes.new.corrections
        }
        if let culling = answer.culling, Self.sameRules(profile.culling, culling.old) {
            let offsets = profile.culling.learnedFocusOffsets
            profile.culling = culling.new
            profile.culling.learnedFocusOffsets = offsets
        }
        if let editing = answer.editing, EditingDefaults(profile.editing) == editing.old { editing.new.apply(to: &profile.editing) }
        if profile != self.profile(profileID) { save(profile) }

        return follow(answer.scopes.new.corrections ?? answer.scopes.new.reviews, withCorrectionsOf: id, in: profileID)
    }

    /// O que você ensinou no evento segue a sua resposta: as correções que estão
    /// neste perfil e, depois delas, tudo o que vai com o evento.
    @discardableResult
    func follow(_ scope: LearningScope, withCorrectionsOf id: UUID, in profileID: UUID) -> Task<Void, Never> {
        let store = profileStore
        let work = reviewSaves.add(id) { [weak self] in
            let changed = await Disk.run { (try? store.setExamplesScope(scope, of: id, for: profileID)) ?? 0 }
            if changed > 0 { await self?.examplesChanged(in: profileID) }
        }
        moveLessons(of: id)
        return work
    }
}

// MARK: - Textos

public extension EventLesson {
    var question: String { "Usar “\(eventName)” no perfil \(profileName)?" }

    /// "Nele você revisou 312 fotos, editou 40 no Lightroom e mudou os ajustes (foco mínimo). Por enquanto, isso vale só para ele."
    var text: String {
        var done: [String] = []
        if reviews > 0 { done.append("revisou \(Format.photos(reviews))") }
        if corrections > 0 { done.append("editou \(reviews > 0 ? Format.number(corrections) : Format.photos(corrections)) no Lightroom") }
        let changes = selection + editing
        if !changes.isEmpty { done.append("mudou os ajustes (\(Self.list(changes, limit: 2)))") }
        let sentence = done.count > 1 ? done.dropLast().joined(separator: ", ") + " e " + (done.last ?? "") : done.first ?? ""
        return "Nele você \(sentence). Por enquanto, isso vale só para ele."
    }

    func title(_ part: Part) -> String {
        switch part {
        case .reviews: return "O que você manteve e rejeitou"
        case .corrections: return "O que você editou no Lightroom"
        case .selection: return "As regras da seleção"
        case .editing: return "Os ajustes da edição"
        }
    }

    func detail(_ part: Part) -> String {
        switch part {
        case .reviews: return "\(Format.photos(reviews)). O app escolhe mais parecido com você."
        case .corrections: return "\(Format.photos(corrections)). O app chega mais perto do seu resultado."
        case .selection: return Self.sentence(selection)
        case .editing: return Self.sentence(editing)
        }
    }

    private static func sentence(_ parts: [String]) -> String {
        let text = list(parts, limit: 4)
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    /// "foco mínimo, sem P&B e mais 2"
    private static func list(_ parts: [String], limit: Int) -> String {
        let hidden = parts.count - limit
        return parts.prefix(limit).joined(separator: ", ") + (hidden > 0 ? " e mais \(hidden)" : "")
    }
}

public extension CullingSettings {
    /// O que estas regras têm de diferente das do perfil, em poucas palavras.
    func differences(from profile: CullingSettings) -> [String] {
        var parts: [String] = []
        if focusLevel != profile.focusLevel { parts.append("foco \(focusLevel.label.lowercased())") }
        for rule in SelectionRule.allCases where self[keyPath: rule.setting] != profile[keyPath: rule.setting] {
            parts.append("\(rule.label.lowercased()): \(self[keyPath: rule.setting].label.lowercased())")
        }
        if rigor != profile.rigor { parts.append("rigor \(rigor.label.lowercased())") }
        if keepPerSequence != profile.keepPerSequence { parts.append("\(Format.photos(keepPerSequence)) por sequência") }
        if focusTarget != profile.focusTarget { parts.append("foco conferido \(focusTarget.label.lowercased())") }
        if focusPerCamera != profile.focusPerCamera { parts.append(focusPerCamera ? "cada câmera à parte" : "câmeras comparadas entre si") }
        if keepOnePerMoment != profile.keepOnePerMoment { parts.append(keepOnePerMoment ? "nenhum momento sem foto" : "momentos podem ficar sem foto") }
        if useLearning != profile.useLearning { parts.append(useLearning ? "com o seu critério" : "sem o seu critério") }
        return parts
    }
}
