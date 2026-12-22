import PhotoEditorCore
import PhotoEditorModel
import XCTest

final class LabelsTests: XCTestCase {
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
}
