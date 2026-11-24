import Foundation

/// O que você mudou no Lightroom em relação ao que o app tinha feito.
///
/// Mostrado depois de "Aprender com as Correções": deixa claro o que o app
/// vai fazer diferente da próxima vez.
public struct CorrectionSummary: Equatable, Sendable {
    public struct Change: Equatable, Sendable {
        public var key: String
        /// Mudança média (com sinal). Temperatura em Kelvin.
        public var mean: Double
        /// Fotos em que você mexeu neste ajuste.
        public var count: Int
    }

    /// Fotos comparadas (que o app tinha pré-editado e você editou).
    public var photoCount: Int
    /// Fotos em que você trocou o preset.
    public var presetChanged: Int
    /// Fotos que você passou para P&B (ou tirou do P&B).
    public var toMonochrome: Int
    public var fromMonochrome: Int
    /// Mudanças mais importantes primeiro.
    public var changes: [Change]

    static let keys = ["Exposure2012", "Temperature", "Tint", "Contrast2012", "Highlights2012", "Shadows2012", "Whites2012", "Blacks2012", "Clarity2012", "Texture", "Dehaze", "Vibrance", "Saturation", "Sharpness"]

    /// - Parameter pairs: (o que o app gravou, o que você deixou).
    public static func compute(_ pairs: [(app: DevelopSettings, appPresetID: String?, final: DevelopSettings, finalPresetID: String?)]) -> CorrectionSummary {
        var presetChanged = 0, toMonochrome = 0, fromMonochrome = 0
        var sums: [String: Double] = [:]
        var counts: [String: Int] = [:]
        for pair in pairs {
            if let before = pair.appPresetID, let after = pair.finalPresetID, before != after { presetChanged += 1 }
            let wasMono = Monochrome.isMonochrome(pair.app), isMono = Monochrome.isMonochrome(pair.final)
            if !wasMono && isMono { toMonochrome += 1 }
            if wasMono && !isMono { fromMonochrome += 1 }
            for key in keys {
                let before = pair.app.double(key) ?? ResidualCorrector.defaultValue(key)
                let after = pair.final.double(key) ?? ResidualCorrector.defaultValue(key)
                guard pair.app.values[key] != nil || pair.final.values[key] != nil else { continue }
                let difference = after - before
                let minimum: Double = key == "Exposure2012" ? 0.04 : (key == "Temperature" ? 40 : 1)
                guard abs(difference) >= minimum else { continue }
                sums[key, default: 0] += difference
                counts[key, default: 0] += 1
            }
        }
        let total = max(pairs.count, 1)
        let changes = keys.compactMap { key -> Change? in
            guard let count = counts[key], let sum = sums[key], count * 10 >= total else { return nil }
            return Change(key: key, mean: sum / Double(count), count: count)
        }.sorted { lhs, rhs in
            Double(lhs.count) * abs(lhs.mean) / CorrectorTrainer.scale(lhs.key == "Temperature" ? "TemperatureKelvin" : lhs.key)
                > Double(rhs.count) * abs(rhs.mean) / CorrectorTrainer.scale(rhs.key == "Temperature" ? "TemperatureKelvin" : rhs.key)
        }
        return CorrectionSummary(photoCount: pairs.count, presetChanged: presetChanged, toMonochrome: toMonochrome, fromMonochrome: fromMonochrome, changes: changes)
    }
}
