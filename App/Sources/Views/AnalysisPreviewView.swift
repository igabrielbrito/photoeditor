import PhotoEditorCore
import PhotoEditorModel
import SwiftUI

/// Janela de prévia: uma importação simulada, com a tela de análise e o
/// brilho exatamente como aparecem numa importação de verdade.
struct AnalysisPreviewView: View {
    @Environment(AppModel.self) private var model
    @State private var simulator = AnalysisSimulator()

    private var glowState: GlowState {
        let progress = simulator.progress
        let tempo: Double = progress.phase == .copying
            ? min(1, (simulator.live.copySpeed ?? 60_000_000) / 150_000_000)
            : min(1, simulator.live.rate / 8)
        return GlowState(
            active: progress.isRunning || progress.phase == .done,
            settled: progress.phase == .done,
            tempo: tempo,
            pulses: simulator.live.pulses,
            policy: model.glowPolicy
        )
    }

    var body: some View {
        AnalysisStage(
            eventName: "Culto Domingo Noite",
            progress: simulator.progress,
            live: simulator.live,
            toReview: 0,
            onPause: { simulator.start() },
            onShowPhotos: { simulator.start() },
            onReview: { simulator.start() },
            onOpenLightroom: nil
        )
        .overlay {
            if glowState.policy.enabled {
                EDRGlow(state: glowState)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .frame(minWidth: 820, minHeight: 600)
        .navigationTitle("Prévia da Análise")
        .navigationSubtitle("Dados de exemplo · animação \(model.glowPolicy.label.lowercased())")
        .onAppear { simulator.start() }
        .onDisappear { simulator.stop() }
    }
}
