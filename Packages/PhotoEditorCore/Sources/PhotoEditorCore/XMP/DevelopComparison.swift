import Foundation

/// Compara os ajustes de revelação de um XMP com os que o app gravou, do
/// jeito que o Lightroom os entende.
///
/// Quando o Lightroom regrava um XMP (ao mudar a nota, por exemplo), ele muda
/// a forma do arquivo: a ordem, o sinal "+", as casas decimais, e acrescenta
/// todos os ajustes com o valor padrão. Nada disso é uma edição sua. Aqui só
/// conta como edição:
/// - um ajuste que o app gravou e mudou de valor (ou sumiu);
/// - um ajuste que o app não gravou e que o Lightroom nunca põe sozinho
///   (luz, cor, curvas, máscaras, recorte, P&B, balanço de branco, Denoise...).
///
/// Ajustes de detalhe, lente e perfil que o app não gravou ficam de fora: o
/// Lightroom preenche esses com os padrões dele.
public enum DevelopComparison {
    /// Resumo dos ajustes que o app gravou (fica guardado na sessão).
    public static func fingerprint(_ settings: DevelopSettings) -> [String: String] {
        var result: [String: String] = [:]
        for (key, raw) in settings.values where !isIgnored(key) {
            result[key] = normalize(raw)
        }
        for element in settings.elements where !isIgnored(element.localName) {
            result["@" + element.localName] = digest(element)
        }
        return result
    }

    /// Os ajustes do arquivo ainda são os que o app gravou?
    public static func matches(_ file: DevelopSettings, fingerprint written: [String: String]) -> Bool {
        differences(file, fingerprint: written).isEmpty
    }

    /// Ajustes que mudaram (vazio = ainda são os do app). Útil para testes e diagnóstico.
    public static func differences(_ file: DevelopSettings, fingerprint written: [String: String]) -> [String] {
        let current = fingerprint(file)
        var changed: [String] = []
        let writtenAsShot = (written["WhiteBalance"] ?? "as shot") == "as shot"

        // 1. Tudo o que o app gravou continua igual.
        for (key, value) in written {
            if writtenAsShot, key == "Temperature" || key == "Tint" { continue }
            guard let now = current[key] else {
                if !isNeutral(key, value) { changed.append(key) }
                continue
            }
            if !same(value, now) { changed.append(key) }
        }

        // 2. Edições que o app não gravou (só as que o Lightroom não põe sozinho).
        for (key, value) in current where written[key] == nil {
            if key.hasPrefix("@") {
                if isUserElement(String(key.dropFirst()), digest: value) { changed.append(key) }
            } else if !isNeutral(key, value) {
                changed.append(key)
            }
        }
        return changed.sorted()
    }

    // MARK: - Regras

