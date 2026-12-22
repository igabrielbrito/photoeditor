import Foundation

/// Estatísticas do evento inteiro, usadas para uniformizar as fotos.
public struct BatchStats: Equatable, Sendable {
    public var medianLinearLuma: Double
    public var medianAsShotMired: Double?
    /// Luz típica do assunto no evento (linear), quando a análise do assunto existe.
    public var medianKeyLinear: Double?

    public init(medianLinearLuma: Double, medianAsShotMired: Double?, medianKeyLinear: Double? = nil) {
        self.medianLinearLuma = medianLinearLuma
        self.medianAsShotMired = medianAsShotMired
        self.medianKeyLinear = medianKeyLinear
    }

    public init(photos: [PhotoAnalysis]) {
        medianLinearLuma = Stats.median(photos.map(\.exposure.linearLuma))
        let mireds = photos.compactMap(\.asShotTemperature).map(Stats.mired)
        medianAsShotMired = mireds.isEmpty ? nil : Stats.median(mireds)
        let keys = photos.compactMap { $0.subject?.keyLinear }
        medianKeyLinear = keys.count >= 3 ? Stats.median(keys) : nil
    }

    /// Estatísticas de uma cena (fotos seguidas da mesma pessoa, com a mesma
    /// luz), misturadas com as do evento: a cena manda e o evento segura os
    /// extremos. Assim uniformizar não deixa todos os rostos com o mesmo
    /// brilho (pele escura não é "foto escura").
    public func scene(_ photos: [PhotoAnalysis], weight: Double = 0.75) -> BatchStats {
        let local = BatchStats(photos: photos)
        func blend(_ a: Double?, _ b: Double?) -> Double? {
            switch (a, b) {
            case let (a?, b?) where a > 0 && b > 0: return exp(weight * log(a) + (1 - weight) * log(b))
            case let (a?, nil): return a
            default: return b
            }
        }
        return BatchStats(
            medianLinearLuma: blend(local.medianLinearLuma, medianLinearLuma) ?? medianLinearLuma,
            medianAsShotMired: medianAsShotMired,
            medianKeyLinear: blend(local.medianKeyLinear, medianKeyLinear)
        )
    }
}

/// Outra versão da edição, para você testar.
public struct EditAlternative: Identifiable, Equatable, Codable, Sendable {
    public enum Reason: String, Codable, Sendable {
        /// Bastidores: talvez fique melhor em P&B.
        case backstage
        /// Cor estranha: talvez fique melhor em P&B.
        case strangeColor
        /// Você costuma deixar fotos parecidas em P&B.
        case learnedMonochrome
        /// O outro método (ou o segundo preset mais votado) sugere outro preset.
        case otherPreset
        /// A versão colorida (quando o app aplicou P&B por uma regra).
        case colorVersion
        /// A primeira escolha do app (depois que você trocou de versão).
        case original
    }

    public var id: String
    public var reason: Reason
    public var presetID: String?
    public var settings: DevelopSettings
    public var confidence: Double?

    public init(reason: Reason, presetID: String?, settings: DevelopSettings, confidence: Double? = nil) {
        self.reason = reason
        self.presetID = presetID
        self.settings = settings
        self.confidence = confidence
        id = [reason.rawValue, presetID ?? "-", Monochrome.isMonochrome(settings) ? "pb" : "cor"].joined(separator: "|")
    }

    public var isMonochrome: Bool { Monochrome.isMonochrome(settings) }

    /// É uma sugestão do app (e não só a versão anterior guardada).
    public var isSuggestion: Bool { reason != .colorVersion && reason != .original }
}

/// Resultado da pré-edição de uma foto.
public struct EditPlan: Equatable, Codable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// Aprendido das fotos que você já editou.
        case examples
        /// Preset padrão do perfil + uniformização.
        case preset
        /// Pré-edição desligada ou sem preset.
        case none
    }

    public var presetID: String?
    public var settings: DevelopSettings
    public var source: Source
    /// Fotos de referência usadas (para mostrar "baseado em IMG_0042, IMG_0107...").
    public var referenceFiles: [String]
    /// Método usado quando a origem é "examples".
    public var method: PredictionMethod?
    /// Quão convicta foi a escolha do preset (0–1).
    public var confidence: Double?
    /// Você provavelmente usaria Denoise nesta foto.
    public var denoiseSuggested: Bool?
    /// Por que a edição ficou assim.
    public var notes: [PlanNote]?
    /// Outras versões para testar.
    public var alternatives: [EditAlternative]?
    /// Vale conferir esta edição (métodos discordaram ou pouca certeza).
    public var needsReview: Bool?
    /// Tipo de cena reconhecido.
    public var scene: [SceneCategory]?
    /// Fração das suas fotos parecidas que você deixou em P&B.
    public var monochromeLikelihood: Double?
    /// Motivo da versão em uso, quando você trocou para uma alternativa.
    public var activeAlternative: EditAlternative.Reason?

    public init(presetID: String?, settings: DevelopSettings, source: Source, referenceFiles: [String] = [], method: PredictionMethod? = nil, confidence: Double? = nil, denoiseSuggested: Bool? = nil, notes: [PlanNote]? = nil, alternatives: [EditAlternative]? = nil, needsReview: Bool? = nil, scene: [SceneCategory]? = nil, monochromeLikelihood: Double? = nil) {
        self.presetID = presetID
        self.settings = settings
        self.source = source
        self.referenceFiles = referenceFiles
        self.method = method
        self.confidence = confidence
        self.denoiseSuggested = denoiseSuggested
        self.notes = notes
        self.alternatives = alternatives
        self.needsReview = needsReview
        self.scene = scene
        self.monochromeLikelihood = monochromeLikelihood
    }

    public var isMonochrome: Bool { Monochrome.isMonochrome(settings) }

    /// Sugestões de versões para testar (sem contar a versão anterior guardada).
    public var suggestions: [EditAlternative] { (alternatives ?? []).filter(\.isSuggestion) }
    public var hasSuggestions: Bool { alternatives?.contains(where: \.isSuggestion) ?? false }

    func has(_ note: PlanNote) -> Bool { notes?.contains(note) ?? false }

    mutating func add(_ note: PlanNote) {
        var list = notes ?? []
        if !list.contains(note) { list.append(note) }
        notes = list
    }

    mutating func add(_ alternative: EditAlternative, limit: Int = 3) {
        var list = alternatives ?? []
        guard !list.contains(where: { $0.id == alternative.id }), alternative.settings != settings else { return }
        list.append(alternative)
        alternatives = Array(list.prefix(limit))
    }

    /// Passa a usar uma alternativa; a versão atual fica guardada como alternativa.
    @discardableResult
    public mutating func useAlternative(_ id: String) -> Bool {
        guard var list = alternatives, let index = list.firstIndex(where: { $0.id == id }) else { return false }
        let chosen = list.remove(at: index)
        let current = EditAlternative(reason: activeAlternative ?? .original, presetID: presetID, settings: settings, confidence: confidence)
        list.insert(current, at: 0)
        settings = chosen.settings
        presetID = chosen.presetID
        activeAlternative = chosen.reason == .original ? nil : chosen.reason
        alternatives = list
        return true
    }
}

