import Foundation

/// Por que a pré-edição ficou assim (mostrado no app e nas palavras-chave).
public enum PlanNote: String, Codable, CaseIterable, Sendable {
    /// Exposição medida no rosto/assunto, não na foto inteira.
    case exposureFromSubject
    /// A correção foi limitada para não estourar o assunto.
    case highlightGuard
    /// Fundo escuro (palco): a correção foi segurada.
    case darkBackground
    /// Pretos compensados para não ficarem lavados.
    case protectedBlacks
    /// Bastidores: preto e branco pela regra do perfil.
    case backstageMonochrome
    /// Cor estranha: preto e branco pela regra do perfil.
    case strangeColorMonochrome
    /// Você costuma deixar fotos assim em preto e branco.
    case learnedMonochrome
    /// Mesmo preset das outras fotos da cena.
    case sceneConsistency
    /// Os dois métodos discordaram do preset.
    case methodsDisagree
    /// Pouca certeza na escolha do preset.
    case lowConfidence
    /// O histórico diz que você não usa P&B em fotos assim: a regra virou sugestão.
    case historyOverrodeRule
    /// Ajuste aprendido para a câmera, a lente e a luz desta foto.
    case learnedCorrection
    /// A mesma temperatura das outras fotos da cena.
    case consistentWhiteBalance
    /// Exposição alinhada com as outras fotos da cena (câmera e luz iguais).
    case consistentExposure
    /// Igual à sua edição da mesma cena neste evento (só a exposição ajustada).
    case eventTemplate
    /// Endireitada (0.7; o app não endireita mais, fica só para ler eventos antigos).
    case leveled
    /// Recorte repetido das suas fotos parecidas.
    case framed
    /// Visual mais natural que o do perfil (intensidade do evento).
    case softened
}

/// Mede a luz que importa numa foto.
public enum ExposureMeter {
    /// Faixa saudável para a luz do assunto (gama): o alvo do evento fica aqui dentro,
    /// mesmo que o evento inteiro tenha sido fotografado escuro ou claro demais.
    public static let healthyKey: ClosedRange<Double> = 0.30...0.62

    /// Luz linear que deve ficar correta.
    public static func keyLinear(_ photo: PhotoAnalysis, bySubject: Bool) -> Double {
        if bySubject, let subject = photo.subject { return subject.keyLinear }
        return photo.exposure.linearLuma
    }

    /// Alvo do evento para a luz do assunto (linear): a mediana, puxada para a faixa saudável.
    public static func subjectTarget(_ medianKeyLinear: Double) -> Double {
        let gamma = pow(max(medianKeyLinear, 0.0001), 1 / 2.2)
        return ExposureStats.linear(Stats.clamp(gamma, healthyKey.lowerBound, healthyKey.upperBound))
    }
}

/// Resultado das proteções de exposição.
public struct ExposureDecision: Equatable, Sendable {
    /// EV somado à exposição de base.
    public var shift: Double
    /// Somado aos Pretos (0 ou negativo).
    public var blacksShift: Double
    public var notes: [PlanNote]

    public init(shift: Double, blacksShift: Double = 0, notes: [PlanNote] = []) {
        self.shift = shift
        self.blacksShift = blacksShift
        self.notes = notes
    }
}

/// Proteções aplicadas a uma correção de exposição:
/// 1. não estourar o assunto (o percentil 95 do assunto não passa do teto);
/// 2. num fundo escuro com o assunto bem iluminado, não clarear quase nada;
/// 3. quando clarear num fundo escuro, baixar os pretos para não lavar.
public enum ExposureGuard {
    /// Teto para as partes claras do assunto (linear ≈ 0,94 em gama).
    public static let highlightCeiling = ExposureStats.linear(0.94)
    /// Correção máxima para cima num palco com o assunto já bem exposto.
    public static let lowKeyCap = 0.3

    /// - Parameters:
    ///   - shift: correção proposta (EV) sobre `base`.
    ///   - base: exposição que já seria aplicada sem a correção (a do preset, por exemplo).
    public static func apply(shift proposed: Double, base: Double, photo: PhotoAnalysis, settings: EditingSettings) -> ExposureDecision {
        var shift = proposed
        var notes: [PlanNote] = []
        let subject = settings.exposureBySubject ? photo.subject : nil

        if shift > 0, settings.protectHighlights {
            if let subject {
                let limit = log2(highlightCeiling / max(subject.p95Linear, 0.0001)) - base
                if shift > limit {
                    shift = max(0, limit)
                    notes.append(.highlightGuard)
                }
            } else if photo.exposure.highlightClip > 0.03 {
                let limited = min(shift, 0.2)
                if limited < shift { notes.append(.highlightGuard) }
                shift = limited
            }
        }

        if shift > 0, settings.protectBlacks, let subject, subject.isLowKey, subject.keyLuma >= 0.28, shift > lowKeyCap {
            shift = lowKeyCap
            notes.append(.darkBackground)
        }

        var blacks = 0.0
        if shift > 0.2, settings.protectBlacks {
            let darkBackground = subject.map { $0.isLowKey || $0.backgroundLuma < 0.2 } ?? (photo.exposure.shadowClip > 0.25 || photo.exposure.meanLuma < 0.15)
            if darkBackground {
                blacks = -min(30, (18 * shift).rounded())
                if blacks < 0 { notes.append(.protectedBlacks) }
            }
        }
        return ExposureDecision(shift: shift, blacksShift: blacks, notes: notes)
    }
}
