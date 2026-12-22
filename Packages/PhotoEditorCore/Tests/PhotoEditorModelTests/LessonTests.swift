import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// O que você ensina num evento fica nele até você dizer que vale para o perfil.
final class LessonTests: XCTestCase {
    private func name(_ number: Int) -> String { String(format: "IMG_%04ld.CR2", number) }

    /// Um evento com 40 fotos, 8 revisadas, 3 editadas no Lightroom e outro nível de foco.
    @MainActor
    private func taught(_ stage: Stage) async throws -> UUID {
        await stage.open()
        try stage.shoot(40)
        try stage.addPresets()
        let id = try await stage.importEvent("Festa de Gala") { $0.allowMonochrome = false }
        let model = stage.model
        model.setVerdict(.keep, for: (1...4).map(name), in: id)
        model.setVerdict(.reject, for: (5...8).map(name), in: id)
        var rules = model.cullingSettings(for: model.session(id)!)
        rules.focusLevel = .minimal
        model.applyCulling(rules, to: id)
        try await stage.idle(id)
        for number in 21...23 { try stage.editInLightroom(name(number), of: id, ["Exposure2012": "+0.90"], rating: 1) }
        return id
    }

    private let later = Date().addingTimeInterval(4 * 86_400)

    @MainActor
    func testAsksOnlyDaysAfterTheEvent() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model, profile = model.profiles[0].id
        XCTAssertEqual(model.session(id)?.learningScope, .pending)
        await model.learnReviews(of: id)
        XCTAssertEqual(model.profileStore.loadReviews(for: profile).map(\.scope), [.pending])
        XCTAssertNil(model.reviewResults[profile], "as revisões ainda não ensinam o perfil")

