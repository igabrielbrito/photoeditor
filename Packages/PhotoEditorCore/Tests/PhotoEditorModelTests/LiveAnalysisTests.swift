import PhotoEditorCore
import XCTest
@testable import PhotoEditorModel

/// O que a tela de análise mostra enquanto as fotos passam.
final class LiveAnalysisTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func photo(_ index: Int, blurry: Bool = false) -> PipelineEvent {
        .analyzed(PhotoActivity(
            id: "IMG_\(index).CR2", thumbnail: URL(fileURLWithPath: "/tmp/\(index).jpg"), faces: 1, iso: 800, likelyBlurry: blurry,
            overexposed: false, presetName: "Louvor", reference: nil, exposure: nil, denoise: false
        ))
    }

    /// O número grande não cai mais para zero perto do fim.
    func testTheBigNumberNeverFallsAfterTheAnalysis() {
        var live = LiveAnalysis()
        live.apply(.analysisStarted(total: 806, exampleCount: 0, method: nil, presetName: nil), now: start)
        let steps: [JobProgress] = [
            JobProgress(phase: .analyzing, completed: 0, total: 806),
            JobProgress(phase: .analyzing, completed: 806, total: 806),
            JobProgress(phase: .refining, completed: 0, total: 18),
            JobProgress(phase: .refining, completed: 18, total: 18),
            JobProgress(phase: .deciding),
            JobProgress(phase: .writing, completed: 0, total: 806),
            JobProgress(phase: .writing, completed: 806, total: 806)
        ]
        let numbers = steps.compactMap { live.counter($0)?.number }
        XCTAssertEqual(numbers, [0, 806, 806, 806, 806, 806, 806])
        XCTAssertEqual(live.counter(steps[2])?.caption, "fotos analisadas")
        XCTAssertEqual(live.counter(JobProgress(phase: .copying, completed: 12, total: 1236))?.caption, "de 1.236 fotos copiadas")
        XCTAssertNil(live.counter(JobProgress(phase: .scanning)))
        XCTAssertNil(live.counter(JobProgress(phase: .done, completed: 806, total: 806)))
    }

    /// Dá para ler cada linha: as fotos passam mais rápido que isso.
    func testEachLineStaysLongEnoughToRead() {
        var live = LiveAnalysis()
        live.apply(.analysisStarted(total: 100, exampleCount: 0, method: nil, presetName: nil), now: start)
        var changes: [TimeInterval] = [], last = live.line
        for step in 1...100 {
            let moment = Double(step) * 0.12
            live.apply(photo(step, blurry: step % 9 == 0), now: start.addingTimeInterval(moment))
            if live.line != last {
                changes.append(moment)
                last = live.line
            }
        }
        XCTAssertGreaterThan(changes.count, 3)
        for (a, b) in zip([0] + changes, changes) { XCTAssertGreaterThanOrEqual(b - a, LiveAnalysis.warningInterval - 0.001) }
        XCTAssertEqual(live.analyzed, 100, "as contagens não esperam a linha")
        XCTAssertGreaterThan(live.pulses, 5, "nem o brilho")
    }

    func testANewStageShowsRightAway() {
        var live = LiveAnalysis()
        live.apply(photo(1), now: start)
        live.apply(.writing, now: start.addingTimeInterval(0.1))
        XCTAssertEqual(live.line?.text, "Gravando os ajustes e as estrelas para o Lightroom")
    }

    func testFailuresSayHowManyAndWhy() {
        func summary(_ failures: [String: Int]) -> DecisionSummary {
            DecisionSummary(kept: 1, rejected: 0, reasons: [:], sequences: 0, presetUsage: [:], denoiseSuggested: 0, failures: failures)
        }
        XCTAssertNil(summary([:]).failureText)
        XCTAssertEqual(summary(["arquivo com defeito": 1]).failureText, "1 foto não abriu: arquivo com defeito")
        XCTAssertEqual(summary(["demorou demais": 1, "arquivo com defeito": 2]).failureText, "3 fotos não abriram: arquivo com defeito (2), demorou demais (1)")
    }

    /// Foto que não abriu não conta como mantida.
    func testPhotosThatFailedAreNotKept() {
        let failed = SessionPhoto(id: "A.CR2", analysis: nil, decision: nil, plan: nil, error: "arquivo com defeito")
        var session = ImportSession(eventName: "Teste", folderPath: "/tmp", profileID: UUID(), eventDate: start)
        session.photos = [failed]
        session.refreshSummary()
        XCTAssertEqual(session.summary.kept, 0)
        XCTAssertEqual(session.summary.failed, 1)
        XCTAssertEqual(EventProcessor.summary(of: session, presetNames: [:]).kept, 0)
        XCTAssertEqual(EventProcessor.summary(of: session, presetNames: [:]).failed, 1)
    }

    func testMissingSpaceReadsLikeInBrazil() {
        XCTAssertEqual(JobError.noSpace(missing: 3_140_000_000).errorDescription, "Faltam 3,2 GB de espaço no Mac para copiar estas fotos.")
        XCTAssertEqual(JobError.noSpace(missing: 2_000_000_000).errorDescription, "Faltam 2 GB de espaço no Mac para copiar estas fotos.")
    }
}
