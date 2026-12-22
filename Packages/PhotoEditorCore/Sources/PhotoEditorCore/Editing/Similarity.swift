import Foundation

/// O que decide se duas fotos se parecem, além da impressão digital: luz, cor
/// e cena. Fica calculado, porque o treino compara todas com todas muitas vezes.
struct PhotoTraits: Sendable {
    // `nan` = a foto não tem essa informação, e ela não entra na conta.
    private var iso = Double.nan
    private var luma: Double
    private var mired = Double.nan
    private var subject = Double.nan, background = 0.0
    private var saturation = Double.nan, strangeColor = 0.0
    private var backstage = Double.nan, stage = 0.0

    init(_ photo: PhotoAnalysis, scene: SceneAssessment?) {
        if let value = photo.iso, value > 0 { iso = log2(value) }
        luma = photo.exposure.meanLuma
        if let kelvin = photo.asShotTemperature { mired = Stats.mired(kelvin) }
        if let stats = photo.subject { (subject, background) = (stats.keyLuma, stats.backgroundLuma) }
        if let color = photo.color { (saturation, strangeColor) = (color.saturation, color.strangeColorScore) }
        if let scene { (backstage, stage) = (scene.backstage, scene.stage) }
    }

    /// Quanto as duas diferem, com os pesos do perfil.
    func difference(to other: PhotoTraits, _ weights: NeighborWeights) -> Double {
        var total = weights.luma * abs(luma - other.luma)
        // Uma conta com `nan` dá `nan`, que é diferente de si mesmo.
        let iso = abs(iso - other.iso)
        if iso == iso { total += weights.iso * iso }
        let mired = abs(mired - other.mired)
        if mired == mired { total += weights.whiteBalance * mired }
        let subject = abs(subject - other.subject) + 0.5 * abs(background - other.background)
        if subject == subject { total += weights.subject * subject }
        let color = abs(saturation - other.saturation) * 2 + abs(strangeColor - other.strangeColor)
        if color == color { total += weights.color * color }
        let scene = abs(backstage - other.backstage) + 0.5 * abs(stage - other.stage)
        if scene == scene { total += weights.scene * scene }
        return total
    }
}

extension Array where Element == Double {
    /// As posições dos menores valores, do menor para o maior (num empate, a
    /// que vem antes). O que não é número fica de fora.
    func indicesOfSmallest(_ count: Int) -> [Int] {
        guard count > 0 else { return [] }
        var best: [Int] = []
        best.reserveCapacity(count + 1)
        var limit = Double.infinity
        for (index, value) in enumerated() where value < limit {
            var low = 0, high = best.count
            while low < high {
                let middle = (low + high) / 2
                if self[best[middle]] <= value { low = middle + 1 } else { high = middle }
            }
            best.insert(index, at: low)
            if best.count > count { best.removeLast() }
            if best.count == count { limit = self[best[count - 1]] }
        }
        return best
    }
}
