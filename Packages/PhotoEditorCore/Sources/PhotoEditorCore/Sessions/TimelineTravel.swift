import Foundation

/// A lente da linha do tempo: a parte do dia que a grade mostra.
public enum TimelineLens {
    /// Onde desenhar a lente. Num evento grande, a parte à vista teria um ou
    /// dois pontos de largura: ela nunca fica menor que `minimum`.
    /// - Parameters:
    ///   - from: a posição da primeira foto à vista, de 0 a 1.
    ///   - to: a da última.
    ///   - width: a largura da linha do tempo.
    public static func frame(from: Double, to: Double, width: Double, minimum: Double) -> (x: Double, width: Double) {
        guard width > 0 else { return (0, 0) }
        let real = max(0, to - from) * width
        let size = min(width, max(minimum, real))
        let middle = (from + to) / 2 * width
        return (min(width - size, max(0, middle - size / 2)), size)
    }
}

/// Rolar em cima da linha do tempo anda pelo dia, e não linha por linha.
public struct TimelineTravel: Equatable, Sendable {
    /// Onde a pessoa está no dia, de 0 a 1.
    public private(set) var position = 0.0
    private var lastTime = -Double.infinity

    /// Parou por mais que isto: a próxima rolagem começa de onde a grade está.
    static let pause = 0.4
    /// Quanto a lente anda por ponto rolado, num evento grande.
    static let pace = 0.5

    public init() {}

    /// - Parameters:
    ///   - delta: quanto rolar, em pontos (positivo = mais tarde).
    ///   - middle: o meio da parte à vista agora.
    ///   - width: a largura da linha do tempo.
    ///   - content: a altura da grade inteira. Num evento pequeno, rolar aqui
    ///     anda o mesmo que rolar nas fotos.
    public mutating func scroll(_ delta: Double, from middle: Double, width: Double, content: Double, at time: Double) -> Double {
        guard width > 0 else { return position }
        if time - lastTime > Self.pause { position = middle }
        lastTime = time
        let pace = max(Self.pace, content > 0 ? width / content : 0)
        position = min(1, max(0, position + delta * pace / width))
        return position
    }
}