    /// Valores neutros dos ajustes que contam como edição mesmo quando o app
    /// não os gravou (o Lightroom grava todos, com esses valores, ao regravar).
    static let neutralValues: [String: Double] = {
        var values: [String: Double] = [
            "Exposure2012": 0, "Contrast2012": 0, "Highlights2012": 0, "Shadows2012": 0,
            "Whites2012": 0, "Blacks2012": 0, "Texture": 0, "Clarity2012": 0, "Dehaze": 0,
            "Vibrance": 0, "Saturation": 0,
            "ParametricShadows": 0, "ParametricDarks": 0, "ParametricLights": 0, "ParametricHighlights": 0,
            "ParametricShadowSplit": 25, "ParametricMidtoneSplit": 50, "ParametricHighlightSplit": 75,
            "SplitToningShadowSaturation": 0, "SplitToningHighlightSaturation": 0,
            "ColorGradeMidtoneSat": 0, "ColorGradeGlobalSat": 0, "ColorGradeShadowLum": 0,
            "ColorGradeMidtoneLum": 0, "ColorGradeHighlightLum": 0, "ColorGradeGlobalLum": 0,
            "GrainAmount": 0, "PostCropVignetteAmount": 0, "VignetteAmount": 0,
            "ShadowTint": 0, "RedHue": 0, "RedSaturation": 0, "GreenHue": 0, "GreenSaturation": 0,
            "BlueHue": 0, "BlueSaturation": 0,
            "PerspectiveVertical": 0, "PerspectiveHorizontal": 0, "PerspectiveRotate": 0,
            "PerspectiveAspect": 0, "PerspectiveScale": 100, "PerspectiveX": 0, "PerspectiveY": 0,
            "PerspectiveUpright": 0, "LensManualDistortionAmount": 0,
            "DefringePurpleAmount": 0, "DefringeGreenAmount": 0,
            "IncrementalTemperature": 0, "IncrementalTint": 0, "CropAngle": 0,
            "Sharpness": 40, "LuminanceSmoothing": 0, "ColorNoiseReduction": 25
        ]
        for color in ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"] {
            values["HueAdjustment" + color] = 0
            values["SaturationAdjustment" + color] = 0
            values["LuminanceAdjustment" + color] = 0
        }
        return values
    }()

    /// Valores de texto neutros.
    static let neutralText: [String: Set<String>] = [
        "WhiteBalance": ["as shot"],
        "ConvertToGrayscale": ["false"],
        "HasCrop": ["false"]
    ]

    /// Começos de nome de ajustes que só aparecem quando você usa o recurso
    /// (Denoise, Super Resolução, desfoque de lente...).
    static let userFeaturePrefixes = ["Enhance", "LensBlur"]

    static func isNeutral(_ key: String, _ value: String) -> Bool {
        if let neutral = neutralValues[key] {
            guard let number = Double(value) else { return false }
            return same(number, neutral)
        }
        if let neutral = neutralText[key] { return neutral.contains(value) }
        // Recursos que só aparecem quando usados.
        if userFeaturePrefixes.contains(where: { key.hasPrefix($0) }) { return false }
        // O resto (detalhe, lente, perfil, metadados) o Lightroom preenche sozinho.
        return true
    }

    /// Um bloco que o app não gravou é edição sua?
    static func isUserElement(_ name: String, digest: String) -> Bool {
        if name.hasPrefix("ToneCurve") { return digest != "linear" }
        if name == "Look" {
            // O Lightroom põe o perfil padrão sozinho; outro perfil é escolha sua.
            let lookName = digest.components(separatedBy: "|").first?.replacingOccurrences(of: "name=", with: "") ?? ""
            return !["", "adobe color", "adobe standard"].contains(lookName)
        }
        if digest.hasPrefix("n=") { return digest != "n=0" }
        return true
    }

    /// Chaves que não descrevem a imagem (versões, nomes, resumos) ou que o
    /// Lightroom atualiza sozinho.
    static func isIgnored(_ key: String) -> Bool {
        if ignoredKeys.contains(key) || DevelopSettings.presetMetadataKeys.contains(key) { return true }
        if key.hasSuffix("Digest") || key.hasPrefix("Upright") { return true }
        if key.hasPrefix("ToneCurveName") || (key.hasPrefix("LensProfile") && key != "LensProfileEnable" && key != "LensProfileSetup") { return true }
        return false
    }

    static let ignoredKeys: Set<String> = [
        "Version", "CompatibleVersion", "RawFileName", "HasSettings", "AlreadyApplied",
        "LookName", "CropConstrainToWarp", "CropUnits", "CropWidth", "CropHeight",
        "AutoWhiteVersion", "DefaultsSpecificToSerial", "DefaultsSpecificToISO", "OverrideLookVignette"
    ]

    // MARK: - Forma

    /// Número sem sinal "+" nem zeros sobrando; texto em minúsculas.
    static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = DevelopSettings.parseNumber(trimmed), number.isFinite {
            return canonical(number)
        }
        return trimmed.lowercased()
    }

    static func canonical(_ number: Double) -> String {
        let rounded = (number * 10_000).rounded() / 10_000
        if rounded == rounded.rounded(), abs(rounded) < 1e12 { return String(Int(rounded)) }
        var text = String(format: "%.4f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let x = Double(a), let y = Double(b) else { return false }
        return same(x, y)
    }

    static func same(_ x: Double, _ y: Double) -> Bool {
        abs(x - y) <= max(0.011, abs(x) * 0.003)
    }

    /// Resumo de um bloco: pontos da curva, nome e intensidade do perfil, ou
    /// quantos itens (máscaras, retoques) a lista tem.
    static func digest(_ element: XMPNode) -> String {
        let name = element.localName
        if name.hasPrefix("ToneCurve") {
            let points = listItems(element).compactMap(\.text).map { text -> String in
                text.split(separator: ",").map { normalize(String($0)) }.joined(separator: ",")
            }
            if points.isEmpty || points == ["0,0", "255,255"] { return "linear" }
            return points.joined(separator: ";")
        }
        if name == "Look" {
            let description = element.firstDescendant(named: "rdf:Description") ?? element
            let lookName = description.attribute("crs:Name") ?? description.child("crs:Name")?.altText ?? description.child("crs:Name")?.text ?? ""
            let amount = description.attribute("crs:Amount") ?? description.child("crs:Amount")?.text ?? "1"
            return "name=\(lookName.trimmingCharacters(in: .whitespaces).lowercased())|amount=\(normalize(amount))"
        }
        if let list = element.children.first(where: { ["rdf:Seq", "rdf:Bag", "rdf:Alt"].contains($0.name) }) {
            return "n=\(list.children.filter { $0.name == "rdf:li" }.count)"
        }
        return "present"
    }

    static func listItems(_ element: XMPNode) -> [XMPNode] {
        guard let list = element.children.first(where: { ["rdf:Seq", "rdf:Bag", "rdf:Alt"].contains($0.name) }) else { return [] }
        return list.children.filter { $0.name == "rdf:li" }
    }
}
