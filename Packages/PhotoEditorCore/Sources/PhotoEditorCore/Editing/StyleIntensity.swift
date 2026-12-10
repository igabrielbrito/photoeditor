import Foundation

/// Quanto do estilo do perfil vai para as fotos de um evento: mais natural
/// ou mais carregado. É escolhido por evento e não muda o perfil.
///
/// Só o "visual" diminui (contraste, cor, curvas, efeitos). A correção de
/// luz e de cor (exposição, balanço de branco), a nitidez e o ruído ficam
/// inteiros: uma foto natural continua bem exposta.
public enum StyleIntensity: String, Codable, CaseIterable, Sendable {
    case natural
    case balanced
    case full

    /// Fração do estilo aplicada.
    public var factor: Double {
        switch self {
        case .natural: return 0.5
        case .balanced: return 0.75
        case .full: return 1
        }
    }

    /// Intensidade guardada em um exemplo (edições sem marca contam como inteiras).
    static func factor(of example: ExampleRecord) -> Double {
        example.intensity?.factor ?? 1
    }

    /// Ajustes de visual, com o valor neutro de cada um.
    static let lookKeys: [String: Double] = {
        var keys: [String: Double] = [
            "Contrast2012": 0, "Whites2012": 0, "Blacks2012": 0,
            "Texture": 0, "Clarity2012": 0, "Dehaze": 0, "Vibrance": 0, "Saturation": 0,
            "ParametricShadows": 0, "ParametricDarks": 0, "ParametricLights": 0, "ParametricHighlights": 0,
            "SplitToningShadowSaturation": 0, "SplitToningHighlightSaturation": 0,
            "ColorGradeMidtoneSat": 0, "ColorGradeGlobalSat": 0, "ColorGradeShadowLum": 0,
            "ColorGradeMidtoneLum": 0, "ColorGradeHighlightLum": 0, "ColorGradeGlobalLum": 0,
            "GrainAmount": 0, "PostCropVignetteAmount": 0,
            "ShadowTint": 0, "RedHue": 0, "RedSaturation": 0, "GreenHue": 0, "GreenSaturation": 0,
            "BlueHue": 0, "BlueSaturation": 0
        ]
        for color in ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"] {
            keys["HueAdjustment" + color] = 0
            keys["SaturationAdjustment" + color] = 0
            keys["LuminanceAdjustment" + color] = 0
        }
        return keys
    }()

    /// Realces e sombras muitas vezes salvam a luz do palco: diminuem só pela metade.
    static let halfKeys: [String: Double] = ["Highlights2012": 0, "Shadows2012": 0]

    /// Leva o visual em direção ao neutro (`factor` 1 = sem mudança, 0 = neutro).
    public static func scale(_ settings: inout DevelopSettings, by factor: Double) {
        let f = Stats.clamp(factor, 0, 1)
        guard f < 0.999, !settings.isEmpty else { return }
        for (key, neutral) in lookKeys {
            guard let value = settings.double(key) else { continue }
            settings.setNumber(key, rounded(neutral + (value - neutral) * f, key: key, previous: settings[key]))
        }
        let half = 1 - (1 - f) / 2
        for (key, neutral) in halfKeys {
            guard let value = settings.double(key) else { continue }
            settings.setNumber(key, rounded(neutral + (value - neutral) * half, key: key, previous: settings[key]))
        }
        for index in settings.elements.indices {
            let name = settings.elements[index].localName
            if name.hasPrefix("ToneCurvePV2012") {
                settings.elements[index] = scaledCurve(settings.elements[index], by: f)
            } else if name == "Look" {
                settings.elements[index] = scaledLook(settings.elements[index], by: f)
            }
        }
    }

    static func rounded(_ value: Double, key: String, previous: String?) -> Double {
        DevelopSettings.decimals(for: key, previous: previous) == 0 ? value.rounded() : value
    }

    /// Curva mais perto da reta (cada ponto se aproxima da diagonal).
    static func scaledCurve(_ element: XMPNode, by f: Double) -> XMPNode {
        var result = element
        for listIndex in result.children.indices where result.children[listIndex].name == "rdf:Seq" {
            for itemIndex in result.children[listIndex].children.indices {
                let item = result.children[listIndex].children[itemIndex]
                guard item.name == "rdf:li", let text = item.text else { continue }
                let parts = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard parts.count == 2, let x = parts[0], let y = parts[1] else { continue }
                let scaled = Int((x + (y - x) * f).rounded())
                result.children[listIndex].children[itemIndex].text = "\(Int(x.rounded())), \(min(255, max(0, scaled)))"
            }
        }
        return result
    }

    /// Perfil criativo com menos intensidade (só nos que aceitam intensidade).
    static func scaledLook(_ element: XMPNode, by f: Double) -> XMPNode {
        var result = element
        func scale(_ node: inout XMPNode) {
            if node.name == "rdf:Description" {
                let supports = (node.attribute("crs:SupportsAmount") ?? node.attribute("crs:SupportsAmount2") ?? "").lowercased() == "true"
                if supports, let raw = node.attribute("crs:Amount"), let amount = Double(raw) {
                    node.setAttribute("crs:Amount", String(format: "%.6f", amount * f))
                }
            }
            for index in node.children.indices { scale(&node.children[index]) }
        }
        scale(&result)
        return result
    }
}
