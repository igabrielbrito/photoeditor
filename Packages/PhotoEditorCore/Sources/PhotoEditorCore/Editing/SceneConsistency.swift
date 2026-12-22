import Foundation

/// O evento inteiro: fotos da mesma cena ficam com o mesmo preset, a mesma
/// temperatura e a exposição que a câmera e a luz pedem.
public extension EditPlanner {
    func planAll(_ photos: [PhotoAnalysis], batch: BatchStats? = nil, groups: [[String]]? = nil) -> [String: EditPlan] {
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
            unifyPreset(in: group, photos: byID, batch: sceneBatch, plans: &plans)
            alignTemperature(in: group, photos: byID, plans: &plans)
            alignExposure(in: group, photos: byID, plans: &plans)
        }
        return plans
    }

    /// Cenas: fotos seguidas da mesma câmera (até 45 s entre uma e outra) e parecidas.
    static func sceneGroups(_ photos: [PhotoAnalysis]) -> [[String]] {
        SequenceGrouper.group(photos, maxGapSeconds: 45, maxDistance: 0.75)
    }
}

extension EditPlanner {
    // MARK: - Preset

    /// O mesmo preset (e todas coloridas ou todas em P&B) quando a maioria concorda.
    func unifyPreset(in group: [String], photos: [String: PhotoAnalysis], batch: (String) -> BatchStats, plans: inout [String: EditPlan]) {
        // Fotos que copiam a sua edição deste evento já estão como você quer.
        let members = group.compactMap { id -> (PhotoAnalysis, EditPlan)? in
            guard let photo = photos[id], let plan = plans[id], plan.source != .none, !plan.has(.eventTemplate) else { return nil }
            return (photo, plan)
        }
        guard members.count >= 2 else { return }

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
            guard total > 0, let best = weights.highest, best.value / total >= 0.6 else { return nil }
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
            var replanned = self.plan(for: photo, batch: batch(photo.id), forcedPresetID: monoMismatch ? nil : majority, forcedMonochrome: wantMono)
            if replanned.presetID != plan.presetID || replanned.isMonochrome != plan.isMonochrome {
                replanned.add(.sceneConsistency)
                // A escolha individual vira sugestão.
                replanned.add(EditAlternative(reason: plan.isMonochrome ? .learnedMonochrome : .otherPreset, presetID: plan.presetID, settings: plan.settings, confidence: plan.confidence))
            }
            plans[photo.id] = replanned
        }
    }

    // MARK: - Temperatura

    /// Até quanto uma foto pode estar longe das outras e ainda ser a mesma luz (mired).
    static let sameLightMired = 45.0

    /// Mesma câmera e mesma cena: exatamente a mesma temperatura e o mesmo
    /// tint. O branco automático da câmera varia de foto em foto; a luz não.
    /// Quando você já editou a cena, vale a sua.
    func alignTemperature(in group: [String], photos: [String: PhotoAnalysis], plans: inout [String: EditPlan]) {
        let members = group.compactMap { id -> (id: String, mired: Double, camera: String, yours: Bool)? in
            guard let photo = photos[id], let plan = plans[id], plan.activeAlternative == nil,
                  let temperature = plan.settings.double("Temperature"), temperature > 0 else { return nil }
            return (id, Stats.mired(temperature), photo.cameraModel ?? "", plan.has(.eventTemplate))
        }
        for (_, sameCamera) in Dictionary(grouping: members, by: \.camera) where sameCamera.count >= 2 {
            let yours = sameCamera.filter(\.yours)
            let sorted = (yours.isEmpty ? sameCamera : yours).sorted { ($0.mired, $0.id) < ($1.mired, $1.id) }
            let reference = sorted[(sorted.count - 1) / 2]
            guard let light = plans[reference.id]?.settings else { continue }
            for member in sameCamera where !member.yours {
                // Luz bem diferente (outra parte do palco): deixa como está.
                guard abs(member.mired - reference.mired) <= Self.sameLightMired, var plan = plans[member.id] else { continue }
                let before = plan.settings.values["Temperature"]
                plan.setLight(from: light, replacing: before)
                if abs(member.mired - reference.mired) >= 4 { plan.add(.consistentWhiteBalance) }
                plans[member.id] = plan
            }
        }
    }

    // MARK: - Exposição

    /// Mesma cena: a exposição acompanha a câmera e a luz. O rosto de cada um
    /// só muda até `SceneExposure.fineTuning` (senão a pele escura sairia
    /// clareada, e a clara, escurecida).
    func alignExposure(in group: [String], photos: [String: PhotoAnalysis], plans: inout [String: EditPlan]) {
        struct Member {
            var photo: PhotoAnalysis
            var reading: SceneExposure.Reading
            /// Exposição somada à do preset.
            var added: Double
            var yours: Bool
        }
        let members = group.compactMap { id -> Member? in
            guard let photo = photos[id], let plan = plans[id], plan.activeAlternative == nil, !plan.settings.isEmpty,
                  plan.source == .examples || (plan.source == .preset && settings.harmonizeExposure) else { return nil }
            let added = (plan.settings.double("Exposure2012") ?? 0) - presetExposure(plan.presetID)
            return Member(photo: photo, reading: .init(photo), added: added, yours: plan.has(.eventTemplate))
        }
        guard members.count >= 2 else { return }
        // Todas comparadas com a foto de luz mais comum da cena.
        let origin = members.sorted { ($0.reading.subject, $0.photo.id) < ($1.reading.subject, $1.photo.id) }[members.count / 2]
        let scene = members.map { SceneExposure.change(from: origin.reading, to: $0.reading).scene }
        // O nível da cena: o das suas edições; sem elas, o típico das previsões.
        let yours = members.indices.filter { members[$0].yours }
        let level = Stats.median((yours.isEmpty ? Array(members.indices) : yours).map { members[$0].added - scene[$0] })

        for (index, member) in members.enumerated() where !member.yours {
            guard var plan = plans[member.photo.id] else { continue }
            let center = level + scene[index]
            let wanted = Stats.clamp(member.added, center - SceneExposure.fineTuning, center + SceneExposure.fineTuning)
            var shift = wanted - member.added
            guard abs(shift) >= 0.05 else { continue }
            let current = plan.settings.double("Exposure2012") ?? 0
            if shift > 0 { shift = ExposureGuard.apply(shift: shift, base: current, photo: member.photo, settings: settings).shift }
            let exposure = Stats.clamp(((current + shift) * 20).rounded() / 20, -5, 5)
            guard abs(exposure - current) >= 0.05 else { continue }
            plan.addExposure(exposure - current)
            plan.add(.consistentExposure)
            plans[member.photo.id] = plan
        }
    }

    private func presetExposure(_ id: String?) -> Double {
        id.flatMap { presetsByID[$0] }?.settings.double("Exposure2012") ?? 0
    }
}

