import Foundation
import PhotoEditorCore

// O brilho em volta da janela é a identidade do app: acende sempre que ele trabalha.
public extension AppModel {
    /// Como a animação da análise deve rodar agora (preferência + energia + acessibilidade).
    var glowPolicy: GlowPolicy {
        GlowPolicy.resolve(
            preferences.analysisAnimation,
            onAC: power.onAC,
            lowPower: power.lowPowerMode,
            reduceMotion: mac.reducesMotion
        )
    }

    /// Algo está analisando ou aprendendo (importação, reanálise, exemplos, treino, exportações).
    var isWorking: Bool {
        learning != nil || training != nil || exports.isReading || jobs.values.contains(where: \.isRunning)
    }

    /// Brilho em volta da janela para o trabalho em andamento, em qualquer tela.
    var workGlow: GlowState {
        let policy = glowPolicy
        let busy = isWorking || workGlowFlashing
        guard busy || workGlowSettling else {
            return GlowState(active: false, settled: false, tempo: 0, pulses: workPulses, policy: policy)
        }
        var tempo = 0.45
        if let running = jobs.first(where: { $0.value.isRunning }) {
            tempo = min(1, (live[running.key]?.rate ?? 2) / 8)
        } else if let training {
            tempo = 0.3 + 0.5 * training.fraction
        } else if learning != nil || exports.isReading {
            tempo = 0.6
        }
        return GlowState(active: true, settled: !busy, tempo: tempo, pulses: workPulses, policy: policy)
    }

    /// O trabalho terminou: as cores assentam e o brilho apaga.
    func settleWorkGlow() {
        workGlowToken += 1
        let token = workGlowToken
        workGlowFlashing = false
        workGlowSettling = true
        workPulses += 1
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.workGlowToken == token else { return }
            self.workGlowSettling = false
        }
    }

    /// Um trabalho rápido: acende, ondula e assenta.
    func flashWorkGlow() {
        workGlowToken += 1
        let token = workGlowToken
        workGlowSettling = false
        workGlowFlashing = true
        workPulses += 2
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            guard let self, self.workGlowToken == token else { return }
            if self.isWorking {
                self.workGlowFlashing = false
            } else {
                self.settleWorkGlow()
            }
        }
    }
}
