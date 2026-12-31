import Foundation

/// Quanto a mão precisa andar para decidir uma foto na revisão, de firme (um
/// movimento largo) a leve (um toque).
///
/// Numa janela de 1.512 pontos, a 0.10.0 pedia uns 600 pontos do ponteiro e a
/// 0.11, uns 120, que é o nível mais leve daqui. O padrão fica no meio, mais
/// perto do leve.
public enum GestureSensitivity: Int, CaseIterable, Codable, Sendable {
    case veryFirm = 1, firm, balanced, light, veryLight

    /// Quanto o ponteiro deste Mac corre além do normal. Com ele rápido nos
    /// Ajustes do Sistema, a mesma mão anda mais na tela, e a distância pedida
    /// cresce junto: um centímetro do dedo vale quase o mesmo em qualquer Mac.
    /// - Parameter speed: "Velocidade do cursor", de 0 a 3. O Mac vem em 0,6875
    ///   (nil = ninguém mudou).
    public static func reach(pointerSpeed speed: Double?) -> Double {
        // Negativo é a aceleração desligada, com um mouse.
        guard let speed, speed >= 0, speed.isFinite else { return 1 }
        return min(1.6, max(0.8, 1 + (speed - 0.6875) * 0.26))
    }

    /// Só movendo o ponteiro, sem clicar.
    public func pointerDistance(width: Double, reach: Double = 1) -> Double {
        let (part, least, most): (Double, Double, Double)
        switch self {
        case .veryFirm: (part, least, most) = (0.28, 300, 430)
        case .firm: (part, least, most) = (0.21, 230, 330)
        case .balanced: (part, least, most) = (0.16, 175, 250)
        case .light: (part, least, most) = (0.12, 130, 200)
        case .veryLight: (part, least, most) = (0.08, 100, 170)
        }
        // Numa janela estreita, o gesto ainda cabe a partir do meio.
        return min(width * 0.36, min(most, max(least, width * part)) * reach)
    }

    /// Tremor da mão que ainda conta como parado, em pontos.
    var tremor: Double { self == .veryLight ? 6 : 12 }

    /// Dois dedos no trackpad.
    public var swipeDistance: Double {
        switch self {
        case .veryFirm: return 210
        case .firm: return 165
        case .balanced: return 130
        case .light: return 105
        case .veryLight: return 80
        }
    }

    /// Arrastando a foto com o botão apertado.
    public func dragDistance(width: Double) -> Double {
        switch self {
        case .veryFirm: return max(190, width * 0.16)
        case .firm: return max(160, width * 0.13)
        case .balanced: return max(130, width * 0.10)
        case .light: return max(110, width * 0.085)
        case .veryLight: return max(90, width * 0.07)
        }
    }

    /// Jogando a foto: onde ela pararia pela velocidade em que foi solta.
    public func flingDistance(width: Double) -> Double {
        switch self {
        case .veryFirm: return max(480, width * 0.42)
        case .firm: return max(410, width * 0.36)
        case .balanced: return max(340, width * 0.30)
        case .light: return max(310, width * 0.27)
        case .veryLight: return max(280, width * 0.24)
        }
    }

    /// Quanto a foto acompanha a mão (−1 … 1): no começo ela quase não sai do
    /// lugar, para um toque sem querer não parecer uma decisão.
    public static func follow(_ progress: Double) -> Double {
        let amount = min(1, abs(progress))
        return (progress < 0 ? -1 : 1) * amount * (0.35 + 0.65 * amount)
    }
}
