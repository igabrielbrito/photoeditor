import XCTest
@testable import PhotoEditorCore

final class CloseUpViewTests: XCTestCase {
    private let pixels = (width: 5760.0, height: 3840.0)
    private let stage = (width: 1440.0, height: 780.0)

    /// Onde um ponto da foto aparece na tela.
    private func screen(_ x: Double, _ y: Double, _ view: CloseUpView) -> (x: Double, y: Double) {
        (view.midX + (x - 0.5) * view.width, view.midY + (y - 0.5) * view.height)
    }

    func testTheFaceIsInTheMiddleAtRealSize() {
        let face = NormalizedRect(x: 0.45, y: 0.3, width: 0.1, height: 0.15)
        let view = CloseUpView(pixels: pixels, faces: [face], stage: stage, displayScale: 2, pointer: nil)
        let center = screen(face.midX, face.midY, view)
        XCTAssertEqual(center.x, 720, accuracy: 0.5)
        XCTAssertEqual(center.y, 390, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(view.width, 2880, "um pixel da foto por pixel da tela, ou mais perto")
        XCTAssertLessThanOrEqual(view.width, 5760)
        XCTAssertEqual(view.width / view.height, 1.5, accuracy: 0.001)
    }

    func testAFaceThatFillsTheFrameStillFits() {
        let face = NormalizedRect(x: 0.2, y: 0.1, width: 0.5, height: 0.8)
        let view = CloseUpView(pixels: pixels, faces: [face], stage: stage, displayScale: 2, pointer: nil)
        XCTAssertLessThanOrEqual(face.height * view.height, stage.height)
        XCTAssertGreaterThanOrEqual(view.height, stage.height * 0.68)
    }

    func testAFaceNearTheEdgeLeavesNoBlackBand() {
        let face = NormalizedRect(x: 0.0, y: 0.0, width: 0.06, height: 0.09)
        let view = CloseUpView(pixels: pixels, faces: [face], stage: stage, displayScale: 2, pointer: nil)
        let corner = screen(0, 0, view), opposite = screen(1, 1, view)
        XCTAssertLessThanOrEqual(corner.x, 0.001)
        XCTAssertLessThanOrEqual(corner.y, 0.001)
        XCTAssertGreaterThanOrEqual(opposite.x, stage.width)
        XCTAssertGreaterThanOrEqual(opposite.y, stage.height)
    }

    func testThePointerChoosesTheFace() {
        let big = NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.3), small = NormalizedRect(x: 0.9, y: 0.4, width: 0.05, height: 0.08)
        XCTAssertEqual(CloseUpView.face(among: [small, big], near: nil), big)
        XCTAssertEqual(CloseUpView.face(among: [small, big], near: (0.92, 0.45)), small)
        XCTAssertEqual(CloseUpView.face(among: [small, big], near: (0.7, 0.45)), big, "no meio do caminho vale o maior")
        XCTAssertNil(CloseUpView.face(among: [], near: (0.5, 0.5)))
    }

    func testWithoutFacesItGoesToThePointer() {
        let view = CloseUpView(pixels: pixels, faces: [], stage: stage, displayScale: 2, pointer: (0.4, 0.6))
        let center = screen(0.4, 0.6, view)
        XCTAssertEqual(center.x, 720, accuracy: 0.5)
        XCTAssertEqual(center.y, 390, accuracy: 0.5)
    }

    func testPointerPositionInsideThePhoto() throws {
        let insets = (top: 76.0, leading: 28.0, bottom: 44.0, trailing: 28.0)
        let middle = try XCTUnwrap(CloseUpView.position(of: (720, 406), pixels: pixels, in: stage, insets: insets))
        XCTAssertEqual(middle.x, 0.5, accuracy: 0.01)
        XCTAssertEqual(middle.y, 0.5, accuracy: 0.01)
        XCTAssertNil(CloseUpView.position(of: (10, 10), pixels: pixels, in: stage, insets: insets))
    }
}
