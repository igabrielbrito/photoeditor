import Foundation

/// Ajustes de revelação no formato do Camera Raw / Lightroom (`crs:`).
///
/// `values` guarda os atributos simples (ex.: `Exposure2012 = "+0.35"`), pelo
/// nome local, sem o prefixo `crs:`. `elements` guarda os ajustes estruturados
/// (curvas, perfil/Look, máscaras...) como nós XML completos, que são copiados
/// sem interpretação, para não perder nada do preset.
public struct DevelopSettings: Equatable, Hashable, Codable, Sendable {
    public var values: [String: String]
    public var elements: [XMPNode]

    public init(values: [String: String] = [:], elements: [XMPNode] = []) {
        self.values = values
        self.elements = elements
    }

    public static let empty = DevelopSettings()

    public var isEmpty: Bool { values.isEmpty && elements.isEmpty }

    public subscript(key: String) -> String? {
        get { values[key] }
        set { values[key] = newValue }
    }

    public func double(_ key: String) -> Double? {
        guard let raw = values[key] else { return nil }
        return Self.parseNumber(raw)
    }

    public func element(_ localName: String) -> XMPNode? {
        elements.first(where: { $0.localName == localName })
    }

    /// Define um valor numérico respeitando o estilo do Lightroom: sinal
    /// explícito (`+0.50`) para ajustes com sinal e número de casas decimais
    /// adequado a cada parâmetro.
    public mutating func setNumber(_ key: String, _ value: Double) {
        values[key] = Self.format(value, for: key, previous: values[key])
    }

    /// Junta dois conjuntos de ajustes. Os valores de `other` têm prioridade.
    public func merging(_ other: DevelopSettings) -> DevelopSettings {
        var result = self
        for (key, value) in other.values { result.values[key] = value }
        for element in other.elements {
            if let index = result.elements.firstIndex(where: { $0.name == element.name }) {
                result.elements[index] = element
            } else {
                result.elements.append(element)
            }
        }
        return result
    }

    /// Remove chaves de metadados de preset, deixando só ajustes de imagem.
    /// Sem o que pertence só a uma foto: máscaras (inclusive as de IA, que
    /// guardam o contorno das pessoas daquela foto), desfoque de lente (usa o
    /// mapa de profundidade dela), retoques, olhos vermelhos, recorte e
    /// perspectiva. Copiados para outra foto, deixam contornos fantasmas.
    public func removingPhotoSpecific() -> DevelopSettings {
        var result = self
        result.values = result.values.filter { !Self.isPhotoSpecific($0.key) }
        result.elements.removeAll { Self.isPhotoSpecific($0.localName) }
        return result
    }

    /// O ajuste (ou bloco) pertence só à foto em que foi feito?
    public static func isPhotoSpecific(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return photoSpecificParts.contains { lowered.contains($0) }
    }

    static let photoSpecificParts = [
        "mask", "correction", "retouch", "spot", "redeye", "lensblur", "depth",
        "crop", "upright", "perspective", "history", "rawfilename", "alreadyapplied",
        // Redução de ruído / Super Resolução do Lightroom: guardam os pixels já
        // processados daquela foto. Em outra foto, ela aparece sobreposta.
        "filterlist", "table_"
    ]

    /// Sem os pixels processados pelo Lightroom (redução de ruído, Super
    /// Resolução). Nunca valem para outra foto.
    public func removingProcessedPixels() -> DevelopSettings {
        var result = self
        result.values = result.values.filter { !Self.isProcessedPixels($0.key) }
        result.elements.removeAll { Self.isProcessedPixels($0.localName) }
        return result
    }

    /// Correção de lente sem uma lente específica: o preset guarda a lente
    /// com que foi feito (a 35 mm, por exemplo) e o Lightroom usaria esse
    /// perfil em todas as fotos. Com "Auto", o Lightroom escolhe o perfil
    /// pela lente de cada foto. As intensidades (distorção, vinheta) ficam.
    public func removingLensSpecifics() -> DevelopSettings {
        guard values.keys.contains(where: { Self.lensSpecificKeys.contains($0) }) || values["LensProfileSetup"] != nil else { return self }
        var result = self
        for key in Self.lensSpecificKeys { result.values.removeValue(forKey: key) }
        if result.values["LensProfileEnable"] == "1" {
            result.values["LensProfileSetup"] = "Auto"
        } else {
            result.values.removeValue(forKey: "LensProfileSetup")
        }
        return result
    }

