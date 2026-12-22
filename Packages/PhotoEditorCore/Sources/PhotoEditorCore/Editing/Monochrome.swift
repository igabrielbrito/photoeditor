import Foundation

/// Preto e branco: reconhecer presets e edições P&B e converter uma edição.
public enum Monochrome {
    /// Palavras que costumam aparecer no nome de presets e perfis P&B.
    static let nameHints = ["p&b", "p & b", "pb ", " pb", "b&w", "b & w", "bw ", " bw", "preto e branco", "preto & branco", "black & white", "black and white", "monochrome", "monocrom", "mono ", " mono", "noir", "grayscale", "greyscale"]

    /// A edição deixa a foto em preto e branco: pela conversão, pela saturação
    /// zerada (a geral ou a de todas as cores) ou pelo perfil.
    public static func isMonochrome(_ settings: DevelopSettings) -> Bool {
        if settings.values["ConvertToGrayscale"]?.lowercased() == "true" { return true }
        if let saturation = settings.double("Saturation"), saturation <= -100 { return true }
        if DevelopCatalog.colors.allSatisfy({ (settings.double("SaturationAdjustment" + $0) ?? 0) <= -100 }) { return true }
        if let look = settings.element("Look"), lookIsMonochrome(look) { return true }
        if let profile = settings.values["CameraProfile"], nameLooksMonochrome(profile) { return true }
        return false
    }

    static func lookIsMonochrome(_ look: XMPNode) -> Bool {
        convertsToGrayscale(look) || names(in: look).contains(where: nameLooksMonochrome)
    }

    /// O perfil converte para P&B (`crs:ConvertToGrayscale` nos ajustes dele).
    private static func convertsToGrayscale(_ node: XMPNode) -> Bool {
        if node.attribute("crs:ConvertToGrayscale")?.lowercased() == "true" { return true }
        if node.name == "crs:ConvertToGrayscale", node.text?.lowercased() == "true" { return true }
        return node.children.contains(where: convertsToGrayscale)
    }

    /// Todos os `crs:Name` (atributo ou elemento) dentro de um nó.
    static func names(in node: XMPNode) -> [String] {
        var result: [String] = []
        if let name = node.attribute("crs:Name") { result.append(name) }
        if node.name == "crs:Name", let text = node.text ?? node.altText { result.append(text) }
        for child in node.children { result += names(in: child) }
        return result
    }

    static func nameLooksMonochrome(_ name: String) -> Bool {
        // Os nomes de perfis e presets se repetem em todas as fotos do evento.
        if let known = knownNames.value(for: name) { return known }
        let padded = " " + name.lowercased() + " "
        let result = nameHints.contains(where: { padded.contains($0) })
        knownNames.set(result, for: name)
        return result
    }

    private static let knownNames = Remembered<String, Bool>(limit: 500)

    /// O preset é de preto e branco? Vale o que ele faz, nunca o nome da pasta.
    /// O nome dele só decide quando a conversão está dentro de um perfil
    /// criativo que o app não sabe ler.
    public static func isMonochrome(_ preset: LightroomPreset) -> Bool {
        if isMonochrome(preset.settings) { return true }
        guard let look = preset.settings.element("Look"), usesUnknownLook(look) else { return false }
        return nameLooksMonochrome(preset.name)
    }

    /// Um perfil criativo com nome próprio (e não o "Adobe Color" de sempre).
    private static func usesUnknownLook(_ look: XMPNode) -> Bool {
        names(in: look).contains { !DevelopCatalog.defaultLooks.contains($0.lowercased()) && !$0.lowercased().hasPrefix("adobe ") }
    }

