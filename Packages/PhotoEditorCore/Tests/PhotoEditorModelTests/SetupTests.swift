import PhotoEditorTestSupport
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Os três passos da primeira vez.
@MainActor
final class SetupTests: XCTestCase {
    func testStepsShowUntilTheFirstEvent() async throws {
        let stage = try Stage()
        defer { stage.close() }
        XCTAssertNil(stage.model.setup, "Ainda não abriu")
        let model = await stage.open()

        let setup = try XCTUnwrap(model.setup)
        XCTAssertFalse(setup.isDone(.presets))
        XCTAssertFalse(setup.isDone(.examples))
        XCTAssertTrue(setup.isDone(.folder), "A pasta já vem escolhida")
        XCTAssertEqual(setup.action(.presets), "Escolher Presets…")

        try stage.shoot(3)
        let event = try await stage.importEvent()
        XCTAssertNil(model.setup)

        // Tirar o evento da lista não traz os passos de volta.
        model.forgetSession(event)
        try await stage.wait { model.sessions.isEmpty }
        XCTAssertNil(model.setup)
    }

    func testFinishingIsRemembered() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let model = await stage.open()
        model.finishSetup()
        XCTAssertNil(model.setup)
        let again = await stage.open()
        XCTAssertNil(again.setup)
    }

    func testTextsFollowWhatWasDone() {
        var setup = Setup(profileID: UUID(), presets: 1, examples: 0)
        XCTAssertEqual(setup.detail(.presets, folder: ""), "1 preset")
        XCTAssertEqual(setup.action(.presets), "Adicionar Mais…")
        setup.presets = 1200
        XCTAssertEqual(setup.detail(.presets, folder: ""), "1.200 presets")
        setup.learning = LearningState(profileID: setup.profileID, completed: 312, total: 1240)
        XCTAssertEqual(setup.detail(.examples, folder: ""), "312 de 1.240 fotos")
        setup.learning = nil
        setup.examples = 1240
        XCTAssertEqual(setup.detail(.examples, folder: ""), "1.240 fotos de exemplo")
        XCTAssertEqual(setup.detail(.folder, folder: "Imagens › PhotoEditor"), "Imagens › PhotoEditor")
    }
}