    static let lensSpecificKeys: Set<String> = [
        "LensProfileName", "LensProfileFilename", "LensProfileDigest", "LensProfileIsEmbedded"
    ]

    /// Liga a correção de lente presa a uma lente (não "Auto")?
    public var hasLensSpecificProfile: Bool {
        values["LensProfileEnable"] == "1"
            && (values["LensProfileSetup"]?.lowercased() != "auto" || values.keys.contains { Self.lensSpecificKeys.contains($0) })
    }

    static func isProcessedPixels(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return lowered.contains("filterlist") || lowered.hasPrefix("table_")
    }

    /// Tem algum bloco que pertence só a outra foto (máscara, desfoque de lente...)?
    public var hasPhotoSpecificBlocks: Bool {
        elements.contains { Self.isPhotoSpecific($0.localName) }
            || values.keys.contains { $0.lowercased().contains("lensblur") || $0.lowercased().contains("depth") || Self.isProcessedPixels($0) }
    }

    public func removingPresetMetadata() -> DevelopSettings {
        var result = self
        for key in Self.presetMetadataKeys { result.values.removeValue(forKey: key) }
        result.elements.removeAll { Self.presetMetadataKeys.contains($0.localName) }
        return result
    }

    // MARK: - Leitura a partir de um rdf:Description

    /// Extrai os ajustes `crs:` de um `rdf:Description` (preset ou sidecar).
    public init(description: XMPNode) {
        var values: [String: String] = [:]
        var elements: [XMPNode] = []
        for attribute in description.attributes where attribute.name.hasPrefix("crs:") {
            values[String(attribute.name.dropFirst(4))] = attribute.value
        }
        for child in description.children where child.prefix == "crs" {
            // Algumas ferramentas escrevem valores simples como elementos de texto.
            if child.children.isEmpty, child.attributes.isEmpty, let text = child.text {
                values[child.localName] = text
            } else {
                elements.append(child)
            }
        }
        self.init(values: values, elements: elements)
    }

    // MARK: - Constantes

    /// Campos que descrevem o preset em si e nunca devem ir para a foto.
    public static let presetMetadataKeys: Set<String> = [
        "PresetType", "Cluster", "UUID", "SupportsAmount", "SupportsAmount2", "SupportsColor",
        "SupportsMonochrome", "SupportsHighDynamicRange", "SupportsNormalDynamicRange",
        "SupportsSceneReferred", "SupportsOutputReferred", "RequiresRGBTables",
        "CameraModelRestriction", "Copyright", "ContactInfo", "Name", "ShortName", "SortName",
        "Group", "Description", "ShowInPresets", "ShowInQuickActions", "PresetGroup"
    ]

    /// Parâmetros que, por convenção do Lightroom, levam sinal explícito.
    public static let signedKeys: Set<String> = [
        "Exposure2012", "Exposure", "Contrast2012", "Highlights2012", "Shadows2012",
        "Whites2012", "Blacks2012", "Clarity2012", "Texture", "Dehaze", "Vibrance",
        "Saturation", "Tint", "ParametricShadows", "ParametricDarks", "ParametricLights",
        "ParametricHighlights", "PostCropVignetteAmount", "ShadowTint", "IncrementalTemperature",
        "IncrementalTint"
    ]

    static func decimals(for key: String, previous: String?) -> Int {
        if key.hasPrefix("Exposure") { return 2 }
        if let previous, let dot = previous.firstIndex(of: ".") {
            return previous.distance(from: previous.index(after: dot), to: previous.endIndex)
        }
        return 0
    }

    static func format(_ value: Double, for key: String, previous: String?) -> String {
        guard value.isFinite, abs(value) < 1e9 else { return previous ?? "0" }
        let decimals = decimals(for: key, previous: previous)
        let signed = signedKeys.contains(key) || (previous?.hasPrefix("+") ?? false) || (previous?.hasPrefix("-") ?? false)
        let factor = pow(10.0, Double(decimals))
        var rounded = (value * factor).rounded() / factor
        if rounded == 0 { rounded = 0 } // evita "-0"
        var text = decimals == 0 ? String(Int(rounded)) : String(format: "%.\(decimals)f", rounded)
        if signed && rounded > 0 { text = "+" + text }
        return text
    }

    static func parseNumber(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("+") { return Double(trimmed.dropFirst()) }
        return Double(trimmed)
    }
}