        await model.findLessons()
        XCTAssertTrue(model.lessons.isEmpty, "o evento é de agora")
        await model.findLessons(now: Date().addingTimeInterval(2 * 86_400))
        XCTAssertTrue(model.lessons.isEmpty)
        await model.findLessons(now: later)
        let lesson = try XCTUnwrap(model.lessons.first)
        XCTAssertEqual(model.lessons.count, 1)
        XCTAssertEqual(lesson, EventLesson(id: id, eventName: "Festa de Gala", profileName: model.profiles[0].name, reviews: 8, corrections: 3, selection: ["foco mínimo"], editing: ["sem P&B"]))
        XCTAssertEqual(lesson.text, "Nele você revisou 8 fotos, editou 3 no Lightroom e mudou os ajustes (foco mínimo, sem P&B). Por enquanto, isso vale só para ele.")
        // Você voltou a mexer nele: a pergunta espera de novo.
        model.setVerdict(.keep, for: [name(9)], in: id)
        model.update(id) { $0.lastActivityAt = self.later }
        await model.findLessons(now: later)
        XCTAssertTrue(model.lessons.isEmpty)
    }

    @MainActor
    func testEditingInLightroomCountsAsActivity() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model
        // Editada hoje no Lightroom, com o evento parado aqui há uma semana.
        model.update(id) { $0.lastActivityAt = Date().addingTimeInterval(-7 * 86_400) }
        await model.findLessons()
        XCTAssertTrue(model.lessons.isEmpty)
        let old = Date().addingTimeInterval(-6 * 86_400)
        for number in 21...23 { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: stage.sidecar(name(number), of: id).path) }
        model.update(id) { $0.lastActivityAt = old }
        await model.checkLightroom(id)
        await model.findLessons()
        XCTAssertEqual(model.lessons.map(\.corrections), [3])
    }

    @MainActor
    func testUsingEverythingTeachesTheProfile() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model, profile = model.profiles[0].id
        let rules = model.profiles[0].culling
        await model.findLessons(now: later)
        let lesson = try XCTUnwrap(model.lessons.first)
        let before = try stage.text(name(30), of: id)
        model.answer(lesson, using: Set(lesson.parts))
        XCTAssertTrue(model.lessons.isEmpty)
        try await stage.wait { model.undoName == "Usar no Perfil" }
        try await stage.idle(id)
        try await stage.settleLessons()

        XCTAssertEqual(model.session(id)?.learningScope, .profile)
        XCTAssertEqual(model.session(id)?.scopeOfCorrections, .profile)
        XCTAssertNil(model.session(id)?.cullingOverride)
        XCTAssertEqual(model.profiles[0].culling.focusLevel, .minimal)
        XCTAssertEqual(model.exampleCounts[profile], 3)
        XCTAssertEqual(model.reviewResults[profile]?.reviewed, 8)
        XCTAssertNil(model.alert, "nenhuma janela no caminho")
        XCTAssertEqual(try stage.text(name(30), of: id), before, "o evento, já entregue, não muda")
        // O próximo evento começa assim.
        let next = EventOptions(profile: model.profiles[0])
        XCTAssertEqual(next.culling.focusLevel, .minimal)
        XCTAssertFalse(next.allowMonochrome)
        XCTAssertEqual(model.editChoice(for: model.session(id)!).allowMonochrome, false)
        await model.findLessons(now: later)
        XCTAssertTrue(model.lessons.isEmpty, "não pergunta de novo")

        // ⌘Z devolve o perfil, e a pergunta volta.
        let undone = await model.undoNow()
        try await stage.settleLessons()
        XCTAssertEqual(undone?.name, "Usar no Perfil")
        XCTAssertEqual(model.profiles[0].culling, rules)
        XCTAssertTrue(model.profiles[0].editing.allowMonochrome)
        XCTAssertEqual(model.session(id)?.learningScope, .pending)
        XCTAssertEqual(model.cullingSettings(for: model.session(id)!).focusLevel, .minimal)
        XCTAssertEqual(model.exampleCounts[profile], 0)
        XCTAssertNil(model.reviewResults[profile])
        await model.findLessons(now: later)
        XCTAssertEqual(model.lessons, [lesson])
        await model.redoNow()
        try await stage.settleLessons()
        XCTAssertEqual(model.profiles[0].culling.focusLevel, .minimal)
        XCTAssertEqual(model.exampleCounts[profile], 3)
    }

    /// ⇧⌘Z e, antes de o app terminar de gravar, você já fez outra coisa.
    @MainActor
    func testRedoingAnAnswerKeepsTheOrder() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model
        await model.findLessons(now: later)
        let lesson = try XCTUnwrap(model.lessons.first)
        await model.answerNow(lesson, using: Set(lesson.parts))
        await model.undoNow()
        await model.answerNow(lesson, using: [])
        await model.undoNow()
        XCTAssertEqual(model.session(id)?.learningScope, .pending)
        async let redone = model.redoNow()
        async let answered: Void = model.answerNow(lesson, using: Set(lesson.parts))
        _ = await (redone, answered)
        while model.undoName?.hasPrefix("Usar") == true { await model.undoNow() }
        XCTAssertEqual(model.session(id)?.learningScope, .pending)
        try await stage.settleLessons()
        XCTAssertEqual(model.exampleCounts[model.profiles[0].id], 0)
    }

    /// Você responde e, enquanto o app aprende com as suas edições, muda um
    /// ajuste do evento: na história, a resposta fica depois dele.
    @MainActor
    func testAdjustingWhileAnAnswerIsLearned() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model
        let question = await model.lesson(of: id), lesson = try XCTUnwrap(question)
        let first = EventChoices(model.session(id)!)
        model.history = UndoHistory()

        // O ajuste só termina depois de o app aprender.
        let goOn = stage.hold(model.reviewSaves, id)
        model.eventLearning[id] = nil
        Disk.other.suspend()
        let answer = model.startAnswer(lesson, using: [.corrections])
        try await stage.wait { model.learning != nil }
        var rules = model.cullingSettings(for: model.session(id)!)
        rules.blur = .flag
        model.applyCulling(rules, to: id)
        Disk.other.resume()
        try await stage.wait { model.learning == nil }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertNotNil(model.calculations[id])
        goOn()
        await answer.value
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.correctionsScope, .profile)
        XCTAssertEqual(model.undoName, "Usar no Perfil")
        await model.undoNow()
        XCTAssertEqual(model.undoName, "Ajustar Seleção")
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertNil(model.undoName)
        XCTAssertEqual(EventChoices(model.session(id)!), first)
        XCTAssertEqual(model.session(id)?.scopeOfCorrections, .pending)
    }

    @MainActor
    func testOnlyInThisEvent() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model, before = model.profiles[0]
        await model.findLessons(now: later)
        let lesson = try XCTUnwrap(model.lessons.first)
        model.answer(lesson, using: [])
        try await stage.wait { model.undoName == "Usar Só Neste Evento" }
        XCTAssertEqual(model.session(id)?.learningScope, .event)
        XCTAssertEqual(model.profiles[0], before)
        XCTAssertEqual(model.exampleCounts[before.id], 0)
        XCTAssertEqual(model.session(id)?.cullingOverride?.focusLevel, .minimal, "o evento continua com as escolhas dele")
        await model.findLessons(now: later)
        XCTAssertTrue(model.lessons.isEmpty)
        // Dá para mudar de ideia pelo menu.
        let again = await model.lesson(of: id)
        XCTAssertEqual(again?.isPending, false)
        XCTAssertEqual(again?.parts, EventLesson.Part.allCases)
    }

    @MainActor
    func testChoosingTheParts() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model, profile = model.profiles[0].id
        await model.findLessons(now: later)
        await model.answerNow(try XCTUnwrap(model.lessons.first), using: [.corrections])
        try await stage.settleLessons()
        XCTAssertEqual(model.session(id)?.learningScope, .event)
        XCTAssertEqual(model.session(id)?.scopeOfCorrections, .profile)
        XCTAssertEqual(model.exampleCounts[profile], 3)
        XCTAssertNil(model.reviewResults[profile])
        XCTAssertNotEqual(model.profiles[0].culling.focusLevel, .minimal)
        XCTAssertTrue(model.profiles[0].editing.allowMonochrome)
    }

    @MainActor
    func testLearningInAPendingEventStaysInIt() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model, profile = model.profiles[0].id
        model.learn(fromSession: id)
        try await stage.wait { model.learning == nil && model.alert != nil }
        try await stage.idle(id)
        XCTAssertEqual(model.exampleCounts[profile], 0)
        XCTAssertEqual(model.profileStore.examplesInfo(for: profile).onlyInEvent, [id: 3])
        XCTAssertTrue(model.alert?.message.contains("3 fotos viraram exemplo deste evento") == true, model.alert?.message ?? "")
        XCTAssertTrue(model.alert?.message.contains("o app pergunta se vale também para o perfil") == true)
        // Outro evento do perfil não usa essas correções.
        var other = try XCTUnwrap(model.session(id))
        other.id = UUID()
        let known = await model.knowledge(for: other), own = await model.knowledge(for: model.session(id)!)
        XCTAssertEqual(known.examples.count, 0)
        XCTAssertEqual(own.examples.count, 3)
        // Trocar o perfil do evento leva junto o que vale só para ele.
        let second = model.addProfile().id
        var choice = model.editChoice(for: model.session(id)!)
        choice.profileID = second
        model.applyEditing(choice, to: id)
        try await stage.idle(id)
        try await stage.wait { model.profileStore.examplesInfo(for: second).onlyInEvent == [id: 3] }
        XCTAssertEqual(model.profileStore.examplesInfo(for: profile).count, 0)
    }

    @MainActor
    func testReviewsOfThisEventStillGuideIt() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        try stage.shoot(300)
        let id = try await stage.importEvent()
        func review(_ range: ClosedRange<Int>, in model: AppModel) {
            func ids(_ keep: Bool) -> [String] { range.filter { ($0 % 10 >= 5) == keep }.map(name) }
            model.setVerdict(.keep, for: ids(true), in: id)
            model.setVerdict(.reject, for: ids(false), in: id)
        }
        review(1...200, in: stage.model)
        await stage.model.learnReviews(of: id)
        let profile = stage.model.profiles[0].id
        XCTAssertNil(stage.model.selectionModels[profile])
        XCTAssertNotNil(stage.model.learningState(for: stage.model.session(id)!)?.model)
        // Depois de fechar e abrir o app, também.
        stage.model.saveAllNow()
        let model = await stage.open()
        await model.loadPhotos(of: id)
        let learned = await model.selectionModel(for: model.session(id)!)
        XCTAssertNotNil(learned)
        XCTAssertNil(model.selectionModels[profile])
    }

    @MainActor
    func testLeavingTheListAsksFirst() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model, profile = model.profiles[0].id
        model.forgetSession(id)
        try await stage.wait { model.leavingLesson != nil }
        XCTAssertNotNil(model.session(id), "só sai depois da resposta")
        model.remove(try XCTUnwrap(model.leavingLesson), using: [.reviews, .corrections])
        XCTAssertNil(model.leavingLesson)
        try await stage.wait { model.session(id) == nil && model.undoName?.hasPrefix("Remover") == true }
        try await stage.settleLessons()
        XCTAssertEqual(model.exampleCounts[profile], 3)
        XCTAssertEqual(model.reviewResults[profile]?.reviewed, 8)
        // ⌘Z traz o evento e, de novo, a resposta.
        await model.undoNow()
        XCTAssertEqual(model.session(id)?.learningScope, .profile)
        await model.undoNow()
        try await stage.settleLessons()
        XCTAssertEqual(model.session(id)?.learningScope, .pending)
        XCTAssertEqual(model.exampleCounts[profile], 0)
        XCTAssertNil(model.reviewResults[profile])
    }

    @MainActor
    func testAnEventWithNothingTaughtLeavesQuietly() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        try stage.shoot(5)
        let model = stage.model, id = try await stage.importEvent { $0.allowMonochrome = false }
        model.forgetSession(id)
        try await stage.wait { model.session(id) == nil }
        XCTAssertNil(model.leavingLesson)
    }

    /// Os eventos de antes já ensinavam o perfil: nada muda e o app não pergunta.
    @MainActor
    func testOldEventsAreNotAsked() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await taught(stage), model = stage.model
        model.update(id) { $0.learningScope = .profile }
        await model.findLessons(now: later)
        XCTAssertTrue(model.lessons.isEmpty)
        // Pelo menu, só o que ainda não vale para o perfil.
        let lesson = await model.lesson(of: id)
        XCTAssertEqual(lesson?.parts, [.corrections, .selection, .editing])
    }
}
