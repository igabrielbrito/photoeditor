import Dispatch
import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Um evento concluído não muda sem você confirmar, e a versão concluída volta quando quiser.
final class ConclusionTests: XCTestCase {
    @MainActor
    private func concluded(_ stage: Stage, photos: Int = 20) async throws -> UUID {
        try stage.shoot(photos)
        await stage.open()
        try stage.addPresets()
        let id = try await stage.importEvent()
        stage.model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        let done = await stage.model.conclude(id)
        XCTAssertTrue(done)
        return id
    }

    /// Aperta um botão da pergunta que está na tela.
    @MainActor
    private func answer(_ title: String, _ model: AppModel, file: StaticString = #filePath, line: UInt = #line) throws {
        let alert = try XCTUnwrap(model.alert, file: file, line: line)
        let button = try XCTUnwrap(alert.buttons.first { $0.title == title }, file: file, line: line)
        model.alert = nil
        button.action()
    }

    @MainActor
    func testConcluding() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        let session = try XCTUnwrap(model.session(id)), version = try XCTUnwrap(session.conclusion?.current)
        XCTAssertTrue(session.isConcluded)
        XCTAssertEqual(version.photos, 20)
        XCTAssertEqual(version.kept, session.summary.kept)
        XCTAssertFalse(model.canConclude(id), "já está")
        XCTAssertTrue(model.concluding.isEmpty)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1, "o que faltava gravar foi gravado")
        XCTAssertNotNil(model.sessionStore.loadVersion(version.id, of: id))
        XCTAssertEqual(model.notices(for: session), [.concluded(version)])
        XCTAssertNil(model.alert)

        // Fechar e abrir o app não muda nada.
        let again = try await stage.closeNow()
        XCTAssertEqual(again.session(id)?.conclusion?.current?.id, version.id)
        XCTAssertEqual(again.session(id)?.isConcluded, true)
    }

    @MainActor
    func testNothingChangesWithoutAsking() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        await model.loadPhotos(of: id)
        let before = try XCTUnwrap(model.session(id)), files = stage.sidecars(of: id), step = model.undoName
        var rules = model.cullingSettings(for: before)
        rules.keepPerSequence += 1
        var choice = model.editChoice(for: before)
        choice.allowMonochrome = false
        let actions: [(String, () -> Void)] = [
            ("decidir", { model.setVerdict(.keep, for: ["IMG_0001.CR2"], in: id) }),
            ("confirmar", { model.confirmVerdict(of: "IMG_0002.CR2", in: id) }),
            ("marcar todas", { model.markAllReviewed(id) }),
            ("versão", { model.useAlternative("x", for: "IMG_0002.CR2", in: id) }),
            ("destaques", { model.setHighlights(["IMG_0002.CR2"], in: id) }),
            ("destaque", { model.setHighlight(true, for: ["IMG_0003.CR2"], in: id) }),
            ("relógios", { model.setClocks(["model:x": 30], in: id) }),
            ("seleção", { model.applyCulling(rules, to: id) }),
            ("edição", { model.applyEditing(choice, to: id) }),
            ("critério", { model.applyCriterion(to: id) }),
            ("refazer", { model.reprocess(id) }),
            ("analisar", { model.reanalyze(id, all: true) }),
            ("lente", { model.fixPresetLens(id) }),
            ("tentar de novo", { model.retryFailed(id) }),
            ("importar mais", { _ = model.startImport(stage.order(appendTo: id)) })
        ]
        for (name, action) in actions {
            action()
            // Apertar de novo não empilha perguntas.
            action()
            try await stage.wait { model.alert != nil }
            let alert = try XCTUnwrap(model.alert, name)
            XCTAssertEqual(alert.title, "Deseja editar este evento?", name)
            XCTAssertEqual(alert.buttons.map(\.title), ["Editar", "Cancelar"], name)
            XCTAssertTrue(alert.message.hasPrefix("Ele foi concluído hoje às "), alert.message)
            XCTAssertNil(alert.review)
            try answer("Cancelar", model)
            XCTAssertEqual(model.session(id)?.photos, before.photos, name)
            XCTAssertEqual(model.session(id)?.isConcluded, true, name)
            XCTAssertFalse(model.isBusy(id), name)
        }
        // O ⌘Z também pergunta.
        let undone = await model.undoNow()
        XCTAssertNil(undone)
        try await stage.wait { model.alert != nil }
        XCTAssertEqual(model.alert?.title, "Deseja editar este evento?")
        try answer("Cancelar", model)
        XCTAssertEqual(model.undoName, step, "o passo continua na história")
        XCTAssertEqual(stage.mac.beeps, 0)
        // E o que o app faz sozinho não acontece.
        XCTAssertFalse(model.replan(id, name: "Aprender"))
        XCTAssertFalse(model.isAskingToEdit(id))
        await model.settleSidecars(id)
        XCTAssertEqual(stage.sidecars(of: id), files)
    }

    @MainActor
    func testEditingAfterConfirming() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        let first = try XCTUnwrap(model.session(id)?.conclusion?.current)
        model.setVerdict(.keep, for: ["IMG_0001.CR2"], in: id)
        try answer("Editar", model)
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.verdict, .keep, "o que você pediu acontece em seguida")
        XCTAssertEqual(model.session(id)?.isReopened, true)
        XCTAssertEqual(model.notices(for: model.session(id)!), [.reopened(first)])
        // Aberto, não pergunta mais.
        model.setVerdict(.reject, for: ["IMG_0002.CR2", "IMG_0003.CR2"], in: id)
        XCTAssertNil(model.alert)
        XCTAssertTrue(model.canConclude(id))

        // Concluir de novo guarda as duas versões.
        let done = await model.conclude(id)
        XCTAssertTrue(done)
        XCTAssertEqual(model.session(id)?.conclusion?.versions.count, 2)
        XCTAssertEqual(model.session(id)?.conclusion?.current?.kept, first.kept - 1)
        XCTAssertEqual(model.sessionStore.loadVersion(first.id, of: id)?.photos.first { $0.id == "IMG_0002.CR2" }?.verdict, .keep)
    }

    @MainActor
    func testGoingBackToTheConcludedVersion() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        let version = try XCTUnwrap(model.session(id)?.conclusion?.current), decided = model.session(id)!.photos.map(\.verdict)
        let files = ["IMG_0001.CR2", "IMG_0002.CR2", "IMG_0003.CR2"]
        model.reopen(id)
        // Um amigo mexeu em tudo.
        model.setVerdict(.keep, for: ["IMG_0001.CR2"], in: id)
        model.setVerdict(.reject, for: ["IMG_0002.CR2", "IMG_0003.CR2"], in: id)
        model.setHighlights(["IMG_0004.CR2"], in: id)
        var rules = model.cullingSettings(for: model.session(id)!)
        rules.enabled = false
        model.applyCulling(rules, to: id)
        try await stage.idle(id)
        XCTAssertEqual(try files.map { try stage.rating($0, of: id) }, [1, -1, -1])

        let went = await model.returnToVersion(version.id, of: id)
        XCTAssertTrue(went)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.photos.map(\.verdict), decided)
        XCTAssertNil(model.session(id)?.cullingOverride)
        XCTAssertEqual(model.session(id)?.isConcluded, true)
        XCTAssertEqual(model.session(id)?.conclusion?.current?.id, version.id)
        XCTAssertEqual(try files.map { try stage.rating($0, of: id) }, [-1, 1, 1], "o Lightroom recebe a versão de antes")
        XCTAssertEqual(model.undoName, "Voltar à Versão Concluída")

        // Dá para desfazer: o evento volta a ser o que você estava editando.
        await model.undoNow()
        try answer("Editar", model)
        try await stage.wait { stage.photo("IMG_0001.CR2", of: id)?.verdict == .keep }
        try await stage.idle(id)
        XCTAssertEqual(stage.photo("IMG_0002.CR2", of: id)?.verdict, .reject)
        XCTAssertEqual(stage.photo("IMG_0004.CR2", of: id)?.highlight, true)
        XCTAssertEqual(model.session(id)?.isReopened, true)
        XCTAssertEqual(try files.map { try stage.rating($0, of: id) }, [1, -1, -1])
        // E refazer fecha de novo.
        await model.redoNow()
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.photos.map(\.verdict), decided)
        XCTAssertEqual(model.session(id)?.isConcluded, true)
    }

    @MainActor
    func testTheOldVersionComesBackAfterAnotherAnalysis() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        let version = try XCTUnwrap(model.session(id)?.conclusion?.current)
        // Chegou outro cartão.
        try stage.shoot(5, from: 101, folder: "101CANON")
        XCTAssertNil(model.startImport(stage.order(appendTo: id)))
        try answer("Editar", model)
        try await stage.wait { model.session(id)?.summary.photos == 25 }
        try await stage.idle(id)
        model.setVerdict(.keep, for: ["IMG_0001.CR2", "IMG_0101.CR2"], in: id)
        let went = await model.returnToVersion(version.id, of: id)
        XCTAssertTrue(went)
        XCTAssertEqual(model.session(id)?.photos.count, 25, "as fotos novas continuam no evento")
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.verdict, .reject)
        XCTAssertEqual(stage.photo("IMG_0101.CR2", of: id)?.override, .keep)
    }

    @MainActor
    func testAVersionThatIsGone() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        let version = try XCTUnwrap(model.session(id)?.conclusion?.current)
        model.reopen(id)
        model.setVerdict(.reject, for: ["IMG_0002.CR2"], in: id)
        model.sessionStore.deleteVersion(version.id, of: id)
        let before = model.session(id)?.photos.map(\.override)
        let went = await model.returnToVersion(version.id, of: id)
        XCTAssertFalse(went)
        XCTAssertEqual(model.alert?.title, "Não deu para abrir esta versão")
        XCTAssertEqual(model.session(id)?.photos.map(\.override), before)
        XCTAssertEqual(model.session(id)?.isReopened, true)
    }

    @MainActor
    func testStarsGivenAfterwardsWaitForYou() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        try stage.editInLightroom("IMG_0002.CR2", of: id, rating: -1)
        await model.checkLightroom(id)
        XCTAssertEqual(stage.photo("IMG_0002.CR2", of: id)?.verdict, .keep, "concluído, fica como estava")
        model.reopen(id)
        try await stage.wait { stage.photo("IMG_0002.CR2", of: id)?.verdict == .reject }
        XCTAssertEqual(stage.photo("IMG_0002.CR2", of: id)?.override, .reject)
    }

    @MainActor
    func testTheLastStarsAreInTheVersion() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        await stage.open()
        try stage.addPresets()
        let id = try await stage.importEvent(), model = stage.model
        try stage.editInLightroom("IMG_0002.CR2", of: id, rating: -1)
        let done = await model.conclude(id)
        XCTAssertTrue(done)
        let version = try XCTUnwrap(model.session(id)?.conclusion?.current)
        XCTAssertEqual(model.sessionStore.loadVersion(version.id, of: id)?.photos.first { $0.id == "IMG_0002.CR2" }?.override, .reject)
    }

    @MainActor
    func testTheEventStaysOpenWhenTheVersionCannotBeSaved() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(10)
        await stage.open()
        let id = try await stage.importEvent(), model = stage.model
        // No lugar da pasta das versões há um arquivo.
        let folder = model.sessionStore.versionsFolder(of: id)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder)
        let done = await model.conclude(id)
        XCTAssertFalse(done)
        XCTAssertEqual(model.alert?.title, "O evento não foi concluído")
        XCTAssertEqual(model.session(id)?.isConcluded, false)
        XCTAssertNil(model.session(id)?.conclusion)
    }

    @MainActor
    func testTheQuestionAppearsWhereYouAre() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await concluded(stage), model = stage.model
        model.reviewMoved(toFront: true, of: id)
        model.setVerdict(.keep, for: ["IMG_0001.CR2"], in: id)
        XCTAssertEqual(model.alert?.review, id)
        // A revisão fechou com a pergunta aberta: os avisos seguintes não ficam presos.
        model.dismissQuestion(inReviewOf: id)
        XCTAssertNil(model.alert)
        model.reviewMoved(toFront: false, of: id)
        model.setVerdict(.keep, for: ["IMG_0001.CR2"], in: id)
        try await stage.wait { model.alert != nil }
        XCTAssertNil(model.alert?.review)
        model.dismissQuestion(inReviewOf: id)
        XCTAssertNotNil(model.alert, "esta está na janela principal")
    }

    @MainActor
    func testAnEventBeingAnalyzedCannotBeConcluded() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(10)
        await stage.open()
        let model = stage.model, gate = DispatchSemaphore(value: 0)
        stage.lab.analyzer.onEach { if $0 == 5 { gate.wait() } }
        let id = try XCTUnwrap(model.startImport(stage.order()))
        try await stage.wait { stage.lab.analyzer.analyzed.count >= 5 }
        XCTAssertFalse(model.canConclude(id))
        let done = await model.conclude(id)
        XCTAssertFalse(done)
        gate.signal()
        stage.lab.analyzer.onEach(nil)
        try await stage.idle(id)
        XCTAssertTrue(model.canConclude(id))
    }
}
