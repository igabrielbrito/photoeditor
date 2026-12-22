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

    /// O que uma edição tem de próprio: só os ajustes que fazem algo na foto
    /// (os zerados estão em todas e não dizem nada).
    public struct Signature: Equatable, Sendable {
        /// Curvas, HSL, gradação, perfil: raramente mudam depois do preset.
        var style: [String: String]
        /// Contraste, realces, claridade...: você mexe foto a foto.
        var tone: [String: String]

        public init(_ settings: DevelopSettings) {
            let active = DevelopComparison.active(settings)
            style = active.filter { key, _ in
                key.hasPrefix("@") ? !perPhotoElements.contains(String(key.dropFirst())) : !perPhotoKeys.contains(key)
            }
            tone = active.filter { key, _ in toneKeys.contains(key) }
        }
    }

    private static let toneKeys: Set<String> = [
        "Exposure2012", "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012",
        "Clarity2012", "Texture", "Dehaze", "Vibrance", "Saturation"
    ]

    /// Quanto um preset explica uma edição.
    public struct Match: Equatable, Sendable {
        /// Quanto do preset está na edição (0–1).
        public var share: Double
        /// Semelhança dos dois lados (0–1): cai também quando a edição tem
        /// ajustes que o preset não explica.
        public var likeness: Double
        /// Quantos ajustes do preset foram comparados.
        public var compared: Int
    }

    public static func match(_ preset: Signature, _ edit: Signature) -> Match {
        // Um preset só de luz e contraste não tem estilo próprio: aí contam os ajustes de tom.
        let usesTone = preset.style.count < minimumCompared
        let own = usesTone ? preset.style.merging(preset.tone) { a, _ in a } : preset.style
        let other = usesTone ? edit.style.merging(edit.tone) { a, _ in a } : edit.style
        guard !own.isEmpty else { return Match(share: 0, likeness: 0, compared: 0) }
        let matched = Double(own.filter { key, value in other[key].map { same(key, value, $0) } ?? false }.count)
        return Match(share: matched / Double(own.count), likeness: 2 * matched / Double(own.count + other.count), compared: own.count)
    }

    private static func same(_ key: String, _ a: String, _ b: String) -> Bool {
        // No perfil criativo vale o nome (a intensidade você pode ter mudado).
        if key == "@Look" { return a.components(separatedBy: "|").first == b.components(separatedBy: "|").first }
        if DevelopComparison.same(key, a, b) { return true }
        guard let x = Double(a), let y = Double(b) else { return false }
        return abs(x - y) <= max(0.5, abs(x) * 0.02)
    }

    static let minimumCompared = 3
    /// Quanto do preset precisa estar na edição para o app o reconhecer.
    static let minimumShare = 0.7

    /// O preset que melhor explica os ajustes, se a semelhança for convincente.
    public static func bestMatch(for settings: DevelopSettings, among presets: [LightroomPreset]) -> LightroomPreset? {
        Library(presets).bestMatch(for: Signature(settings))
    }

    /// Os presets do perfil, com a assinatura de cada um calculada uma vez.
    public struct Library: Sendable {
        /// Em ordem fixa: no empate, a escolha é sempre a mesma.
        let entries: [(preset: LightroomPreset, signature: Signature)]

        public init(_ presets: [LightroomPreset]) {
            entries = presets.sorted { ($0.name, $0.id) < ($1.name, $1.id) }.map { ($0, Signature($0.settings)) }
        }

        public func bestMatch(for edit: Signature) -> LightroomPreset? {
            var best: (preset: LightroomPreset, match: Match)?
            for (preset, signature) in entries {
                let match = PresetMatcher.match(signature, edit)
                guard match.compared >= minimumCompared, match.share >= minimumShare else { continue }
                if let current = best?.match, (match.likeness, match.compared) <= (current.likeness, current.compared) { continue }
                best = (preset, match)
            }
            return best?.preset
        }
    }

    /// Dá a cada exemplo sem preset (ou com um preset que não está mais no
    /// perfil) o preset que combina com os ajustes dele.
    public static func rematch(_ examples: [ExampleRecord], presets: [LightroomPreset]) -> [ExampleRecord] {
        guard !presets.isEmpty else { return examples }
        let ids = Set(presets.map(\.id)), library = Library(presets)
        return examples.map { example in
            if let id = example.presetID, ids.contains(id) { return example }
            var updated = example
            updated.presetID = library.bestMatch(for: Signature(example.settings))?.id
            return updated
        }
    }
}
