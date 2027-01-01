import AppKit
import Foundation
import Observation
import PhotoEditorCore
import PhotoEditorModel

/// Simula uma importação (cópia → análise → seleção → gravação) com dados
/// de exemplo. Usado na prévia da animação (Ajustes) e no modo demonstração.
@Observable
@MainActor
final class AnalysisSimulator {
    var progress = JobProgress(phase: .scanning)
    var live = LiveAnalysis()
    /// Recebe cada atualização (o modo demonstração repassa ao estado do app).
    @ObservationIgnored var onUpdate: ((JobProgress, LiveAnalysis) -> Void)?
    @ObservationIgnored var loops = true

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var thumbnails: [URL] = []
    @ObservationIgnored private var tick = 0
    private let total: Int
    private let presets = ["Palco Quente", "Louvor Suave", "Pregação Natural"]

    init(total: Int = 96) {
        self.total = total
    }

    func start() {
        if thumbnails.isEmpty { thumbnails = SampleImages.thumbnails(count: 24) }
        restart()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func restart() {
        tick = 0
        live = LiveAnalysis()
        progress = JobProgress(phase: .copying, total: total, bytesTotal: Int64(total) * 26_000_000)
        publish()
    }

    private func step() {
        tick += 1
        let now = Date()
        switch progress.phase {
        case .scanning:
            restart()
        case .copying:
            progress.completed = min(total, progress.completed + 2)
            progress.bytesDone = Int64(progress.completed) * 26_000_000
            live.apply(.copying(fileName: fileName(progress.completed), bytesPerSecond: 118_000_000), now: now)
            if progress.completed >= total {
                progress = JobProgress(phase: .analyzing, total: total)
                live.apply(.analysisStarted(total: total, exampleCount: 1240, method: .combined, presetName: nil), now: now)
            }
        case .analyzing:
            let index = progress.completed
            if index < total {
                progress.completed += 1
                let blurry = index % 13 == 7
                let backstage = index % 9 == 4
                let preset = backstage ? "Preto e Branco" : presets[(index / 5) % presets.count]
                live.apply(.analyzed(PhotoActivity(
                    id: fileName(index),
                    thumbnail: thumbnails[index % max(thumbnails.count, 1)],
                    faces: index % 3 == 0 ? 2 : 0,
                    iso: 3200,
                    likelyBlurry: blurry,
                    overexposed: false,
                    presetName: preset,
                    reference: fileName(index + 400),
                    exposure: index % 2 == 0 ? 0.35 : -0.15,
                    denoise: index % 4 == 0,
                    scene: backstage ? .backstage : (index % 3 == 0 ? .stage : nil),
                    equipment: backstage ? (index % 2 == 0 ? "camera" : "soundDesk") : nil,
                    monochrome: backstage,
                    suggestion: index % 11 == 3,
                    smiling: index % 6 == 0,
                    handsRaised: index % 8 == 2,
                    subjectExposure: index % 3 == 0,
                    protectedBlacks: index % 5 == 0
                )), now: now)
            } else {
                // Segunda passada nas rajadas, como na importação de verdade.
                progress = JobProgress(phase: .refining, total: 18)
                live.apply(.refining(total: 18), now: now)
            }
        case .refining:
            progress.completed = min(progress.total, progress.completed + 1)
            if progress.completed >= progress.total {
                progress = JobProgress(phase: .deciding)
                live.apply(.decided(DecisionSummary(kept: total - 21, rejected: 21, reasons: [.blurry: 7, .duplicate: 11, .badExpression: 3], sequences: 9, presetUsage: [:], denoiseSuggested: total / 4, monochrome: total / 9, suggestions: total / 11, needsReview: 4)), now: now)
            }
        case .editing:
            progress = JobProgress(phase: .writing, total: total)
        case .deciding:
            if tick % 12 == 0 {
                progress = JobProgress(phase: .writing, total: total)
                live.apply(.writing, now: now)
            }
        case .writing:
            progress.completed = min(total, progress.completed + 12)
            if progress.completed >= total {
                progress = JobProgress(phase: .done, completed: total, total: total)
            }
        case .done:
            if loops, tick % 60 == 0 { restart() }
        case .failed:
            break
        }
        publish()
    }

    private func publish() {
        onUpdate?(progress, live)
    }

    private func fileName(_ index: Int) -> String {
        String(format: "IMG_%04ld.CR2", 4200 + index)
    }
}
