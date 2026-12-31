import Foundation

/// A "impressão digital" da foto: números que o macOS calcula para dizer se
/// duas fotos se parecem. Só dá para comparar as feitas com a mesma conta.
public enum FeaturePrint {
    /// A conta que o app usa, sempre a mesma: a revisão 2 do Vision. Se a
    /// Apple lançar outra, o app continua nesta até ela deixar de existir.
    public static let revision = 2

    /// A conta usada numa impressão. As fotos analisadas antes de o app
    /// gravar a versão são reconhecidas pelo tamanho.
    public static func revision(stored: Int?, count: Int) -> Int? {
        if let stored { return stored }
        switch count {
        case 768: return 2
        case 2048: return 1
        default: return nil
        }
    }

    /// Distância entre duas fotos; nil quando elas não se comparam.
    public static func distance(_ a: [Float], _ revisionA: Int?, _ b: [Float], _ revisionB: Int?) -> Double? {
        guard !a.isEmpty, a.count == b.count,
              revision(stored: revisionA, count: a.count) == revision(stored: revisionB, count: b.count) else { return nil }
        return Stats.euclideanDistance(a, b)
    }
}

public extension PhotoAnalysis {
    /// Distância até outra foto; nil quando não dá para comparar.
    func printDistance(to other: PhotoAnalysis) -> Double? {
        guard let a = featurePrint, let b = other.featurePrint else { return nil }
        return FeaturePrint.distance(a, printRevision, b, other.printRevision)
    }

    /// A impressão digital foi feita com a conta em uso neste Mac?
    func hasPrint(revision: Int) -> Bool {
        guard let featurePrint, !featurePrint.isEmpty else { return false }
        return FeaturePrint.revision(stored: printRevision, count: featurePrint.count) == revision
    }
}
