import AppKit
import Foundation
import IOKit.ps
import Observation

/// Tomada/bateria e Modo de Pouca Energia (consultados a cada poucos segundos).
@Observable
@MainActor
final class PowerMonitor {
    static let shared = PowerMonitor()

    private(set) var onAC = true
    private(set) var lowPowerMode = false
    @ObservationIgnored private var timer: Timer?

    init() {
        refresh()
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let ac = Self.readOnAC()
        if ac != onAC { onAC = ac }
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        if low != lowPowerMode { lowPowerMode = low }
    }

    nonisolated static func readOnAC() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return (type as String) != "Battery Power"
    }
}

/// Quantos núcleos e com que prioridade a análise roda.
struct AnalysisPlan: Sendable, Equatable {
    var concurrency: Int
    var priority: TaskPriority
    var label: String

    static func resolve(_ speed: AnalysisSpeed, onAC: Bool, lowPower: Bool) -> AnalysisPlan {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let maximum = AnalysisPlan(concurrency: max(2, cores - 2), priority: .userInitiated, label: "Máxima")
        let balanced = AnalysisPlan(concurrency: max(2, cores / 2), priority: .medium, label: "Equilibrada")
        let economic = AnalysisPlan(concurrency: 2, priority: .utility, label: "Econômica")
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
struct GlowPolicy: Equatable {
    var enabled: Bool
    /// Usa brilho HDR (EDR) nas telas que suportam.
    var hdr: Bool
    /// Fração do brilho HDR disponível a usar (1 = máximo).
    var headroomFactor: Double
    var frameRate: Int
    /// 1 = movimento normal; menor com "Reduzir movimento".
    var motion: Double
    var label: String

    static let disabled = GlowPolicy(enabled: false, hdr: false, headroomFactor: 0, frameRate: 0, motion: 0, label: "Desligada")

    static func resolve(_ animation: AnalysisAnimation, onAC: Bool, lowPower: Bool, reduceMotion: Bool) -> GlowPolicy {
        switch animation {
        case .off:
            return .disabled
        case .simple, .full:
            if lowPower || reduceMotion {
                return GlowPolicy(enabled: true, hdr: false, headroomFactor: 1, frameRate: 30, motion: reduceMotion ? 0.25 : 0.6, label: "Simples")
            }
            let hdr = animation == .full
            return GlowPolicy(
                enabled: true,
                hdr: hdr,
                headroomFactor: hdr ? (onAC ? 1 : 0.6) : 1,
                frameRate: onAC ? 120 : 60,
                motion: 1,
                label: hdr ? "Completa" : "Simples"
            )
        }
    }
}

/// Impede o Mac de dormir (e, opcionalmente, a tela de apagar) enquanto algo importante roda.
@MainActor
final class SleepGuard {
    private var token: NSObjectProtocol?

    func begin(keepDisplayOn: Bool, reason: String) {
        end()
        var options: ProcessInfo.ActivityOptions = [.userInitiated, .idleSystemSleepDisabled]
        if keepDisplayOn { options.insert(.idleDisplaySleepDisabled) }
        token = ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
    }

    func end() {
        if let token { ProcessInfo.processInfo.endActivity(token) }
        token = nil
    }
}
