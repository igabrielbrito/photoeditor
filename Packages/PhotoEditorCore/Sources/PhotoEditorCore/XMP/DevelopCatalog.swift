import Foundation

/// O que o app sabe sobre cada ajuste do Lightroom (`crs:`): o valor neutro,
/// de qual outro ajuste ele depende e se pode passar de uma foto para outra.
///
/// A lista de liberados é fechada de propósito: um recurso que o Lightroom
/// lançar amanhã não está aqui, então nunca é copiado para outra foto e, se
/// aparecer num arquivo, a foto conta como sua.
public enum DevelopCatalog {
    static let colors = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]

    // MARK: - Valores neutros

    /// Valor de cada ajuste numérico numa foto sem edição (o Lightroom grava
    /// todos, com esses valores, sempre que regrava o arquivo).
    static let neutralNumbers: [String: Double] = {
        var values: [String: Double] = [
            // Luz e presença
            "Exposure2012": 0, "Contrast2012": 0, "Highlights2012": 0, "Shadows2012": 0,
            "Whites2012": 0, "Blacks2012": 0, "Texture": 0, "Clarity2012": 0, "Dehaze": 0,
            "Vibrance": 0, "Saturation": 0, "IncrementalTemperature": 0, "IncrementalTint": 0,
            // Curva
            "ParametricShadows": 0, "ParametricDarks": 0, "ParametricLights": 0, "ParametricHighlights": 0,
            "ParametricShadowSplit": 25, "ParametricMidtoneSplit": 50, "ParametricHighlightSplit": 75,
            "CurveRefineSaturation": 100,
            // Gradação de cores
            "SplitToningShadowHue": 0, "SplitToningShadowSaturation": 0,
            "SplitToningHighlightHue": 0, "SplitToningHighlightSaturation": 0, "SplitToningBalance": 0,
            "ColorGradeMidtoneHue": 0, "ColorGradeMidtoneSat": 0, "ColorGradeGlobalHue": 0, "ColorGradeGlobalSat": 0,
            "ColorGradeShadowLum": 0, "ColorGradeMidtoneLum": 0, "ColorGradeHighlightLum": 0, "ColorGradeGlobalLum": 0,
            "ColorGradeBlending": 50,
            // Calibração
            "ShadowTint": 0, "RedHue": 0, "RedSaturation": 0, "GreenHue": 0, "GreenSaturation": 0,
            "BlueHue": 0, "BlueSaturation": 0,
            // Detalhe
            "Sharpness": 40, "SharpenRadius": 1, "SharpenDetail": 25, "SharpenEdgeMasking": 0,
            "LuminanceSmoothing": 0, "LuminanceNoiseReductionDetail": 50, "LuminanceNoiseReductionContrast": 0,
            "ColorNoiseReduction": 25, "ColorNoiseReductionDetail": 50, "ColorNoiseReductionSmoothness": 50,
            // Efeitos
            "PostCropVignetteAmount": 0, "PostCropVignetteMidpoint": 50, "PostCropVignetteFeather": 50,
            "PostCropVignetteRoundness": 0, "PostCropVignetteStyle": 1, "PostCropVignetteHighlightContrast": 0,
            "GrainAmount": 0, "GrainSize": 25, "GrainFrequency": 50,
            "Glow": 0, "ReshapeAmount": 0,
            // Lente
            "LensProfileEnable": 0, "LensProfileDistortionScale": 100, "LensProfileVignettingScale": 100,
            "LensProfileChromaticAberrationScale": 100, "AutoLateralCA": 0, "VignetteAmount": 0, "VignetteMidpoint": 50,
            "LensManualDistortionAmount": 0, "ChromaticAberrationR": 0, "ChromaticAberrationB": 0,
            "DefringePurpleAmount": 0, "DefringePurpleHueLo": 30, "DefringePurpleHueHi": 70,
            "DefringeGreenAmount": 0, "DefringeGreenHueLo": 40, "DefringeGreenHueHi": 60,
            // Geometria e recorte
            "PerspectiveUpright": 0, "PerspectiveVertical": 0, "PerspectiveHorizontal": 0, "PerspectiveRotate": 0,
            "PerspectiveAspect": 0, "PerspectiveScale": 100, "PerspectiveX": 0, "PerspectiveY": 0,
            "CropTop": 0, "CropLeft": 0, "CropBottom": 1, "CropRight": 1, "CropAngle": 0,
            // HDR
            "HDREditMode": 0, "SDRBrightness": 0, "SDRContrast": 0, "SDRClarity": 0, "SDRHighlights": 0,
            "SDRShadows": 0, "SDRWhites": 0, "SDRBlend": 0,
            // Processos antigos (2003 e 2010)
            "Exposure": 0, "Contrast": 25, "Shadows": 5, "Brightness": 50, "HighlightRecovery": 0,
            "FillLight": 0, "Clarity": 0, "Defringe": 0,
            "AllowFilters": 1
        ]
        for color in colors {
            values["HueAdjustment" + color] = 0
            values["SaturationAdjustment" + color] = 0
            values["LuminanceAdjustment" + color] = 0
            values["GrayMixer" + color] = 0
        }
        return values
    }()

    /// Valores de texto de uma foto sem edição (em minúsculas).
    static let neutralTexts: [String: Set<String>] = [
        "WhiteBalance": ["as shot"],
        "ConvertToGrayscale": ["false"],
        "HasCrop": ["false"],
        "CameraProfile": ["adobe standard", "embedded", ""],
        "AutoTone": ["false"], "AutoExposure": ["false"], "AutoContrast": ["false"],
        "AutoBrightness": ["false"], "AutoShadows": ["false"]
    ]

    /// Ajustes cujo padrão muda de câmera para câmera (ou entre RAW e JPEG):
    /// quando o app não gravou, estes valores não provam que você mexeu.
    static let variableDefaults: [String: Set<Double>] = [
        "LensProfileEnable": [0, 1], "AutoLateralCA": [0, 1],
        "Sharpness": [0, 25, 40], "ColorNoiseReduction": [0, 25]
    ]

    /// Perfis que o Lightroom põe sozinho (em minúsculas).
    static let defaultLooks: Set<String> = ["", "adobe color", "adobe standard"]

    // MARK: - Dependências

    /// Ajustes que só fazem diferença quando outro está ligado (o tamanho do
    /// grão sem grão, o matiz sem saturação...). O Lightroom muda ou omite
    /// esses valores à vontade quando eles não valem nada.
    static let masters: [String: [String]] = {
        var result: [String: [String]] = [
            "SharpenRadius": ["Sharpness"], "SharpenDetail": ["Sharpness"], "SharpenEdgeMasking": ["Sharpness"],
            "LuminanceNoiseReductionDetail": ["LuminanceSmoothing"], "LuminanceNoiseReductionContrast": ["LuminanceSmoothing"],
            "ColorNoiseReductionDetail": ["ColorNoiseReduction"], "ColorNoiseReductionSmoothness": ["ColorNoiseReduction"],
            "PostCropVignetteMidpoint": ["PostCropVignetteAmount"], "PostCropVignetteFeather": ["PostCropVignetteAmount"],
            "PostCropVignetteRoundness": ["PostCropVignetteAmount"], "PostCropVignetteStyle": ["PostCropVignetteAmount"],
            "PostCropVignetteHighlightContrast": ["PostCropVignetteAmount"],
            "GrainSize": ["GrainAmount"], "GrainFrequency": ["GrainAmount"],
            "VignetteMidpoint": ["VignetteAmount"],
            "SplitToningShadowHue": ["SplitToningShadowSaturation"],
            "SplitToningHighlightHue": ["SplitToningHighlightSaturation"],
            "ColorGradeMidtoneHue": ["ColorGradeMidtoneSat"], "ColorGradeGlobalHue": ["ColorGradeGlobalSat"],
            "SplitToningBalance": gradingAmounts, "ColorGradeBlending": gradingAmounts,
            "ParametricShadowSplit": parametricAmounts, "ParametricMidtoneSplit": parametricAmounts,
            "ParametricHighlightSplit": parametricAmounts,
            "DefringePurpleHueLo": ["DefringePurpleAmount"], "DefringePurpleHueHi": ["DefringePurpleAmount"],
            "DefringeGreenHueLo": ["DefringeGreenAmount"], "DefringeGreenHueHi": ["DefringeGreenAmount"],
            "LensProfileDistortionScale": ["LensProfileEnable"], "LensProfileVignettingScale": ["LensProfileEnable"],
            "LensProfileChromaticAberrationScale": ["LensProfileEnable"],
            "CropTop": ["HasCrop"], "CropLeft": ["HasCrop"], "CropBottom": ["HasCrop"], "CropRight": ["HasCrop"],
            "CropAngle": ["HasCrop"],
            "SDRBrightness": ["HDREditMode"], "SDRContrast": ["HDREditMode"], "SDRClarity": ["HDREditMode"],
            "SDRHighlights": ["HDREditMode"], "SDRShadows": ["HDREditMode"], "SDRWhites": ["HDREditMode"],
            "SDRBlend": ["HDREditMode"], "HDRMaxValue": ["HDREditMode"]
        ]
        for color in colors { result["GrayMixer" + color] = ["ConvertToGrayscale"] }
        return result
    }()

    private static let gradingAmounts = [
        "SplitToningShadowSaturation", "SplitToningHighlightSaturation", "ColorGradeMidtoneSat", "ColorGradeGlobalSat",
        "ColorGradeShadowLum", "ColorGradeMidtoneLum", "ColorGradeHighlightLum", "ColorGradeGlobalLum"
    ]
    private static let parametricAmounts = ["ParametricShadows", "ParametricDarks", "ParametricLights", "ParametricHighlights"]

    /// Um ajuste "mestre" com este valor está ligado?
    static func isActive(_ key: String, _ value: String?) -> Bool {
        guard let value else {
            // Sem o valor no arquivo, vale o padrão do Lightroom.
            return neutralNumbers[key].map { $0 != 0 } ?? false
        }
        if let number = Double(value) { return number != 0 }
        return !["", "false", "off", "none"].contains(value)
    }

    // MARK: - O que não descreve a imagem

    /// Versões, nomes, resumos e contas internas do Lightroom.
    static func isMetadata(_ key: String) -> Bool {
        if metadataKeys.contains(key) || DevelopSettings.presetMetadataKeys.contains(key) { return true }
        if key.hasSuffix("Digest") || key.hasSuffix("DigestNoSat") || key.hasSuffix("Version") { return key != "ProcessVersion" }
        return metadataPrefixes.contains { key.hasPrefix($0) }
    }

    private static let metadataKeys: Set<String> = [
        "RawFileName", "HasSettings", "AlreadyApplied", "LookName",
        "CropConstrainToWarp", "CropConstrainToUnitSquare", "CropUnits", "CropUnit", "CropWidth", "CropHeight",
        "DefaultsSpecificToSerial", "DefaultsSpecificToISO", "DefaultAutoTone", "DefaultAutoGray", "DNGIgnoreSidecars",
        "OverrideLookVignette", "GrainSeed", "ToggleStyleAmount", "What",
        "ClipboardOrientation", "ClipboardAspectRatio",
        "LensProfileName", "LensProfileFilename", "LensProfileIsEmbedded",
        // Mapas calculados, sem efeito sozinhos.
        "DepthMapInfo", "RangeMaskMapInfo"
    ]
    private static let metadataPrefixes = ["Upright", "ToneCurveName", "LensProfileMatchKey", "Table_"]

    /// O Lightroom reescreve estes sozinho: nunca contam como edição sua.
    static let neverAnEdit: Set<String> = ["ProcessVersion", "LensProfileSetup"]

    // MARK: - O que pode passar de uma foto para outra

    /// Só o que está aqui é copiado da sua edição de uma foto para outra: luz,
    /// cor, curva, perfil, P&B, nitidez, ruído, vinheta, grão e o liga/desliga
    /// das correções de lente. Recorte, máscaras, retoques, desfoque, HDR,
    /// redução de ruído com IA e tudo o que o app não conhece ficam na foto
    /// de origem.
    static let portableKeys: Set<String> = {
        var keys: Set<String> = [
            "ProcessVersion", "Version", "CompatibleVersion",
            "WhiteBalance", "Temperature", "Tint", "IncrementalTemperature", "IncrementalTint",
            "Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012",
            "Texture", "Clarity2012", "Dehaze", "Vibrance", "Saturation",
            "ParametricShadows", "ParametricDarks", "ParametricLights", "ParametricHighlights",
            "ParametricShadowSplit", "ParametricMidtoneSplit", "ParametricHighlightSplit",
            "CurveRefineSaturation", "ToneCurveName", "ToneCurveName2012",
            "SplitToningShadowHue", "SplitToningShadowSaturation", "SplitToningHighlightHue",
            "SplitToningHighlightSaturation", "SplitToningBalance",
            "ColorGradeMidtoneHue", "ColorGradeMidtoneSat", "ColorGradeGlobalHue", "ColorGradeGlobalSat",
            "ColorGradeShadowLum", "ColorGradeMidtoneLum", "ColorGradeHighlightLum", "ColorGradeGlobalLum",
            "ColorGradeBlending",
            "ShadowTint", "RedHue", "RedSaturation", "GreenHue", "GreenSaturation", "BlueHue", "BlueSaturation",
            "ConvertToGrayscale", "CameraProfile",
            "Sharpness", "SharpenRadius", "SharpenDetail", "SharpenEdgeMasking",
            "LuminanceSmoothing", "LuminanceNoiseReductionDetail", "LuminanceNoiseReductionContrast",
            "ColorNoiseReduction", "ColorNoiseReductionDetail", "ColorNoiseReductionSmoothness",
            "PostCropVignetteAmount", "PostCropVignetteMidpoint", "PostCropVignetteFeather",
            "PostCropVignetteRoundness", "PostCropVignetteStyle", "PostCropVignetteHighlightContrast",
            "OverrideLookVignette",
            "GrainAmount", "GrainSize", "GrainFrequency",
            // Lente: só ligar a correção e a força dela. O perfil é o da lente de cada foto.
            "LensProfileEnable", "LensProfileSetup", "LensProfileDistortionScale", "LensProfileVignettingScale",
            "LensProfileChromaticAberrationScale", "AutoLateralCA", "VignetteAmount", "VignetteMidpoint",
            "DefringePurpleAmount", "DefringePurpleHueLo", "DefringePurpleHueHi",
            "DefringeGreenAmount", "DefringeGreenHueLo", "DefringeGreenHueHi",
            // Processos antigos
            "Exposure", "Contrast", "Shadows", "Brightness", "HighlightRecovery", "FillLight", "Clarity"
        ]
        for color in colors {
            keys.insert("HueAdjustment" + color)
            keys.insert("SaturationAdjustment" + color)
            keys.insert("LuminanceAdjustment" + color)
            keys.insert("GrayMixer" + color)
        }
        return keys
    }()

    /// Blocos liberados: curvas, perfil de cor e Cor do Ponto.
    static let portableElements: Set<String> = curveElements.union(["Look", "PointColors", "ColorVariance"])

    static let curveElements: Set<String> = [
        "ToneCurve", "ToneCurveRed", "ToneCurveGreen", "ToneCurveBlue",
        "ToneCurvePV2012", "ToneCurvePV2012Red", "ToneCurvePV2012Green", "ToneCurvePV2012Blue"
    ]

    /// Pode ir da edição de uma foto para outra?
    public static func isPortable(_ key: String) -> Bool { portableKeys.contains(key) }

    /// O bloco pode ir da edição de uma foto para outra?
    public static func isPortableElement(_ localName: String) -> Bool { portableElements.contains(localName) }

    // MARK: - O que o app conhece

    /// O app sabe o que este ajuste faz?
    static func knows(_ key: String) -> Bool {
        neutralNumbers[key] != nil || neutralTexts[key] != nil || portableKeys.contains(key) || masters[key] != nil
    }

    /// Blocos que o app reconhece (mesmo os que nunca passam de uma foto para outra).
    static let knownElements: Set<String> = portableElements.union([
        "MaskGroupBasedCorrections", "GradientBasedCorrections", "CircularGradientBasedCorrections",
        "PaintBasedCorrections", "RetouchAreas", "RetouchInfo", "RedEyeInfo", "LensBlur", "DepthBasedCorrections",
        "FilterList"
    ])

    /// Ajustes que são edição sua mesmo que o app não saiba o valor neutro
    /// deles (só aparecem quando você usa o recurso).
    static let featurePrefixes = ["Enhance", "LensBlur"]
}
