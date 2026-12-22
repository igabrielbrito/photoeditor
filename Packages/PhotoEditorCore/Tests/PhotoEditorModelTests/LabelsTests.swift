@testable import PhotoEditorCore
import PhotoEditorModel
import XCTest

final class LabelsTests: XCTestCase {
    func testSizesReadLikeInBrazil() {
        XCTAssertEqual(Format.size(20_150_000_000), "20,2 GB")
        XCTAssertEqual(Format.size(112_000_000_000), "112 GB")
        XCTAssertEqual(Format.size(2_000_000_000), "2 GB")
        XCTAssertEqual(Format.size(850_400_000), "850 MB")
        XCTAssertEqual(Format.size(999_700_000), "1 GB")
        XCTAssertEqual(Format.size(1_500_000_000_000), "1,5 TB")
        XCTAssertEqual(Format.size(12_300), "12 KB")
        XCTAssertEqual(Format.size(0), "0 bytes")
        XCTAssertEqual(Format.speed(112_000_000), "112 MB/s")
    }

    func testTimesReadLikeInBrazil() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 19, minute: 32, second: 5)))
        XCTAssertEqual(Format.time(date), "19:32")
        XCTAssertEqual(Format.exactTime(date), "19:32:05")
    }

    func testNumbersInPortuguese() {
        XCTAssertEqual(Format.number(0), "0")
        XCTAssertEqual(Format.number(999), "999")
        XCTAssertEqual(Format.number(3016), "3.016")
        XCTAssertEqual(Format.number(1_234_567), "1.234.567")
        XCTAssertEqual(Format.number(-1500), "−1.500")
        XCTAssertEqual(Format.photos(1), "1 foto")
        XCTAssertEqual(Format.photos(3016), "3.016 fotos")
        XCTAssertEqual(Format.kept(1), "1 mantida")
        XCTAssertEqual(Format.rejected(2), "2 rejeitadas")
        XCTAssertEqual(Format.contents(presets: 5, examples: 1412), "5 presets · 1.412 fotos de exemplo")
        XCTAssertEqual(Format.contents(presets: 1, examples: 1), "1 preset · 1 foto de exemplo")
        XCTAssertEqual(Format.contents(presets: 0, examples: 0), "Sem presets nem fotos de exemplo")
        XCTAssertEqual(Format.contents(presets: 0, examples: 30), "Sem presets · 30 fotos de exemplo")
        XCTAssertEqual(Format.contents(presets: 2, examples: 0), "2 presets · sem fotos de exemplo")
        XCTAssertEqual(Format.exposure(0.35), "+0,35 EV")
        XCTAssertEqual(Format.exposure(-1.2), "−1,20 EV")
        XCTAssertEqual(Format.exposure(-0.001), "0,00 EV")
        XCTAssertEqual(Format.decimal(1234.5, digits: 1), "1.234,5")
        XCTAssertEqual(Format.decimal(-0.001), "0,00")
        XCTAssertEqual(Format.percent(0.874), "87%")
        XCTAssertEqual(Format.shutter(0.004), "1/250 s")
        XCTAssertEqual(Format.shutter(2), "2 s")
        XCTAssertEqual(Format.shutter(1.5), "1,5 s")
    }

    func testLearningStatusSaysWhatIsMissing() {
        XCTAssertEqual(SelectionLearningState.text(nil), "Revise as fotos para o app aprender o seu critério. Até lá valem as regras.")
        XCTAssertEqual(SelectionLearningState.text(SelectionLearningState(training: true)), "Aprendendo com as suas revisões…")
        func text(_ labels: Int, _ kept: Int, _ rejected: Int) -> String {
            SelectionLearningState.text(SelectionLearningState(outcome: .notEnough(labels: labels, kept: kept, rejected: rejected)))
        }
        XCTAssertEqual(text(79, 50, 29), "Revise mais 1 foto para o app começar a aprender o seu critério. Até lá valem as regras.")
        XCTAssertEqual(text(200, 195, 5), "Para aprender, faltam mais 10 fotos rejeitadas nas suas revisões. Até lá valem as regras.")
        XCTAssertEqual(text(200, 1, 199), "Para aprender, faltam mais 14 fotos mantidas nas suas revisões. Até lá valem as regras.")
    }

    func testMeasurementSaysHowMuchToTrustIt() {
        func report(grouped: Bool, events: Int, measurement: Int?) -> String {
            var report = LearningReport(createdAt: Date(timeIntervalSince1970: 1_790_000_000), exampleCount: 1300, evaluatedCount: 1200, folds: 5, groupedByEvent: grouped, eventCount: events, unrecognizedPresetCount: 0, baseline: LearningMetrics(), results: [], bestMethod: .neighbors, perPreset: [], weights: NeighborWeights(), modelTrained: false)
            report.measurement = measurement
            return report.measurementNote.replacingOccurrences(of: Format.shortDay(report.createdAt), with: "HOJE")
        }
        XCTAssertEqual(report(grouped: true, events: 6, measurement: 2), "Medida com 1.200 fotos de 6 eventos, em HOJE. Cada evento foi editado sem o app ter visto as suas edições dele.")
        XCTAssertEqual(report(grouped: false, events: 1, measurement: 2), "Medida com 1.200 fotos em HOJE. São de um evento só: num evento novo, o acerto deve ser um pouco menor.")
        XCTAssertEqual(report(grouped: false, events: 4, measurement: 2), "Medida com 1.200 fotos em HOJE. Cada evento ainda tem poucas fotos: num evento novo, o acerto deve ser um pouco menor.")
        XCTAssertEqual(report(grouped: true, events: 6, measurement: nil), "Medida com 1.200 fotos em HOJE, por uma versão antiga do app. Ele mede de novo sozinho.")
    }
}
