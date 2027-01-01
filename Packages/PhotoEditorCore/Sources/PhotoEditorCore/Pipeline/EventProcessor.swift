import Foundation

/// Tudo o que o app sabe para escolher e pré-editar as fotos de um evento.
public struct ProfileKnowledge: Sendable {
    public var presets: [LightroomPreset]
    /// Fotos que você já editou (só as que valem para o evento).
    public var examples: [ExampleRecord]
    public var model: TrainedModel?
    public var method: PredictionMethod?
    public var corrector: ResidualCorrector?
    /// O que o app aprendeu com as suas revisões (manter/rejeitar).
    public var selection: SelectionModel?

    public init(presets: [LightroomPreset] = [], examples: [ExampleRecord] = [], model: TrainedModel? = nil, method: PredictionMethod? = nil, corrector: ResidualCorrector? = nil, selection: SelectionModel? = nil) {
        self.presets = presets
        self.examples = examples
        self.model = model
        self.method = method
        self.corrector = corrector
        self.selection = selection
    }

    public var presetNames: [String: String] {
        Dictionary(presets.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
}

/// Seleção e pré-edição de um evento, sempre com as escolhas guardadas nele.
public enum EventProcessor {
    // MARK: - O que vale no evento

    /// Seleção em uso: a ajustada no evento, senão a do perfil. Um evento
    /// importado sem pré-seleção continua sem ela. O que o app aprendeu sobre o
    /// foco de cada câmera vem sempre do perfil (não é um ajuste seu do evento).
    public static func culling(for session: ImportSession, profile: Profile?) -> CullingSettings {
        var settings = session.cullingOverride ?? profile?.culling ?? CullingSettings()
        if let profile { settings.learnedFocusOffsets = profile.culling.learnedFocusOffsets }
        if let enabled = session.cullingEnabled { settings.enabled = enabled }
        return settings
    }

    /// Pré-edição em uso: a do perfil, com o recorte do evento. Um evento
    /// importado sem pré-edição continua sem ela.
    public static func editing(for session: ImportSession, profile: Profile) -> EditingSettings {
        var settings = profile.editing
        if let enabled = session.editingEnabled { settings.enabled = enabled }
        settings.cropping = session.cropping ?? profile.editing.cropping
        return settings
    }

    /// Estilos do perfil, preferência pelo recente e o evento (as suas
    /// correções neste evento pesam mais nele).
    public static func context(for session: ImportSession, profile: Profile, now: Date = Date()) -> PlanningContext {
        PlanningContext(
            styleBook: profile.styleBook,
            styleOverride: session.styleOverride,
            eventID: session.id,
            recency: profile.editing.recency,
            now: now,
            intensity: session.intensity ?? .full,
            allowMonochrome: session.allowMonochrome ?? true
        )
    }

    public static func planner(for session: ImportSession, profile: Profile, knowledge: ProfileKnowledge, now: Date = Date()) -> EditPlanner {
        EditPlanner(
            presets: knowledge.presets,
            examples: knowledge.examples,
            settings: editing(for: session, profile: profile),
            model: knowledge.model,
            preferredMethod: knowledge.method,
            corrector: knowledge.corrector,
            context: context(for: session, profile: profile, now: now)
        )
    }

    /// A seleção vai conferir o foco nos olhos ou no rosto (precisa da medida de detalhe)?
    public static func measuresFocus(_ settings: CullingSettings) -> Bool {
        settings.enabled && settings.focusLevel != .off && settings.focusTarget != .photo
    }

    // MARK: - Decidir

    /// Só a seleção (manter/rejeitar), sem mexer na pré-edição.
    public static func select(_ photos: [PhotoAnalysis], settings: CullingSettings, output: OutputSettings, learned: SelectionModel?) -> [String: CullDecision] {
        var decisions = CullingEngine.evaluate(photos, settings: settings, output: output)
        // Como você escolheria (aprendido com as suas revisões), quando ele acerta mais que as regras.
        if settings.enabled, settings.useLearning, let learned {
            SelectionLearning.apply(learned, to: &decisions, photos: photos)
        }
        if settings.enabled, settings.keepOnePerMoment { Moments.keepOne(in: &decisions, photos: photos) }
        return decisions
    }

    /// Seleção e pré-edição das fotos já analisadas, com o evento inteiro à
    /// vista (consistência por cena). O que você escolheu em cada foto fica.
    /// - Parameters:
    ///   - profile: o perfil que vale no evento (ver `ImportSession.effectiveProfile`).
    ///   - selecting: false = só a pré-edição (a seleção e as estrelas ficam como estão).
    public static func decide(_ session: inout ImportSession, profile: Profile, knowledge: ProfileKnowledge, selecting: Bool = true, now: Date = Date()) {
        adoptLegacySidecars(&session, output: profile.output)
        let analyses = session.photos.analyses
        let isSelected = !selecting && session.photos.allSatisfy { $0.analysis == nil || $0.decision != nil }
        let decisions = isSelected ? [:] : select(in: session, settings: culling(for: session, profile: profile), output: profile.output, learned: knowledge.selection)
        // Quem escolhe primeiro só tem edição nas que já mandou editar.
        let edited = session.choosesFirst == true ? session.photos.filter { $0.plan != nil }.analyses : analyses
        let plans = edited.isEmpty ? [:] : planner(for: session, profile: profile, knowledge: knowledge, now: now).planAll(edited, batch: BatchStats(photos: edited))
        for index in session.photos.indices {
            guard let analysis = session.photos[index].analysis else { continue }
            if selecting || session.photos[index].decision == nil { session.photos[index].decision = decisions[analysis.id] }
            session.photos[index].setPlan(plans[analysis.id])
        }
        session.refreshSummary()
    }

    /// Edita as que você escolheu e que ainda não têm edição. As que já têm ficam
    /// como estão, e as cenas delas ajudam as novas a saírem parecidas.
    public static func edit(_ ids: Set<String>, in session: inout ImportSession, profile: Profile, knowledge: ProfileKnowledge, now: Date = Date()) {
        let analyses = session.photos.filter { $0.plan != nil || ids.contains($0.id) }.analyses
        guard !analyses.isEmpty else { return }
        let plans = planner(for: session, profile: profile, knowledge: knowledge, now: now).planAll(analyses, batch: BatchStats(photos: analyses))
        for index in session.photos.indices where ids.contains(session.photos[index].id) && session.photos[index].plan == nil {
            session.photos[index].setPlan(plans[session.photos[index].id])
        }
        session.refreshSummary()
    }

    /// Eventos das versões antigas (até a 0.7) só guardavam o hash do XMP.
    /// Antes de trocar a pré-edição, o app lê o arquivo e guarda o que ele
    /// tem (com o plano que foi gravado nele), para reconhecer o arquivo
    /// depois, mesmo que o Lightroom tenha mudado a nota.
    static func adoptLegacySidecars(_ session: inout ImportSession, output: OutputSettings) {
        for index in session.photos.indices {
            let photo = session.photos[index]
            guard photo.written == nil, let legacyHash = photo.writtenSidecarHash else { continue }
            let image = session.folderURL.file(photo.id)
            let reference = photo.sidecarReference
            switch SidecarWriter.status(for: image, reference: reference) {
            case .unchanged:
                guard let data = try? Data(contentsOf: Sidecar.sidecarURL(for: image)), let xml = String(data: data, encoding: .utf8),
                      let file = try? Sidecar.parse(xml), let adopted = reference.adopting(file, hash: legacyHash) else { continue }
                session.photos[index].recordWritten(adopted)
            case let .appSettings(file, hash):
                guard var adopted = reference.adopting(file, hash: hash) else { continue }
                // Você classificou esta foto no Lightroom: enquanto o app não
                // mudar de ideia sobre ela, vale a nota do arquivo.
                adopted.appMarks = photo.wantedMarks(output)
                session.photos[index].recordWritten(adopted)
            default:
                continue
            }
        }
    }

    // MARK: - Rajadas

    /// Fotos de rajadas (sequências com rosto) que valem a segunda passada.
    static func burstPhotos(_ analyses: [PhotoAnalysis], settings: CullingSettings) -> [PhotoAnalysis] {
        guard measuresFocus(settings) else { return [] }
        let byID = Dictionary(analyses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return SequenceGrouper.sequences(analyses, settings: settings).filter { $0.count > 1 }.flatMap { group in
            group.compactMap { byID[$0] }.filter { photo in
                photo.fullFocus == nil && photo.prominentFaces().contains { $0.leftEyeBounds != nil || $0.rightEyeBounds != nil }
            }
        }
    }

    // MARK: - Números

    public static func summary(of session: ImportSession, presetNames: [String: String]) -> DecisionSummary {
        var result = DecisionSummary(kept: 0, rejected: 0, reasons: [:], sequences: 0, presetUsage: [:], denoiseSuggested: 0)
        var sequences = Set<Int>()
        for photo in session.photos {
            guard photo.analysis != nil else {
                if let error = photo.error { result.failures[error, default: 0] += 1 }
                continue
            }
            if photo.verdict == .keep { result.kept += 1 } else { result.rejected += 1 }
            guard let decision = photo.decision else { continue }
            for reason in decision.allReasons { result.reasons[reason, default: 0] += 1 }
            if let sequence = decision.sequenceID { sequences.insert(sequence) }
            if let id = photo.plan?.presetID { result.presetUsage[presetNames[id] ?? "Preset", default: 0] += 1 }
            if photo.plan?.denoiseSuggested == true { result.denoiseSuggested += 1 }
            guard photo.verdict == .keep, let plan = photo.plan else { continue }
            if plan.isMonochrome { result.monochrome += 1 }
            if plan.hasSuggestions { result.suggestions += 1 }
            if plan.needsReview == true { result.needsReview += 1 }
        }
        result.sequences = sequences.count
        return result
    }
}