extension EditPlan {
    enum CodingKeys: String, CodingKey {
        case presetID, settings, source, referenceFiles, method, confidence, denoiseSuggested, notes, alternatives, needsReview
        case scene, monochromeLikelihood, activeAlternative
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            presetID: c.optional(.presetID),
            settings: try c.decode(DevelopSettings.self, forKey: .settings),
            source: c.value(.source, or: .preset),
            referenceFiles: c.items(.referenceFiles) ?? [],
            method: c.optional(.method),
            confidence: c.optional(.confidence),
            denoiseSuggested: c.optional(.denoiseSuggested),
            notes: c.items(.notes),
            alternatives: c.items(.alternatives),
            needsReview: c.optional(.needsReview),
            scene: c.items(.scene),
            monochromeLikelihood: c.optional(.monochromeLikelihood)
        )
        activeAlternative = c.optional(.activeAlternative)
    }
}

/// Uma foto de exemplo parecida com a foto nova, com o peso da semelhança.
public struct Neighbor: Sendable {
    public let example: ExampleRecord
    /// Peso para o estilo (preset, cor, ajustes): semelhança, recência, estilo, evento.
    public let weight: Double
    /// Peso para a luz (balanço de branco): o estilo quase não importa.
    public let lightWeight: Double

    public init(example: ExampleRecord, weight: Double, lightWeight: Double? = nil) {
        self.example = example
        self.weight = weight
        self.lightWeight = lightWeight ?? weight
    }
}

/// Escolhe o preset e calcula os ajustes de cada foto.
///
/// Três maneiras de usar as fotos que você já editou:
/// - **semelhança**: procura as fotos mais parecidas e repete o que você fez nelas;
/// - **modelo**: um modelo treinado no Mac prevê preset e ajustes;
/// - **combinado**: a média dos dois.
/// No modo automático, usa o que acertou mais na última avaliação.
///
/// Depois vêm as conferências: exposição pelo assunto com proteções, regras
/// de cena (bastidores em P&B), segunda opinião do outro método e, no evento
/// inteiro, o mesmo preset para as fotos da mesma cena.
public struct EditPlanner {
    public let presets: [LightroomPreset]
    public let examples: [ExampleRecord]
    public let settings: EditingSettings
    public let model: TrainedModel?
    /// Melhor método segundo a última avaliação (usado no modo automático).
    public let preferredMethod: PredictionMethod?
    /// Preset P&B usado pelas regras e pelo aprendizado.
    public let monochromePreset: LightroomPreset?
    let presetsByID: [String: LightroomPreset]
    /// Cena de cada exemplo com a análise nova (calculada uma vez).
    let exampleScenes: [String: SceneAssessment]
    /// Correção por câmera, lente e luz sobre a previsão das fotos parecidas.
    public let corrector: ResidualCorrector?
    /// Estilos, preferência pelo recente e evento.
    public let context: PlanningContext
    /// Quão típico é cada exemplo (edições fora do padrão pesam menos).
    let typicality: [String: Double]

