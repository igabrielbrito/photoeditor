import PhotoEditorCore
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
}