    /// Preset P&B a usar: o escolhido no perfil; senão o P&B que você mais usa
    /// nos exemplos; senão o primeiro P&B importado. nil = nenhum (o app só
    /// liga o "Preto e branco" do Lightroom sobre a edição colorida).
    public static func preferredPreset(presets: [LightroomPreset], examples: [ExampleRecord], configuredID: String?) -> LightroomPreset? {
        if let configuredID, let preset = presets.first(where: { $0.id == configuredID }) { return preset }
        let monochrome = presets.filter(isMonochrome)
        guard !monochrome.isEmpty else { return nil }
        var usage: [String: Int] = [:]
        for example in examples { if let id = example.presetID { usage[id, default: 0] += 1 } }
        if let mostUsed = monochrome.max(by: { (usage[$0.id] ?? 0, $1.name) < (usage[$1.id] ?? 0, $0.name) }), (usage[mostUsed.id] ?? 0) > 0 {
            return mostUsed
        }
        return monochrome.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.first
    }

    /// Converte uma edição para P&B. Com um preset P&B, troca o preset e leva
    /// os ajustes desta foto (exposição, balanço de branco...); sem preset,
    /// liga o "Preto e branco" do Lightroom na própria edição.
    public static func convert(_ settings: DevelopSettings, from source: LightroomPreset?, to preset: LightroomPreset?) -> DevelopSettings {
        if let preset {
            return PresetTransfer.apply(settings, from: source, to: preset)
        }
        var result = settings
        result.values["ConvertToGrayscale"] = "True"
        return result
    }
}

/// Troca o preset de uma edição mantendo os ajustes feitos para esta foto.
public enum PresetTransfer {
    /// Ajustes levados como diferença em relação ao preset de origem.
    static let relativeKeys = ["Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012"]
    /// Ajustes levados como estão.
    static let absoluteKeys = ["WhiteBalance", "Temperature", "Tint"]

    public static func apply(_ settings: DevelopSettings, from source: LightroomPreset?, to target: LightroomPreset) -> DevelopSettings {
        var result = target.settings
        for key in relativeKeys {
            guard let value = settings.double(key) else { continue }
            let sourceBase = source?.settings.double(key) ?? 0
            let delta = value - sourceBase
            guard abs(delta) >= (key.hasPrefix("Exposure") ? 0.01 : 0.5) else { continue }
            let targetBase = target.settings.double(key) ?? 0
            let combined = targetBase + delta
            result.setNumber(key, key.hasPrefix("Exposure") ? Stats.clamp((combined * 20).rounded() / 20, -5, 5) : Stats.clamp(combined.rounded(), -100, 100))
        }
        // Balanço de branco só se o preset de destino não fixar o dele.
        let targetFixesWhiteBalance = target.settings.values["WhiteBalance"] == "Custom" && target.settings.values["Temperature"] != nil
        if !targetFixesWhiteBalance {
            for key in absoluteKeys { if let value = settings.values[key] { result.values[key] = value } }
        }
        for key in ["ProcessVersion", "AlreadyApplied"] where result.values[key] == nil {
            if let value = settings.values[key] { result.values[key] = value }
        }
        return result
    }
}

/// Nomes das cópias criadas para as versões alternativas.
public enum AlternativeFiles {
    /// Sufixo da cópia: "PB" (preto e branco), "COR" (versão colorida) ou "ALT".
    public static func tag(for alternative: EditAlternative) -> String {
        if alternative.isMonochrome { return "PB" }
        if alternative.reason == .colorVersion || alternative.reason == .original { return "COR" }
        return "ALT"
    }

    /// "Pasta/IMG_1234.CR2" + "PB" → "Pasta/IMG_1234-PB.CR2".
    public static func fileName(for original: String, tag: String) -> String {
        let url = URL(fileURLWithPath: original)
        let directory = original.contains("/") ? String(original[..<original.lastIndex(of: "/")!]) + "/" : ""
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        return directory + base + "-" + tag + (ext.isEmpty ? "" : "." + ext)
    }

    /// A alternativa que vale virar cópia: a primeira sugestão, ou a versão
    /// colorida quando o app aplicou P&B por uma regra.
    public static func candidate(in plan: EditPlan) -> EditAlternative? {
        if let suggestion = plan.suggestions.first { return suggestion }
        return plan.alternatives?.first(where: { $0.reason == .colorVersion })
    }
}
