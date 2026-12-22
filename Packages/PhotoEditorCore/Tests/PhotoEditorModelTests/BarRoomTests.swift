import XCTest
@testable import PhotoEditorModel

/// O que cabe na barra do evento e a largura das colunas da janela.
final class BarRoomTests: XCTestCase {
    /// Janela com a barra lateral aberta (240 pontos).
    private func room(window: Double) -> BarRoom { BarRoom(content: window - 240, window: window) }

    func testRoomFollowsTheWindow() {
        XCTAssertEqual(room(window: 960), .narrow)
        XCTAssertEqual(room(window: 1024), .narrow)
        XCTAssertEqual(room(window: 1120), .tight)
        XCTAssertEqual(room(window: 1280), .regular)
        XCTAssertEqual(room(window: 1512), .roomy)
        let widths = stride(from: 960.0, through: 1920, by: 8).map(room)
        XCTAssertEqual(widths, widths.sorted())
    }

    /// Com a barra lateral escondida, os botões da janela ocupam um pedaço da barra.
    func testHiddenSidebarLeavesRoomForTheWindowButtons() {
        XCTAssertEqual(BarRoom(content: 1000, window: 1000), .narrow)
        XCTAssertEqual(BarRoom(content: 1100, window: 1100), .tight)
        XCTAssertEqual(BarRoom(content: 1400, window: 1400), .roomy)
    }

    /// Nem com as duas laterais no máximo, na menor janela, o meio fica sem espaço.
    func testColumnsNeverSqueezeTheContent() {
        let left = Columns.window - Columns.sidebar.upperBound - Columns.panel.upperBound
        XCTAssertGreaterThanOrEqual(left, Columns.content)
    }
}
