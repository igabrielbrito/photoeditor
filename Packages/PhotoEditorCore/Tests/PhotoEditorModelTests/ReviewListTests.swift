import Foundation
import Observation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// A fila da janela de revisão: onde começa, como anda, onde termina e o que
/// entra nela no meio.
final class ReviewListTests: XCTestCase {
    private func name(_ number: Int) -> String { String(format: "IMG_%04ld.CR2", number) }

    @MainActor
    func testFromTheFirstPhotoToTheEnd() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(4)
        let model = await stage.open()
        let id = try await stage.importEvent()
        let list = ReviewList(model: model, event: id)
        list.open(ReviewRequest(scope: .remaining))
        XCTAssertEqual(list.queue, (1...4).map(name))
        XCTAssertEqual(list.current, name(1))
        XCTAssertEqual(list.photo?.id, name(1))
        XCTAssertEqual(list.nearby, [2, 3, 4].map(name))
        // Decidir não tira a foto da lista: dá para voltar nela.
        model.setVerdict(.reject, for: [name(1)], in: id)
        list.advance()
        XCTAssertEqual(list.queue.count, 4)
        XCTAssertEqual(list.current, name(2))
        list.step(-1)
        XCTAssertEqual(list.photo?.verdict, .reject)
        // Andar para nas pontas.
        list.step(-1)
        XCTAssertEqual(list.current, name(1))
        list.step(99)
        XCTAssertEqual(list.current, name(4))
        XCTAssertTrue(list.isLast)
        XCTAssertEqual(list.nearby, [3, 2].map(name))
        list.advance()
        XCTAssertTrue(list.isFinished)
        XCTAssertNil(list.current)
        XCTAssertNil(list.photo)
        list.advance()
        XCTAssertTrue(list.isFinished, "no fim, decidir não anda mais")
        // Do fim, qualquer seta volta para a última.
        list.step(1)
        XCTAssertEqual(list.current, name(4))
        XCTAssertFalse(list.isFinished)
        list.restart()
        XCTAssertEqual(list.current, name(1))
        list.go(to: name(3))
        XCTAssertEqual(list.current, name(3))
        list.go(to: "outra.CR2")
        XCTAssertEqual(list.current, name(3))
        // Só as que faltam: a decidida saiu, e a pedida vem primeiro.
        list.show(.remaining, from: name(3))
        XCTAssertEqual(list.queue, (2...4).map(name))
        XCTAssertEqual(list.current, name(3))
        model.markAllReviewed(id)
        list.show(.remaining)
        XCTAssertTrue(list.isFinished, "nada para revisar")
        list.step(1)
        XCTAssertTrue(list.isFinished)
    }

    @MainActor
    func testOnlyTheChosenOnes() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(6)
        let model = await stage.open()
        let id = try await stage.importEvent()
        let list = ReviewList(model: model, event: id)
        list.open(ReviewRequest(scope: .chosen, chosen: [name(2), "sumiu.CR2", name(5)], startID: name(5)))
        XCTAssertEqual(list.queue, [name(2), name(5)])
        XCTAssertEqual(list.current, name(5))
        // Trocar para todas e voltar: as escolhidas continuam à mão.
        list.show(.all)
        XCTAssertEqual(list.queue.count, 6)
        XCTAssertFalse(list.chosen.isEmpty)
        list.show(.chosen)
        XCTAssertEqual(list.queue, [name(2), name(5)])
        // A foto do cartão novo não entra numa lista escolhida a dedo.
        try stage.shoot(3, from: 101, folder: "101CANON")
        model.startImport(stage.order(appendTo: id))
        try await stage.idle(id)
        list.addNewPhotos()
        XCTAssertEqual(list.queue, [name(2), name(5)])
        XCTAssertEqual(list.photo(name(101))?.id, name(101))
    }

    @MainActor
    func testUndoGoesBackToThePhoto() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(6)
        let model = await stage.open()
        let id = try await stage.importEvent()
        let list = ReviewList(model: model, event: id)
        list.open(ReviewRequest(scope: .remaining))
        for _ in 0..<3 {
            model.setVerdict(.reject, for: [list.current!], in: id)
            list.advance()
        }
        XCTAssertEqual(list.current, name(4))
        await model.undoNow()
        XCTAssertTrue(list.follow(try XCTUnwrap(model.lastUndone)))
        XCTAssertEqual(list.current, name(3))
        // Muitas de uma vez: a fila é montada de novo com elas.
        model.markAllReviewed(id)
        list.show(.remaining)
        XCTAssertTrue(list.isFinished)
        await model.undoNow()
        XCTAssertTrue(list.follow(try XCTUnwrap(model.lastUndone)))
        XCTAssertEqual(list.queue, (3...6).map(name))
        XCTAssertEqual(list.current, name(3))
        // O que foi desfeito em outro evento, ou fora da fila, não muda nada aqui.
        XCTAssertFalse(list.follow(UndoneStep(name: "", event: UUID(), photoIDs: [name(5)])))
        XCTAssertFalse(list.follow(UndoneStep(name: "", event: id, photoIDs: [name(1)])))
        XCTAssertFalse(list.follow(UndoneStep(name: "Ajuste", event: id, photoIDs: [])))
        XCTAssertEqual(list.current, name(3))
    }

    @MainActor
    func testNewPhotosGoToTheEnd() async throws {
        let stage = try Stage()
        defer { stage.close() }
        // O cartão novo é de antes: no evento, as fotos dele ficam no começo.
        try stage.shoot(3, from: 11)
        let model = await stage.open()
        let id = try await stage.importEvent()
        let list = ReviewList(model: model, event: id)
        list.open(ReviewRequest(scope: .remaining))
        list.step(1)
        try stage.shoot(2, folder: "101CANON")
        model.startImport(stage.order(appendTo: id))
        try await stage.idle(id)
        list.addNewPhotos()
        XCTAssertEqual(list.queue, [11, 12, 13, 1, 2].map(name))
        XCTAssertEqual(list.current, name(12), "a que você está vendo não muda")
        XCTAssertEqual(list.photo?.id, name(12))
        // Terminou a lista e chegaram mais: continua na primeira delas.
        while !list.isFinished { list.advance() }
        try stage.shoot(2, from: 21, folder: "102CANON")
        model.startImport(stage.order(appendTo: id))
        try await stage.idle(id)
        list.addNewPhotos()
        XCTAssertFalse(list.isFinished)
        XCTAssertEqual(list.current, name(21))
    }

    /// Andar só avisa quem mostra a foto: a barra de ferramentas e a lista da
    /// tira de miniaturas ficam quietas.
    @MainActor
    func testWalkingOnlyTouchesThePhoto() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(5)
        let model = await stage.open()
        let id = try await stage.importEvent()
        let list = ReviewList(model: model, event: id)
        list.open(ReviewRequest(scope: .remaining))
        let photo = Flag(), rest = Flag()
        withObservationTracking { _ = list.photo } onChange: { photo.raise() }
        withObservationTracking { _ = (list.queue, list.scope, list.chosen, list.isFinished, model.undoName, model.nextUndoEvent) } onChange: { rest.raise() }
        list.step(1)
        XCTAssertTrue(photo.isUp)
        XCTAssertFalse(rest.isUp)
        // Decidir de novo com o mesmo nome no ⌘Z também não refaz o menu.
        model.setVerdict(.keep, for: [name(2)], in: id)
        let menu = Flag()
        withObservationTracking { _ = (model.undoName, model.redoName, model.nextUndoEvent) } onChange: { menu.raise() }
        list.advance()
        model.setVerdict(.keep, for: [name(3)], in: id)
        XCTAssertFalse(menu.isUp)
        model.setVerdict(.reject, for: [name(3)], in: id)
        XCTAssertTrue(menu.isUp)
    }
}

private final class Flag: @unchecked Sendable {
    private(set) var isUp = false
    func raise() { isUp = true }
}
