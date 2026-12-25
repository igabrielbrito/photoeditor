import Foundation
import Observation
import PhotoEditorCore

/// Tomada/bateria e Modo de Pouca Energia (o app atualiza a cada poucos segundos).
@Observable
@MainActor
public final class PowerState {
    public private(set) var onAC = true
    public private(set) var lowPowerMode = false

    public init() {}

    public func update(onAC: Bool, lowPowerMode: Bool) {
        if onAC != self.onAC { self.onAC = onAC }
        if lowPowerMode != self.lowPowerMode { self.lowPowerMode = lowPowerMode }
    }
}

/// Quantos núcleos e com que prioridade a análise roda.
public struct AnalysisPlan: Sendable, Equatable {
    public var concurrency: Int
    public var priority: TaskPriority
    public var label: String

    public init(concurrency: Int, priority: TaskPriority, label: String) {
        self.concurrency = concurrency
        self.priority = priority
        self.label = label
    }

    public static func resolve(_ speed: AnalysisSpeed, onAC: Bool, lowPower: Bool, cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> AnalysisPlan {
        let maximum = AnalysisPlan(concurrency: max(2, cores - 2), priority: .userInitiated, label: tr("Máxima"))
        let balanced = AnalysisPlan(concurrency: max(2, cores / 2), priority: .medium, label: tr("Equilibrada"))
        let economic = AnalysisPlan(concurrency: 2, priority: .utility, label: tr("Econômica"))
        switch speed {
        case .maximum: return maximum
        case .economic: return economic
        case .automatic:
            if lowPower { return economic }
            return onAC ? maximum : balanced
        }
    }
}

/// Como a animação da análise deve rodar agora.
public struct GlowPolicy: Equatable, Sendable {
    public var enabled: Bool
    /// Usa brilho HDR (EDR) nas telas que suportam.
    public var hdr: Bool
    /// Fração do brilho HDR disponível a usar (1 = máximo).
    public var headroomFactor: Double
    public var frameRate: Int
    /// 1 = movimento normal; menor com "Reduzir movimento".
    public var motion: Double
    public var label: String

    public init(enabled: Bool, hdr: Bool, headroomFactor: Double, frameRate: Int, motion: Double, label: String) {
        self.enabled = enabled
        self.hdr = hdr
        self.headroomFactor = headroomFactor
        self.frameRate = frameRate
        self.motion = motion
        self.label = label
    }

    public static let disabled = GlowPolicy(enabled: false, hdr: false, headroomFactor: 0, frameRate: 0, motion: 0, label: tr("Desligada"))

    public static func resolve(_ animation: AnalysisAnimation, onAC: Bool, lowPower: Bool, reduceMotion: Bool) -> GlowPolicy {
        switch animation {
        case .off:
            return .disabled
        case .simple, .full:
            if lowPower || reduceMotion {
                return GlowPolicy(enabled: true, hdr: false, headroomFactor: 1, frameRate: 30, motion: reduceMotion ? 0.25 : 0.6, label: tr("Simples"))
            }
            let hdr = animation == .full
            return GlowPolicy(
                enabled: true,
                hdr: hdr,
                headroomFactor: hdr ? (onAC ? 1 : 0.6) : 1,
                frameRate: onAC ? 120 : 60,
                motion: 1,
                label: hdr ? tr("Completa") : tr("Simples")
            )
        }
    }
}

/// Estado desejado do brilho em volta da janela.
public struct GlowState: Equatable, Sendable {
    public var active: Bool
    /// O trabalho terminou: as cores assentam e o brilho apaga.
    public var settled: Bool
    /// Ritmo do trabalho (0–1): acelera o fluxo das cores.
    public var tempo: Double
    /// Muda a cada acontecimento que merece uma ondulação.
    public var pulses: Int
    public var policy: GlowPolicy

    public init(active: Bool, settled: Bool, tempo: Double, pulses: Int, policy: GlowPolicy) {
        self.active = active
        self.settled = settled
        self.tempo = tempo
        self.pulses = pulses
        self.policy = policy
    }
}