private extension EditPlan {
    /// A temperatura e o tint de outra edição (também nas outras versões da
    /// foto que tinham a mesma temperatura).
    mutating func setLight(from other: DevelopSettings, replacing before: String?) {
        func set(_ settings: inout DevelopSettings) {
            settings.values["WhiteBalance"] = "Custom"
            settings.values["Temperature"] = other.values["Temperature"]
            if let tint = other.values["Tint"] { settings.values["Tint"] = tint }
        }
        set(&settings)
        guard var others = alternatives else { return }
        for index in others.indices where others[index].settings.values["Temperature"] == before { set(&others[index].settings) }
        alternatives = others
    }

    /// Clareia ou escurece a edição e as outras versões da foto.
    mutating func addExposure(_ shift: Double) {
        func add(_ settings: inout DevelopSettings) {
            let value = (settings.double("Exposure2012") ?? 0) + shift
            settings.setNumber("Exposure2012", Stats.clamp((value * 20).rounded() / 20, -5, 5))
        }
        add(&settings)
        guard var others = alternatives else { return }
        for index in others.indices { add(&others[index].settings) }
        alternatives = others
    }
}

extension Dictionary where Key == String, Value == Double {
    /// O maior valor. No empate, sempre o mesmo: o primeiro em ordem alfabética
    /// (a ordem de um dicionário muda cada vez que o app abre).
    var highest: (key: String, value: Double)? {
        var best: (key: String, value: Double)?
        for (key, value) in self {
            if let current = best, value < current.value || (value == current.value && key > current.key) { continue }
            best = (key, value)
        }
        return best
    }
}
