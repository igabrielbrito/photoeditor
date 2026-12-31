import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

final class StallLogTests: XCTestCase {
    func testOnlyWhatYouCanFeelGoesToTheLog() {
        var log = StallLog()
        XCTAssertNil(log.line(for: 0.49, at: 0, place: "início"))
        XCTAssertEqual(log.line(for: 0.8, at: 1, place: "início"), "a janela parou por 0.8 s (início)")
    }

    func testManyInARowBecomeOneLineButTheWorstAlwaysAppears() {
        var log = StallLog()
        XCTAssertNotNil(log.line(for: 0.9, at: 0, place: "perfis"))
        XCTAssertNil(log.line(for: 0.6, at: 2, place: "perfis"))
        XCTAssertNil(log.line(for: 0.9, at: 4, place: "perfis"))
        // Uma pausa maior aparece na hora, mesmo logo depois de outra.
        XCTAssertEqual(log.line(for: 6, at: 5, place: "perfis"), "a janela parou por 6.0 s (perfis); antes, mais 2 menores")
        XCTAssertNil(log.line(for: 5, at: 14.9, place: "perfis"))
        // Passado um tempo, qualquer uma volta a aparecer.
        XCTAssertEqual(log.line(for: 0.5, at: 15, place: "início"), "a janela parou por 0.5 s (início); antes, mais 1 menor")
        XCTAssertEqual(log.line(for: 0.5, at: 30, place: "início"), "a janela parou por 0.5 s (início)")
    }

    /// O registro diz onde você estava, mas nunca o nome do evento.
    @MainActor
    func testThePlaceHasNoNames() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open()
        XCTAssertEqual(model.whereabouts, "início")
        _ = try stage.shoot(4)
        let id = try await stage.importEvent()
        model.selection = .home
        model.selection = .session(id)
        let event = "\(ActivityLog.label(id)), 4 fotos"
        XCTAssertEqual(model.whereabouts, event)
        model.reviewMoved(toFront: true, of: id)
        XCTAssertEqual(model.whereabouts, "revisão do \(event)")
        model.reviewMoved(toFront: false, of: id)
        model.selection = .profiles
        XCTAssertEqual(model.whereabouts, "perfis")
    }
}