    public init(presets: [LightroomPreset], examples: [ExampleRecord], settings: EditingSettings, model: TrainedModel? = nil, preferredMethod: PredictionMethod? = nil, corrector: ResidualCorrector? = nil, context: PlanningContext = .neutral, typicality: [String: Double]? = nil) {
        self.context = context
        self.typicality = typicality ?? ExampleWeighting.typicality(examples)
        self.presets = presets
        // Exemplos lidos antes de os presets serem importados (ou com um
        // preset que saiu do perfil) ganham o preset que combina com eles.
        self.examples = PresetMatcher.rematch(examples, presets: presets)
        self.settings = settings
        self.model = model
        self.preferredMethod = preferredMethod
        self.corrector = corrector
        presetsByID = Dictionary(presets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        monochromePreset = Monochrome.preferredPreset(presets: presets, examples: examples, configuredID: settings.sceneRules.monochromePresetID)
        var scenes: [String: SceneAssessment] = [:]
        for example in examples where example.sceneLabels != nil {
            scenes[example.id] = SceneClassifier.assess(example.analysis)
        }
        exampleScenes = scenes
    }

    /// Cena de um exemplo (da memória, quando possível).
    func cachedScene(_ example: ExampleRecord) -> SceneAssessment {
        exampleScenes[example.id] ?? SceneClassifier.assess(example.analysis)
    }

    var defaultPreset: LightroomPreset? {
        settings.defaultPresetID.flatMap { presetsByID[$0] }
    }

    public var canUseExamples: Bool {
        settings.learnFromExamples && examples.count >= max(1, settings.minimumExamples)
    }

    /// Método efetivo (resolvendo o automático e a falta de modelo).
    public var resolvedMethod: PredictionMethod {
        var method = settings.method
        if method == .automatic { method = preferredMethod ?? .neighbors }
        if method == .automatic { method = .neighbors }
        if (method == .model || method == .combined) && model == nil { method = .neighbors }
        return method
    }

    /// Planeja uma foto.
    /// - Parameters:
    ///   - forcedPresetID: usa este preset (conferência de consistência da cena).
    ///   - forcedMonochrome: força P&B (true) ou cor (false).
    public func plan(for photo: PhotoAnalysis, batch: BatchStats, forcedPresetID: String? = nil, forcedMonochrome requested: Bool? = nil) -> EditPlan {
        guard settings.enabled else { return EditPlan(presetID: nil, settings: .empty, source: .none) }
        // Evento sem preto e branco: tudo colorido.
        let forcedMonochrome = context.allowMonochrome ? requested : false
        let useExamples = canUseExamples && photo.featurePrint != nil
        let nearby = useExamples ? neighbors(of: photo) : []
        var plan: EditPlan
        let template = forcedPresetID == nil && requested == nil
            ? eventTemplate(for: photo).flatMap { context.allowMonochrome || !Monochrome.isMonochrome($0.settings) ? $0 : nil }
            : nil
        if let template {
            plan = planFromTemplate(photo, template: template)
        } else if useExamples, let learned = planFromExamples(photo, method: resolvedMethod, neighbors: nearby, forcedPresetID: forcedPresetID, forcedMonochrome: forcedMonochrome) {
            plan = learned
        } else {
            plan = planFromPreset(photo, batch: batch, forcedPresetID: forcedPresetID)
        }
        if template == nil {
            applyScene(&plan, photo: photo, neighbors: nearby, forcedMonochrome: forcedMonochrome)
            applyIntensity(&plan, neighbors: nearby)
        }
        applyFraming(&plan, photo: photo, template: template, neighbors: nearby)
        if !context.allowMonochrome { removeMonochrome(&plan) }
        return plan
    }

    /// Evento sem preto e branco: a edição fica colorida e as sugestões de
    /// P&B saem.
    func removeMonochrome(_ plan: inout EditPlan) {
        if plan.isMonochrome {
            if let color = plan.alternatives?.first(where: { !$0.isMonochrome && $0.reason == .colorVersion }) {
                plan.presetID = color.presetID
                plan.settings = color.settings
            } else {
                let current = plan.presetID.flatMap { presetsByID[$0] }
                let color = defaultPreset.flatMap { Monochrome.isMonochrome($0) ? nil : $0 } ?? presets.first { !Monochrome.isMonochrome($0) }
                if let color {
                    plan.settings = PresetTransfer.apply(plan.settings, from: current, to: color)
                    plan.presetID = color.id
                }
                if Monochrome.isMonochrome(plan.settings) { plan.settings.values["ConvertToGrayscale"] = "False" }
            }
        }
        plan.alternatives = plan.alternatives?.filter { !$0.isMonochrome }
        if plan.alternatives?.isEmpty == true { plan.alternatives = nil }
        let monochromeNotes: Set<PlanNote> = [.backstageMonochrome, .strangeColorMonochrome, .learnedMonochrome]
        plan.notes = plan.notes?.filter { !monochromeNotes.contains($0) }
        if plan.notes?.isEmpty == true { plan.notes = nil }
    }

    // MARK: - Intensidade

    /// Mais natural: leva o visual em direção ao neutro. As edições que já
    /// vieram de eventos naturais não são suavizadas de novo (o que importa é
    /// a intensidade final, não a do perfil vezes a do evento).
    func applyIntensity(_ plan: inout EditPlan, neighbors nearby: [Neighbor]) {
        let target = context.intensity.factor
        guard target < 1, !plan.settings.isEmpty else { return }
        let look = nearby.filter { $0.weight > 0 }
        let total = look.reduce(0.0) { $0 + $1.weight }
        var learned = 1.0
        if plan.source == .examples, total > 0 {
            learned = look.reduce(0.0) { $0 + StyleIntensity.factor(of: $1.example) * $1.weight } / total
        }
        let effective = min(1, target / max(learned, 0.01))
        guard effective < 0.99 else { return }
        StyleIntensity.scale(&plan.settings, by: effective)
        if var alternatives = plan.alternatives {
            for index in alternatives.indices { StyleIntensity.scale(&alternatives[index].settings, by: effective) }
            plan.alternatives = alternatives
        }
        plan.add(.softened)
    }

    // MARK: - Edições deste evento

    /// Distância entre "impressões digitais" até a qual duas fotos são a mesma cena.
    public static let sameSceneDistance = 0.75

    /// A sua edição deste evento numa foto da mesma cena (a mais parecida).
    func eventTemplate(for photo: PhotoAnalysis) -> ExampleRecord? {
        guard settings.copyEventEdits, let event = context.eventID, let print = photo.featurePrint else { return nil }
        let photoStyle = context.styleBook.isActive ? context.styleID(of: photo) : nil
        var best: (ExampleRecord, Double)?
        for example in examples where example.sessionID == event {
            if let photoStyle, context.styleID(of: example) != photoStyle { continue }
            let distance = Stats.euclideanDistance(print, example.featurePrint)
            guard distance <= Self.sameSceneDistance else { continue }
            if distance < (best?.1 ?? .infinity) { best = (example, distance) }
        }
        return best?.0
    }

    /// Copia a sua edição da mesma cena e ajusta só a exposição (pela luz do
    /// rosto/assunto) e o balanço de branco (pela câmera).
    func planFromTemplate(_ photo: PhotoAnalysis, template: ExampleRecord) -> EditPlan {
        // A edição da cena: só o que pode ir de uma foto para outra.
        var result = template.settings.portable()

        // Exposição: a mesma luz no rosto que você deixou na foto editada.
        let baseEV = template.settings.double("Exposure2012") ?? 0
        var shift = 0.0
        // As duas com a luz medida do mesmo jeito (no RAW, ou as duas na prévia JPEG).
        let sameMetering = ((photo.meteringVersion ?? 0) >= 2) == ((template.meteringVersion ?? 0) >= 2)
        if sameMetering, let a = template.subject?.keyLinear, let b = photo.subject?.keyLinear, a > 0, b > 0 {
            shift = Stats.clamp(log2(a / b), -1.5, 1.5)
        } else {
            let a = ExposureStats.linear(template.meanLuma), b = photo.exposure.linearLuma
            if a > 0, b > 0 { shift = Stats.clamp(log2(a / b), -1, 1) }
        }
        result.setNumber("Exposure2012", Stats.clamp(((baseEV + shift) * 20).rounded() / 20, -5, 5))

        // Balanço de branco: o mesmo desvio em relação à câmera.
        if let miredShift = template.miredShift, let asShot = photo.asShotTemperature, asShot > 0 {
            result.values["WhiteBalance"] = "Custom"
            result.setNumber("Temperature", Stats.clamp((Stats.kelvin(fromMired: Stats.mired(asShot) + miredShift) / 50).rounded() * 50, 2000, 50000))
            if let tint = template.settings.double("Tint"), let templateTint = template.asShotTint, let photoTint = photo.asShotTint {
                result.setNumber("Tint", Stats.clamp((photoTint + tint - templateTint).rounded(), -150, 150))
            }
        }
        finalize(&result)
        return EditPlan(
            presetID: template.presetID,
            settings: result,
            source: .examples,
            referenceFiles: [template.fileName],
            method: .neighbors,
            confidence: 1,
            denoiseSuggested: settings.suggestDenoise ? template.usedDenoise : nil,
            notes: [.eventTemplate],
            monochromeLikelihood: template.isMonochrome ? 1 : 0
        )
    }

    // MARK: - Recorte

    func applyFraming(_ plan: inout EditPlan, photo: PhotoAnalysis, template: ExampleRecord?, neighbors nearby: [Neighbor]) {
        guard !plan.settings.isEmpty else { return }
        Framing.disableUpright(in: &plan.settings)
        // O app nunca gira a foto (o "endireitar" da 0.7 saiu).
        if plan.settings.double("CropAngle").map({ abs($0) > 0.001 }) ?? false {
            plan.settings.values["CropAngle"] = "0"
        }
        guard settings.cropping == .frame else { return }
        // O recorte da sua edição da mesma cena; senão, da foto parecida de maior peso que você recortou.
        let source = (template.flatMap { Framing.crop(of: $0) != nil ? $0 : nil })
            ?? nearby.filter { $0.weight > 0 && Framing.crop(of: $0.example) != nil }.max(by: { $0.weight < $1.weight })?.example
        if let source, let framed = Framing.frame(photo, like: source) {
            Framing.apply(Framing.CropBox(rect: framed.rect), orientation: photo.orientation, to: &plan.settings)
            plan.add(.framed)
        }
    }

    /// Planeja o evento inteiro e confere a consistência: fotos da mesma cena
    /// ficam com o mesmo preset (e todas coloridas ou todas em P&B) quando a
    /// maioria delas concorda.
    public func planAll(_ photos: [PhotoAnalysis], batch: BatchStats? = nil, groups: [[String]]? = nil) -> [String: EditPlan] {
        let eventBatch = batch ?? BatchStats(photos: photos)
        let groups = groups ?? Self.sceneGroups(photos)
        let byID = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Uniformização por cena (4 fotos ou mais), misturada com o evento.
        var batches: [String: BatchStats] = [:]
        for group in groups where group.count >= 4 {
            let scene = eventBatch.scene(group.compactMap { byID[$0] })
            for id in group { batches[id] = scene }
        }
        func sceneBatch(_ id: String) -> BatchStats { batches[id] ?? eventBatch }

        var plans: [String: EditPlan] = [:]
        for photo in photos { plans[photo.id] = plan(for: photo, batch: sceneBatch(photo.id)) }
        guard settings.enabled, settings.consistentScenes else { return plans }

        for group in groups where group.count >= 2 {
            // Fotos que copiam a sua edição deste evento já estão como você quer.
            let members = group.compactMap { id -> (PhotoAnalysis, EditPlan)? in
                guard let photo = byID[id], let plan = plans[id], plan.source != .none, !plan.has(.eventTemplate) else { return nil }
                return (photo, plan)
            }
            guard members.count >= 2 else { continue }

            // 1. Cor ou P&B: só unifica com maioria clara (2/3).
            let monoShare = Double(members.filter { $0.1.isMonochrome }.count) / Double(members.count)
            let wantMono: Bool? = monoShare >= 0.67 ? true : (monoShare <= 0.33 ? false : nil)

            // 2. Preset: maioria ponderada pela confiança, entre as que já concordam na cor.
            var weights: [String: Double] = [:]
            var total = 0.0
            for (_, plan) in members where wantMono == nil || plan.isMonochrome == wantMono {
                guard let id = plan.presetID else { continue }
                let weight = plan.confidence ?? 0.5
                weights[id, default: 0] += weight
                total += weight
            }
            let majority: String? = {
                guard total > 0, let best = weights.max(by: { $0.value < $1.value }), best.value / total >= 0.6 else { return nil }
                return best.key
            }()

            for (photo, plan) in members {
                // Uma escolha manual ou a versão trocada pelo usuário não é desfeita aqui.
                guard plan.activeAlternative == nil else { continue }
                // Quem ficou em P&B pelo próprio conteúdo (bastidores, cor estranha)
                // vota, mas não é mudado pela maioria.
                guard !plan.has(.backstageMonochrome), !plan.has(.strangeColorMonochrome) else { continue }
                let monoMismatch = wantMono.map { $0 != plan.isMonochrome } ?? false
                let sameColorClass = wantMono == nil || plan.isMonochrome == wantMono
                let presetMismatch = majority != nil && sameColorClass && plan.presetID != majority
                guard monoMismatch || presetMismatch else { continue }
                var replanned = self.plan(for: photo, batch: sceneBatch(photo.id), forcedPresetID: monoMismatch ? nil : majority, forcedMonochrome: wantMono)
                if replanned.presetID != plan.presetID || replanned.isMonochrome != plan.isMonochrome {
                    replanned.add(.sceneConsistency)
                    // A escolha individual vira sugestão.
                    replanned.add(EditAlternative(reason: plan.isMonochrome ? .learnedMonochrome : .otherPreset, presetID: plan.presetID, settings: plan.settings, confidence: plan.confidence))
                }
                plans[photo.id] = replanned
            }
        }

        // Temperatura consistente: fotos da mesma cena com a mesma luz não
        // ficam cada uma de um jeito (plateia com luz mista confunde a câmera).
        for group in groups where group.count >= 3 {
            let members = group.filter { plans[$0]?.settings.double("Temperature") != nil && plans[$0]?.activeAlternative == nil }
            guard members.count >= 3 else { continue }
            let mireds = members.compactMap { plans[$0]?.settings.double("Temperature") }.map(Stats.mired)
            let median = Stats.median(mireds)
            for id in members {
                guard var plan = plans[id], let temperature = plan.settings.double("Temperature") else { continue }
                let mired = Stats.mired(temperature)
                // Luz bem diferente (outra parte do palco): deixa como está.
                guard abs(mired - median) >= 4, abs(mired - median) <= 45 else { continue }
                let aligned = Stats.kelvin(fromMired: mired + 0.6 * (median - mired))
                plan.settings.setNumber("Temperature", Stats.clamp((aligned / 50).rounded() * 50, 2000, 50000))
                plan.add(.consistentWhiteBalance)
                plans[id] = plan
            }
        }
        return plans
    }

    /// Cenas: fotos seguidas (até 45 s entre uma e outra) e parecidas.
    public static func sceneGroups(_ photos: [PhotoAnalysis]) -> [[String]] {
        SequenceGrouper.group(photos, maxGapSeconds: 45, maxDistance: 0.75)
    }

    // MARK: - Modo preset (sem exemplos)

    func planFromPreset(_ photo: PhotoAnalysis, batch: BatchStats, forcedPresetID: String? = nil) -> EditPlan {
        let preset = forcedPresetID.flatMap { presetsByID[$0] } ?? defaultPreset
        var result = (preset?.settings ?? .empty).removingProcessedPixels()
        var notes: [PlanNote] = []

        if settings.harmonizeExposure, let decision = harmonizedExposure(photo, batch: batch, base: result.double("Exposure2012") ?? 0) {
            let base = result.double("Exposure2012") ?? 0
            let rounded = ((base + decision.shift) * 20).rounded() / 20 // passos de 0,05 EV
            if abs(rounded - base) >= 0.05 {
                result.setNumber("Exposure2012", rounded)
                notes += decision.notes
            } else {
                notes += decision.notes.filter { $0 != .exposureFromSubject }
            }
            if decision.blacksShift < 0 {
                result.setNumber("Blacks2012", Stats.clamp((result.double("Blacks2012") ?? 0) + decision.blacksShift, -100, 100))
            }
        }

        let presetFixesWhiteBalance = result.values["WhiteBalance"] == "Custom" && result.values["Temperature"] != nil
        if settings.harmonizeWhiteBalance, !presetFixesWhiteBalance,
           let target = batch.medianAsShotMired, let asShot = photo.asShotTemperature {
            let current = Stats.mired(asShot)
            let mired = current + (target - current) * Stats.clamp(settings.whiteBalanceStrength, 0, 1)
            result.values["WhiteBalance"] = "Custom"
            result.setNumber("Temperature", (Stats.kelvin(fromMired: mired) / 50).rounded() * 50)
            if let tint = photo.asShotTint { result.setNumber("Tint", tint.rounded()) }
        }

        finalize(&result)
        let source: EditPlan.Source = result.isEmpty ? .none : .preset
        return EditPlan(presetID: preset?.id, settings: result, source: source, notes: notes.isEmpty ? nil : notes)
    }

    /// Correção de exposição em direção ao típico do evento, medida pelo
    /// assunto quando possível, com as proteções.
    func harmonizedExposure(_ photo: PhotoAnalysis, batch: BatchStats, base: Double) -> ExposureDecision? {
        let bySubject = settings.exposureBySubject && photo.subject != nil && batch.medianKeyLinear != nil
        let key = ExposureMeter.keyLinear(photo, bySubject: bySubject)
        let target = bySubject ? ExposureMeter.subjectTarget(batch.medianKeyLinear!) : batch.medianLinearLuma
        guard target > 0, key > 0 else { return nil }
        let shift = Stats.clamp(log2(target / key) * settings.exposureStrength, -settings.maxExposureShift, settings.maxExposureShift)
        var decision = ExposureGuard.apply(shift: shift, base: base, photo: photo, settings: settings)
        if bySubject, abs(decision.shift) >= 0.05 { decision.notes.insert(.exposureFromSubject, at: 0) }
        return decision
    }

    // MARK: - Aprendizado

    func planFromExamples(_ photo: PhotoAnalysis, method: PredictionMethod, neighbors injected: [Neighbor]? = nil, forcedPresetID: String? = nil, forcedMonochrome: Bool? = nil) -> EditPlan? {
        let nearby = injected ?? neighbors(of: photo)
        let byNeighbors = { neighborPrediction(photo, neighbors: nearby, forcedPresetID: forcedPresetID, forcedMonochrome: forcedMonochrome) }
        let byModel = { modelPrediction(photo, forcedPresetID: forcedPresetID, forcedMonochrome: forcedMonochrome) }
        let check = settings.doubleCheck && forcedPresetID == nil && forcedMonochrome == nil

        var prediction: EditPrediction?
        var opinions: [EditPrediction] = []
        switch method {
        case .model:
            if let fromModel = byModel() {
                prediction = fromModel
                if check, let other = byNeighbors() { opinions = [other] }
            } else {
                prediction = byNeighbors()
            }
        case .combined:
            let fromNeighbors = byNeighbors()
            let fromModel = byModel()
            switch (fromNeighbors, fromModel) {
            case let (a?, b?):
                prediction = EditPrediction.blend(a, b)
                if check { opinions = [a, b] }
            case let (a?, nil): prediction = a
            case let (nil, b?): prediction = b
            default: prediction = nil
            }
        case .neighbors, .automatic:
            prediction = byNeighbors()
            if check, model != nil, let other = byModel() { opinions = [other] }
        }
        guard let prediction else { return nil }
        var plan = compose(prediction, method: method, photo: photo, forcedMonochrome: forcedMonochrome)
        // Correção aprendida (câmera, lente, luz) sobre a previsão das fotos parecidas.
        if let corrector, method == .neighbors || method == .automatic {
            Self.apply(corrector.corrections(for: photo), to: &plan, photo: photo)
        }
        if check { doubleCheck(&plan, prediction: prediction, opinions: opinions, photo: photo, method: method) }
        return plan
    }

    /// Soma correções aos ajustes do plano ("Temperature" em mired).
    public static func apply(_ corrections: [String: Double], to plan: inout EditPlan, photo: PhotoAnalysis) {
        guard !corrections.isEmpty, !plan.settings.isEmpty else { return }
        var settings = plan.settings
        var changed = false
        for (key, delta) in corrections.sorted(by: { $0.key < $1.key }) where delta.isFinite {
            switch key {
            case "Temperature":
                guard abs(delta) >= 2, let current = settings.double("Temperature") ?? photo.asShotTemperature else { continue }
                let kelvin = Stats.kelvin(fromMired: Stats.mired(current) + delta)
                settings.values["WhiteBalance"] = "Custom"
                settings.setNumber("Temperature", Stats.clamp((kelvin / 50).rounded() * 50, 2000, 50000))
                if settings.values["Tint"] == nil, let tint = photo.asShotTint { settings.setNumber("Tint", tint.rounded()) }
            case "Tint":
                guard abs(delta) >= 1, let current = settings.double("Tint") ?? photo.asShotTint else { continue }
                settings.setNumber("Tint", Stats.clamp((current + delta).rounded(), -150, 150))
            case "Exposure2012":
                guard abs(delta) >= 0.05 else { continue }
                let current = settings.double(key) ?? 0
                settings.setNumber(key, Stats.clamp(((current + delta) * 20).rounded() / 20, -5, 5))
            default:
                guard abs(delta) >= 1 else { continue }
                let current = settings.double(key) ?? ResidualCorrector.defaultValue(key)
                let upper: Double = key == "Sharpness" ? 150 : 100
                let lower: Double = key == "Sharpness" ? 0 : -100
                settings.setNumber(key, Stats.clamp((current + delta).rounded(), lower, upper))
            }
            changed = true
        }
        if changed {
            plan.settings = settings
            plan.add(.learnedCorrection)
        }
    }

    /// Segunda opinião: o outro método (ou o segundo preset mais votado).
    func doubleCheck(_ plan: inout EditPlan, prediction: EditPrediction, opinions: [EditPrediction], photo: PhotoAnalysis, method: PredictionMethod) {
        var disagree = false
        for opinion in opinions {
            let other = compose(opinion, method: method, photo: photo, forcedMonochrome: nil)
            if other.presetID != plan.presetID || other.isMonochrome != plan.isMonochrome {
                disagree = true
                plan.add(EditAlternative(reason: other.isMonochrome && !plan.isMonochrome ? .learnedMonochrome : .otherPreset, presetID: other.presetID, settings: other.settings, confidence: other.confidence))
            }
        }
        if opinions.isEmpty, let current = plan.presetID, let top = prediction.presetScores[current] {
            // Sem segundo método: o vice, se a votação foi apertada.
            let runnerUp = prediction.presetScores
                .filter { $0.key != current && presetsByID[$0.key] != nil }
                .max(by: { $0.value < $1.value })
            if let runnerUp, runnerUp.value >= 0.3, top - runnerUp.value < 0.25, let target = presetsByID[runnerUp.key] {
                var settings = PresetTransfer.apply(plan.settings, from: presetsByID[current], to: target)
                finalize(&settings)
                plan.add(EditAlternative(reason: Monochrome.isMonochrome(target) && !plan.isMonochrome ? .learnedMonochrome : .otherPreset, presetID: target.id, settings: settings, confidence: runnerUp.value))
            }
        }
        if disagree {
            plan.needsReview = true
            plan.add(.methodsDisagree)
        }
        if let confidence = plan.confidence, confidence < 0.45 {
            plan.needsReview = true
            plan.add(.lowConfidence)
        }
    }

    // MARK: Semelhança (vizinhos mais próximos)

    /// - Parameters:
    ///   - photoScene, exampleScene: cenas já calculadas (evita recalcular em laços grandes).
    public func distance(_ photo: PhotoAnalysis, _ example: ExampleRecord, featureDistance: Double? = nil, photoScene: SceneAssessment? = nil, exampleScene: SceneAssessment? = nil) -> Double {
        let weights = settings.neighborWeights
        var distance = featureDistance ?? photo.featurePrint.map { Stats.euclideanDistance($0, example.featurePrint) } ?? .infinity
        if let iso = photo.iso, let exampleISO = example.iso, iso > 0, exampleISO > 0 {
            distance += weights.iso * abs(log2(iso / exampleISO))
        }
        distance += weights.luma * abs(photo.exposure.meanLuma - example.meanLuma)
        if let a = photo.asShotTemperature, let b = example.asShotTemperature {
            distance += weights.whiteBalance * abs(Stats.mired(a) - Stats.mired(b))
        }
        if weights.subject > 0, let a = photo.subject, let b = example.subject {
            distance += weights.subject * (abs(a.keyLuma - b.keyLuma) + 0.5 * abs(a.backgroundLuma - b.backgroundLuma))
        }
        if weights.color > 0, let a = photo.color, let b = example.color {
            distance += weights.color * (abs(a.saturation - b.saturation) * 2 + abs(a.strangeColorScore - b.strangeColorScore))
        }
        if weights.scene > 0, photo.sceneLabels != nil, example.sceneLabels != nil {
            let a = photoScene ?? SceneClassifier.assess(photo)
            let b = exampleScene ?? cachedScene(example)
            distance += weights.scene * (abs(a.backstage - b.backstage) + 0.5 * abs(a.stage - b.stage))
        }
        return distance
    }

    public func neighbors(of photo: PhotoAnalysis) -> [Neighbor] {
        guard photo.featurePrint != nil else { return [] }
        let photoScene = photo.sceneLabels != nil ? SceneClassifier.assess(photo) : nil
        let scored = examples.map { ($0, distance(photo, $0, photoScene: photoScene)) }
        return weightedNearest(scored, photo: photo, k: settings.neighborWeights.neighbors)
    }

    static func nearest(_ scored: [(ExampleRecord, Double)], k: Int) -> [Neighbor] {
        let count = max(1, k)
        return scored
            .filter { $0.1.isFinite }
            .sorted { $0.1 < $1.1 }
            .prefix(count)
            .map { Neighbor(example: $0.0, weight: 1 / ($0.1 + 0.05)) }
    }

    /// As fotos parecidas, pesadas também pelo que importa além da semelhança:
    /// - recência: edições recentes pesam mais (nenhuma deixa de contar);
    /// - estilo: no estilo da foto, pesam as edições do mesmo estilo; na luz, todas;
    /// - evento: as suas correções no mesmo evento valem mais;
    /// - edições fora do padrão pesam menos.
    /// Entre as mais parecidas (até 4× k), ficam as de maior peso: uma foto
    /// parecida e recente ganha de uma um pouco mais parecida e antiga.
    func weightedNearest(_ scored: [(ExampleRecord, Double)], photo: PhotoAnalysis, k: Int) -> [Neighbor] {
        let count = max(1, k)
        let candidates = scored
            .filter { $0.1.isFinite }
            .sorted { $0.1 < $1.1 }
            .prefix(count * 4)
        let photoStyle = context.styleBook.isActive ? context.styleID(of: photo) : nil
        var weighted: [Neighbor] = []
        weighted.reserveCapacity(candidates.count)
        for (example, distance) in candidates {
            let similarity = 1 / (distance + 0.05)
            var common = ExampleWeighting.recency(example, context: context) * (typicality[example.id] ?? 1)
            if let event = context.eventID, example.sessionID == event { common *= ExampleWeighting.sameEventBoost }
            var look = common
            let light = common
            var lightWeight = light
            if let photoStyle, context.styleID(of: example) != photoStyle {
                look *= ExampleWeighting.otherStyleForLook
                lightWeight *= ExampleWeighting.otherStyleForLight
            }
            // Natural × carregado: as edições da mesma intensidade mandam no visual.
            if (example.intensity ?? .full) != context.intensity { look *= ExampleWeighting.otherIntensity }
            weighted.append(Neighbor(example: example, weight: similarity * look, lightWeight: similarity * lightWeight))
        }
        // k vizinhos para o estilo; quem só entra pela luz vem junto, com peso de estilo baixo.
        let byLook = weighted.sorted { $0.weight > $1.weight }.prefix(count)
        let lookIDs = Set(byLook.map(\.example.id))
        let byLight = weighted.sorted { $0.lightWeight > $1.lightWeight }.prefix(count).filter { !lookIDs.contains($0.example.id) }
        return Array(byLook) + byLight.map { Neighbor(example: $0.example, weight: 0, lightWeight: $0.lightWeight) }
    }

    func neighborPrediction(_ photo: PhotoAnalysis, neighbors nearby: [Neighbor], forcedPresetID: String? = nil, forcedMonochrome: Bool? = nil) -> EditPrediction? {
        // Vizinhos só de luz (peso 0 no estilo) ficam para o balanço de branco.
        let lightOnly = nearby
        let nearby = nearby.filter { $0.weight > 0 }
        guard !nearby.isEmpty else { return nil }
        let totalWeight = nearby.reduce(0.0) { $0 + $1.weight }

        // 0. Preto e branco: quanto você usou P&B nas fotos parecidas.
        let monochrome = nearby.reduce(0.0) { $0 + ($1.example.isMonochrome ? $1.weight : 0) } / totalWeight
        let forcedPreset = forcedPresetID.flatMap { presetsByID[$0] }
        let wantMono = forcedMonochrome ?? forcedPreset.map(Monochrome.isMonochrome) ?? (monochrome >= 0.5)
        var pool = nearby.filter { $0.example.isMonochrome == wantMono }
        if pool.isEmpty { pool = nearby }
        let poolWeight = pool.reduce(0.0) { $0 + $1.weight }

        // 1. Preset: voto ponderado dos vizinhos (entre os que concordam no P&B).
        var votes: [String: Double] = [:]
        for neighbor in pool {
            if let id = neighbor.example.presetID { votes[id, default: 0] += neighbor.weight }
        }
        var scores: [String: Double] = [:]
        for (id, vote) in votes { scores[id] = vote / poolWeight }
        var presetID: String?
        if let forcedPreset {
            presetID = forcedPreset.id
        } else if let winner = scores.max(by: { $0.value < $1.value }), winner.value >= 0.4, presetsByID[winner.key] != nil {
            presetID = winner.key
        }
        // Nenhum preset venceu a votação (exemplos sem preset reconhecido):
        // o preset do perfil mais parecido com o que você fez nessas fotos.
        if presetID == nil { presetID = closestPreset(to: pool, monochrome: wantMono)?.id }
        if presetID == nil { presetID = defaultPreset?.id }
        // Foto colorida não fica com um preset P&B (o perfil P&B do preset
        // deixaria a foto cinza mesmo desligando o P&B).
        if forcedPreset == nil, !wantMono, let id = presetID, let chosen = presetsByID[id], Monochrome.isMonochrome(chosen),
           let color = closestPreset(to: pool, monochrome: false) ?? presets.first(where: { !Monochrome.isMonochrome($0) }) {
            presetID = color.id
        }
        let preset = presetID.flatMap { presetsByID[$0] }

        // Vizinhos que usaram o mesmo preset descrevem melhor os retoques.
        let relevant: [Neighbor] = {
            guard let id = preset?.id else { return pool }
            let same = pool.filter { $0.example.presetID == id }
            return same.count >= 2 ? same : pool
        }()
        // Sem preset: parte da edição da foto mais parecida, mas nunca com as
        // máscaras, o desfoque de lente ou os retoques dela (são daquela foto).
        let base = preset?.settings ?? relevant[0].example.settings.portable()

        // 2. Ajustes numéricos: média ponderada do que você fez nas fotos parecidas.
        let skip: Set<String> = ["Version", "ProcessVersion", "CompatibleVersion", "Temperature", "Tint"]
        var keys = Set<String>()
        for neighbor in relevant {
            for (key, value) in neighbor.example.settings.values where !skip.contains(key) && DevelopCatalog.isPortable(key) && DevelopSettings.parseNumber(value) != nil {
                keys.insert(key)
            }
        }
        var values: [String: Double] = [:]
        let relevantWeight = relevant.reduce(0.0) { $0 + $1.weight }
        for key in keys {
            let baseValue = base.double(key) ?? 0
            // Ajuste que o preset não tem (um recurso novo do Lightroom, por
            // exemplo): entra se a maior parte das fotos parecidas (pesando as
            // recentes) usou, com a média de quem usou.
            if base.values[key] == nil {
                let users = relevant.filter { $0.example.settings.values[key] != nil }
                let share = users.reduce(0.0) { $0 + $1.weight } / max(relevantWeight, 1e-9)
                guard share >= 0.5 else { continue }
                var sum = 0.0, weight = 0.0
                for neighbor in users {
                    guard let value = neighbor.example.settings.double(key) else { continue }
                    sum += value * neighbor.weight
                    weight += neighbor.weight
                }
                if weight > 0 { values[key] = sum / weight }
                continue
            }
            var sum = 0.0, weight = 0.0
            for neighbor in relevant {
                guard let value = transferredValue(neighbor.example, key: key, chosen: preset, base: baseValue) else { continue }
                sum += value * neighbor.weight
                weight += neighbor.weight
            }
            if weight > 0 { values[key] = sum / weight }
        }
        let extras = newFeatures(relevant, base: base)

        // 2b. Exposição adaptada à luz do assunto desta foto: deixa o rosto tão
        // claro quanto você deixou nas fotos parecidas, em vez de repetir o EV.
        var notes: [PlanNote] = []
        var blacksShift = 0.0
        let alpha = Stats.clamp(settings.neighborWeights.exposureAdaptation, 0, 1)
        if alpha > 0, settings.exposureBySubject, let photoSubject = photo.subject {
            let baseEV = base.double("Exposure2012") ?? 0
            let absoluteEV = values["Exposure2012"] ?? baseEV
            var sum = 0.0, weight = 0.0
            for neighbor in relevant {
                guard let exampleSubject = neighbor.example.subject,
                      let ev = transferredValue(neighbor.example, key: "Exposure2012", chosen: preset, base: baseEV) else { continue }
                sum += (ev + log2(exampleSubject.keyLinear / max(photoSubject.keyLinear, 0.0001))) * neighbor.weight
                weight += neighbor.weight
            }
            if weight > 0 {
                let adapted = Stats.clamp(sum / weight, absoluteEV - 2, absoluteEV + 2)
                var final = absoluteEV + alpha * (adapted - absoluteEV)
                if final > absoluteEV {
                    let decision = ExposureGuard.apply(shift: final - absoluteEV, base: absoluteEV, photo: photo, settings: settings)
                    final = absoluteEV + decision.shift
                    blacksShift = decision.blacksShift
                    notes += decision.notes
                }
                if abs(final - absoluteEV) >= 0.05 { notes.insert(.exposureFromSubject, at: 0) }
                values["Exposure2012"] = final
            }
        }

        // 3. Balanço de branco relativo ao "como fotografado" de cada foto.
        var temperature: Double?
        var tint: Double?
        // A luz é a mesma para todos os estilos: usa as fotos coloridas
        // parecidas de qualquer estilo (em P&B a temperatura não diz nada).
        var wbNeighbors = lightOnly.filter { $0.example.miredShift != nil && !$0.example.isMonochrome && $0.lightWeight > 0 }
        if wbNeighbors.isEmpty { wbNeighbors = lightOnly.filter { $0.example.miredShift != nil && $0.lightWeight > 0 } }
        if let photoAsShot = photo.asShotTemperature, photoAsShot > 0, !wbNeighbors.isEmpty {
            // Mediana ponderada: um exemplo com LED maluco não puxa a média.
            let miredShift = Stats.weightedMedian(wbNeighbors.map { ($0.example.miredShift!, $0.lightWeight) })
            temperature = Stats.kelvin(fromMired: Stats.mired(photoAsShot) + miredShift)

            let tintNeighbors = wbNeighbors.filter { $0.example.settings.double("Tint") != nil && $0.example.asShotTint != nil }
            if let photoTint = photo.asShotTint, !tintNeighbors.isEmpty {
                let tintShift = Stats.weightedMedian(tintNeighbors.map { ($0.example.settings.double("Tint")! - $0.example.asShotTint!, $0.lightWeight) })
                tint = photoTint + tintShift
            }
        }

        // 4. Denoise: voto dos vizinhos em que dá para saber.
        var denoise: Double?
        let denoiseKnown = nearby.filter { $0.example.usedDenoise != nil }
        if !denoiseKnown.isEmpty {
            let knownWeight = denoiseKnown.reduce(0.0) { $0 + $1.weight }
            denoise = denoiseKnown.reduce(0.0) { $0 + ($1.example.usedDenoise == true ? $1.weight : 0) } / knownWeight
        }

        return EditPrediction(
            presetID: preset?.id,
            presetScores: scores,
            values: values,
            temperature: temperature,
            tint: tint,
            denoise: denoise,
            fallbackSettings: preset == nil ? base : nil,
            references: relevant.sorted { $0.weight > $1.weight }.prefix(3).map(\.example.fileName),
            monochrome: monochrome,
            notes: notes,
            blacksShift: blacksShift,
            extras: extras
        )
    }

    /// Ajustes que não são números (ou blocos inteiros, como as curvas) que a
    /// maioria das fotos parecidas usa e o preset não tem: vêm do exemplo de
    /// maior peso que os usa. Só entra o que pode ir de uma foto para outra.
    func newFeatures(_ relevant: [Neighbor], base: DevelopSettings) -> DevelopSettings {
        let total = relevant.reduce(0.0) { $0 + $1.weight }
        guard total > 0 else { return .empty }
        let ordered = relevant.sorted { $0.weight > $1.weight }
        var result = DevelopSettings()
        var textKeys = Set<String>()
        for neighbor in relevant {
            for (key, value) in neighbor.example.settings.values where base.values[key] == nil && DevelopSettings.parseNumber(value) == nil {
                textKeys.insert(key)
            }
        }
        for key in textKeys where Self.isStyle(key) {
            let share = relevant.filter { $0.example.settings.values[key] != nil }.reduce(0.0) { $0 + $1.weight } / total
            guard share >= 0.5, let value = ordered.first(where: { $0.example.settings.values[key] != nil })?.example.settings.values[key] else { continue }
            result.values[key] = value
        }
        var elementNames = Set<String>()
        for neighbor in relevant {
            for element in neighbor.example.settings.elements where base.element(element.localName) == nil {
                elementNames.insert(element.localName)
            }
        }
        for name in elementNames where DevelopCatalog.isPortableElement(name) {
            let share = relevant.filter { $0.example.settings.element(name) != nil }.reduce(0.0) { $0 + $1.weight } / total
            guard share >= 0.5, let element = ordered.lazy.compactMap({ $0.example.settings.element(name) }).first else { continue }
            result.elements.append(element)
        }
        return result
    }

    /// Faz parte do estilo (não é versão nem correção de lente)?
    static func isStyle(_ key: String) -> Bool {
        DevelopCatalog.isPortable(key) && !DevelopCatalog.isMetadata(key) && !key.hasPrefix("LensProfile") && key != "ProcessVersion"
    }

    /// O preset do perfil que mais se parece com o que você fez nas fotos
    /// parecidas (pesando pela semelhança), entre os coloridos ou os P&B.
    func closestPreset(to neighbors: [Neighbor], monochrome: Bool) -> LightroomPreset? {
        let candidates = presets.filter { Monochrome.isMonochrome($0) == monochrome }
        guard !candidates.isEmpty, !neighbors.isEmpty else { return nil }
        var best: (LightroomPreset, Double)?
        for preset in candidates {
            var score = 0.0
            for neighbor in neighbors {
                let match = PresetMatcher.signatureMatch(of: preset, in: neighbor.example.settings)
                guard match.compared > 0 else { continue }
                score += neighbor.weight * match.score
            }
            if score > (best?.1 ?? 0) { best = (preset, score) }
        }
        return best?.0
    }

    /// O valor de um ajuste de um exemplo, trazido para o preset escolhido.
    /// - mesmo preset: o valor como está;
    /// - outro preset: só ajustes feitos foto a foto, como diferença em
    ///   relação ao preset daquele exemplo (a "assinatura" do outro preset não vem junto).
    func transferredValue(_ example: ExampleRecord, key: String, chosen: LightroomPreset?, base: Double) -> Double? {
        let own = example.settings.double(key)
        guard let chosen, example.presetID != chosen.id else { return own ?? base }
        guard PresetMatcher.perPhotoKeys.contains(key) else { return nil }
        guard let examplePreset = example.presetID.flatMap({ presetsByID[$0] }) else { return own ?? base }
        let examplePresetValue = examplePreset.settings.double(key) ?? 0
        return base + ((own ?? examplePresetValue) - examplePresetValue)
    }

    // MARK: Modelo treinado

    func modelPrediction(_ photo: PhotoAnalysis, forcedPresetID: String? = nil, forcedMonochrome: Bool? = nil) -> EditPrediction? {
        guard let model, let input = LearningInput(photo) else { return nil }
        return model.predict(input, presets: presets, forcedPresetID: forcedPresetID, forcedMonochrome: forcedMonochrome)
    }

    // MARK: Previsão → ajustes

    func compose(_ prediction: EditPrediction, method: PredictionMethod, photo: PhotoAnalysis, forcedMonochrome: Bool? = nil) -> EditPlan {
        var preset = prediction.presetID.flatMap { presetsByID[$0] }
        var result = (preset?.settings ?? prediction.fallbackSettings ?? defaultPreset?.settings ?? .empty).removingProcessedPixels()

        for (key, predicted) in prediction.values {
            guard predicted.isFinite else { continue }
            let base = result.double(key) ?? 0
            let epsilon = key.hasPrefix("Exposure") ? 0.03 : 0.5
            guard abs(predicted - base) >= epsilon else { continue }
            if key.hasPrefix("Exposure") {
                result.setNumber(key, Stats.clamp((predicted * 20).rounded() / 20, -5, 5))
            } else {
                let decimals = DevelopSettings.decimals(for: key, previous: result[key])
                result.setNumber(key, decimals == 0 ? predicted.rounded() : predicted)
            }
        }
        if let temperature = prediction.temperature, temperature.isFinite {
            result.values["WhiteBalance"] = "Custom"
            result.setNumber("Temperature", Stats.clamp((temperature / 50).rounded() * 50, 2000, 50000))
            if let tint = prediction.tint, tint.isFinite {
                result.setNumber("Tint", Stats.clamp(tint.rounded(), -150, 150))
            }
        }
        if prediction.blacksShift < 0 {
            result.setNumber("Blacks2012", Stats.clamp((result.double("Blacks2012") ?? 0) + prediction.blacksShift, -100, 100))
        }
        // Recursos que você passou a usar e o preset não tem.
        for (key, value) in prediction.extras.values where result.values[key] == nil { result.values[key] = value }
        for element in prediction.extras.elements where result.element(element.localName) == nil { result.elements.append(element) }

        // Preto e branco aprendido com as suas fotos.
        var notes = prediction.notes
        let wantMono = forcedMonochrome ?? ((prediction.monochrome ?? 0) >= 0.5)
        if wantMono, !Monochrome.isMonochrome(result) {
            result = Monochrome.convert(result, from: preset, to: monochromePreset)
            if let monochromePreset { preset = monochromePreset }
            if forcedMonochrome == nil { notes.append(.learnedMonochrome) }
        } else if wantMono, forcedMonochrome == nil {
            notes.append(.learnedMonochrome)
        } else if !wantMono, Monochrome.isMonochrome(result) {
            // Cor pedida, mas o preset escolhido é P&B: volta para o melhor preset colorido.
            let color = prediction.presetScores
                .compactMap { id, score in presetsByID[id].flatMap { Monochrome.isMonochrome($0) ? nil : ($0, score) } }
                .max(by: { $0.1 < $1.1 })?.0 ?? defaultPreset.flatMap { Monochrome.isMonochrome($0) ? nil : $0 }
            if let color {
                result = PresetTransfer.apply(result, from: preset, to: color)
                preset = color
            } else {
                result.values["ConvertToGrayscale"] = "False"
            }
        }

        finalize(&result)
        let suggestDenoise = settings.suggestDenoise ? prediction.denoise.map { $0 >= 0.5 } : nil
        return EditPlan(
            presetID: preset?.id,
            settings: result,
            source: .examples,
            referenceFiles: prediction.references,
            method: method,
            confidence: prediction.confidence,
            denoiseSuggested: suggestDenoise,
            notes: notes.isEmpty ? nil : notes,
            monochromeLikelihood: prediction.monochrome
        )
    }

    // MARK: - Cena: bastidores e cor estranha

    /// Regras de cena e o histórico de cenas parecidas (bastidores em P&B, cor estranha).
    func applyScene(_ plan: inout EditPlan, photo: PhotoAnalysis, neighbors nearby: [Neighbor], forcedMonochrome: Bool?) {
        let scene = SceneClassifier.assess(photo)
        if !scene.categories.isEmpty { plan.scene = scene.categories }
        let rules = settings.sceneRules

        // O que você fez nas fotos parecidas da mesma cena (exemplos com a análise nova).
        func history(_ matches: (SceneAssessment) -> Bool) -> (count: Int, monochromeShare: Double) {
            let similar = nearby.filter { $0.example.hasDeepAnalysis && matches(cachedScene($0.example)) }
            let weight = similar.reduce(0.0) { $0 + $1.weight }
            guard weight > 0 else { return (0, 0) }
            let mono = similar.reduce(0.0) { $0 + ($1.example.isMonochrome ? $1.weight : 0) }
            return (similar.count, mono / weight)
        }

        if let forced = forcedMonochrome {
            if forced, !plan.isMonochrome {
                let color = plan
                convertToMonochrome(&plan)
                plan.add(EditAlternative(reason: .colorVersion, presetID: color.presetID, settings: color.settings, confidence: color.confidence))
            } else if !forced, !plan.isMonochrome, scene.backstage >= 0.3 || scene.strangeColor >= 0.45, rules.backstage != .ignore || rules.strangeColor != .ignore {
                addMonochromeSuggestion(&plan, reason: scene.backstage >= 0.3 ? .backstage : .strangeColor)
            }
            return
        }
        guard !plan.isMonochrome else { return }

        typealias Trigger = (reason: EditAlternative.Reason, note: PlanNote, score: Double, apply: Double, suggest: Double, action: SceneAction, matches: (SceneAssessment) -> Bool)
        let triggers: [Trigger] = [
            (.backstage, .backstageMonochrome, scene.backstage, 0.55, 0.3, rules.backstage, { $0.backstage >= 0.3 }),
            (.strangeColor, .strangeColorMonochrome, scene.strangeColor, 0.65, 0.45, rules.strangeColor, { $0.strangeColor >= 0.45 })
        ]
        for trigger in triggers where trigger.action != .ignore && trigger.score >= trigger.suggest {
            let past = history(trigger.matches)
            if past.count >= 3, past.monochromeShare >= 0.6 {
                // Você sempre deixa essas em P&B: aplica, mesmo que a regra só sugira.
                let color = plan
                convertToMonochrome(&plan)
                plan.add(.learnedMonochrome)
                plan.add(EditAlternative(reason: .colorVersion, presetID: color.presetID, settings: color.settings, confidence: color.confidence))
            } else if past.count >= 3, past.monochromeShare < 0.2 {
                // Você deixa essas coloridas: no máximo sugere.
                if trigger.action == .apply, trigger.score >= trigger.apply { plan.add(.historyOverrodeRule) }
                addMonochromeSuggestion(&plan, reason: trigger.reason)
            } else if trigger.action == .apply, trigger.score >= trigger.apply {
                let color = plan
                convertToMonochrome(&plan)
                plan.add(trigger.note)
                plan.add(EditAlternative(reason: .colorVersion, presetID: color.presetID, settings: color.settings, confidence: color.confidence))
            } else {
                addMonochromeSuggestion(&plan, reason: trigger.reason)
            }
            return
        }
    }

    func convertToMonochrome(_ plan: inout EditPlan) {
        let source = plan.presetID.flatMap { presetsByID[$0] }
        plan.settings = Monochrome.convert(plan.settings, from: source, to: monochromePreset)
        if let monochromePreset { plan.presetID = monochromePreset.id }
        finalize(&plan.settings)
        if plan.source == .none { plan.source = .preset }
    }

    func addMonochromeSuggestion(_ plan: inout EditPlan, reason: EditAlternative.Reason) {
        var version = plan
        convertToMonochrome(&version)
        plan.add(EditAlternative(reason: reason, presetID: version.presetID, settings: version.settings))
    }

    func finalize(_ settings: inout DevelopSettings) {
        guard !settings.isEmpty else { return }
        if settings.values["ProcessVersion"] == nil {
            settings.values["ProcessVersion"] = self.settings.fallbackProcessVersion
        }
        if settings.values["AlreadyApplied"] == nil {
            settings.values["AlreadyApplied"] = "False"
        }
    }
}
