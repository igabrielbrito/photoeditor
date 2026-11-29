import Foundation

/// Descobre qual preset foi aplicado numa foto editada, comparando os ajustes.
///
/// O XMP não guarda o nome do preset usado. Mas cada preset tem uma
/// "assinatura" (curvas, HSL, color grading, perfil...) que costuma ficar
/// intacta mesmo depois dos retoques de exposição e temperatura.
public enum PresetMatcher {
    /// Ajustes que você costuma mexer foto a foto: não entram na assinatura.
    public static let perPhotoKeys: Set<String> = [
        "Version", "ProcessVersion", "HasSettings", "AlreadyApplied", "HasCrop", "WhiteBalance",
        "Temperature", "Tint", "IncrementalTemperature", "IncrementalTint", "Exposure2012", "Exposure",
        "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012", "Clarity2012",
        "Texture", "Dehaze", "Vibrance", "Saturation", "CropTop", "CropLeft", "CropBottom", "CropRight",
        "CropAngle", "CropConstrainToWarp", "Orientation", "RawFileName", "AutoLateralCA",
        "LensProfileEnable", "LensProfileSetup", "LensProfileName", "LensProfileFilename",
        "LensProfileDigest", "LensProfileIsEmbedded", "LensManualDistortionAmount", "LensProfileDistortionScale",
        "LensProfileVignettingScale", "PerspectiveUpright", "UprightVersion", "UprightCenterMode",
        "UprightCenterNormX", "UprightCenterNormY", "UprightFocalMode", "UprightFocalLength35mm",
        "UprightPreview", "UprightTransformCount", "UprightFourSegmentsCount", "UprightDependentDigest",
        "UprightGuidedDependentDigest", "UprightTransform_0", "UprightTransform_1", "UprightTransform_2",
        "UprightTransform_3", "UprightTransform_4", "UprightTransform_5", "UprightFourSegments_0",
        "UprightFourSegments_1", "UprightFourSegments_2", "UprightFourSegments_3"
    ]

    /// Elementos que mudam foto a foto (máscaras, retoques) e não identificam preset.
    public static let perPhotoElements: Set<String> = [
        "MaskGroupBasedCorrections", "RetouchAreas", "CircularGradientBasedCorrections",
        "GradientBasedCorrections", "PaintBasedCorrections", "History"
    ]

    public static func signatureMatch(of preset: LightroomPreset, in settings: DevelopSettings) -> (score: Double, compared: Int) {
        var compared = 0
        var matched = 0.0
        for (key, presetValue) in preset.settings.values where !perPhotoKeys.contains(key) {
            compared += 1
            guard let value = settings.values[key] else { continue }
            if value == presetValue {
                matched += 1
            } else if let a = DevelopSettings.parseNumber(value), let b = DevelopSettings.parseNumber(presetValue) {
                let tolerance = max(0.5, abs(b) * 0.02)
                if abs(a - b) <= tolerance { matched += 1 }
            }
        }
        for element in preset.settings.elements where !perPhotoElements.contains(element.localName) {
            compared += 1
            if settings.elements.contains(element) { matched += 1 }
        }
        guard compared > 0 else { return (0, 0) }
        return (matched / Double(compared), compared)
    }

    /// O preset que melhor explica os ajustes, se a semelhança for convincente.
    public static func bestMatch(for settings: DevelopSettings, among presets: [LightroomPreset], minimumScore: Double = 0.7, minimumCompared: Int = 3) -> LightroomPreset? {
        var best: (preset: LightroomPreset, score: Double, compared: Int)?
        for preset in presets {
            let result = signatureMatch(of: preset, in: settings)
            guard result.compared >= minimumCompared, result.score >= minimumScore else { continue }
            if best == nil || result.score > best!.score || (result.score == best!.score && result.compared > best!.compared) {
                best = (preset, result.score, result.compared)
            }
        }
        return best?.preset
    }

    /// Dá a cada exemplo sem preset (ou com um preset que não está mais no
    /// perfil) o preset que combina com os ajustes dele.
    public static func rematch(_ examples: [ExampleRecord], presets: [LightroomPreset]) -> [ExampleRecord] {
        guard !presets.isEmpty else { return examples }
        let ids = Set(presets.map(\.id))
        return examples.map { example in
            if let id = example.presetID, ids.contains(id) { return example }
            var updated = example
            updated.presetID = bestMatch(for: example.settings, among: presets)?.id
            return updated
        }
    }
}
