import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Do cartão até o XMP, com o app inteiro.
final class ImportFlowTests: XCTestCase {
    @MainActor
    func testCardToLightroom() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let names = try stage.shoot(60)
        let before = stage.cardFiles()
        let model = await stage.open()
        try await stage.wait { model.cards.first?.contents != nil }
        XCTAssertEqual(model.cards.first?.contents?.newPhotos, 60)

        let id = try XCTUnwrap(model.startImport(stage.order(ejects: true)))
        XCTAssertEqual(model.selection, .session(id))
        XCTAssertTrue(stage.mac.isAwake)
        try await stage.idle(id)

        let event = try XCTUnwrap(model.session(id))
        XCTAssertEqual(event.status, .ready)
        XCTAssertEqual(event.photos.map(\.id), names)
        XCTAssertEqual(event.summary.rejected, 12)
        XCTAssertEqual(event.timings?.parts, 1)
        XCTAssertEqual(event.timings?.copiedFiles, 60)
        XCTAssertEqual(event.learningScope, .pending)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), 1)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), -1)
        // O cartão saiu sozinho, e nada foi escrito nele.
        try await stage.wait { stage.mac.ejected == [stage.volume] }
        XCTAssertEqual(stage.cardFiles(), before)
        try await stage.wait { model.cards.isEmpty }
        XCTAssertEqual(model.jobs[id]?.phase, .done)
        XCTAssertFalse(stage.mac.isAwake)
        XCTAssertEqual(stage.mac.notices.count, 1)
        XCTAssertEqual(stage.mac.notices.first?.body, "48 mantidas, 12 rejeitadas. Já pode abrir no Lightroom.")
        XCTAssertEqual(stage.mac.asked, 1, "só pede para notificar quando há o que esperar")
        XCTAssertNil(model.alert)
    }

    @MainActor
    func testCardLeavesBeforeTheAnalysisEnds() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(40)
        let model = await stage.open()
        let hold = DispatchSemaphore(value: 0)
        stage.lab.analyzer.onEach { count in if count == 10 { hold.wait() } }
        let id = try XCTUnwrap(model.startImport(stage.order(ejects: true)))
        try await stage.wait { stage.lab.analyzer.analyzed.count > 10 }
        // O cartão não espera a análise.
        try await stage.wait { stage.mac.ejected == [stage.volume] }
        XCTAssertTrue(model.isBusy(id))
        try FileManager.default.removeItem(at: stage.card)
        hold.signal()
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.summary.analyzed, 40)
        XCTAssertEqual(model.session(id)?.status, .ready)
    }

    @MainActor
    func testPauseCloseAndGoOn() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(200)
        stage.defaults.set("economic", forKey: "analysisSpeed")
        var model = await stage.open()
        let hold = DispatchSemaphore(value: 0)
        stage.lab.analyzer.onEach { count in if count > 120 { _ = hold.wait(timeout: .now() + 5) } }
        let id = try XCTUnwrap(model.startImport(stage.order()))
        try await stage.wait { stage.lab.analyzer.analyzed.count > 120 }
        model.pause(id)
        try await stage.wait(2) { !model.isBusy(id) }
        XCTAssertEqual(model.session(id)?.status, .paused)
        XCTAssertNil(model.jobs[id])
        XCTAssertGreaterThanOrEqual(model.session(id)?.summary.analyzed ?? 0, 100)
        XCTAssertTrue(stage.mac.notices.isEmpty)
        for _ in 0..<8 { hold.signal() }
        model.flushPendingWrites()

        // O app fecha e abre: continua de onde parou, sem refazer o que já fez.
        stage.lab.analyzer.onEach(nil)
        model = await stage.open()
        let saved = try XCTUnwrap(model.session(id)?.summary.analyzed)
        XCTAssertEqual(model.session(id)?.status, .paused)
        XCTAssertGreaterThanOrEqual(saved, 100)
        let already = stage.lab.analyzer.analyzed.count
        model.resume(id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.status, .ready)
        XCTAssertEqual(model.session(id)?.summary.analyzed, 200)
        XCTAssertEqual(stage.lab.analyzer.analyzed.count - already, 200 - saved)
        XCTAssertEqual(try stage.rating("IMG_0200.CR2", of: id), -1)
    }

    @MainActor
    func testClosingInTheMiddleOfTheAnalysisIsAPause() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(120)
        var model = await stage.open()
        let hold = DispatchSemaphore(value: 0)
        stage.lab.analyzer.onEach { count in if count > 70 { _ = hold.wait(timeout: .now() + 3) } }
        let id = try XCTUnwrap(model.startImport(stage.order()))
        let disk = SessionStore(root: stage.support.appendingPathComponent("Sessions"))
        try await stage.wait { disk.loadIndex().first?.summary.analyzed ?? 0 >= 50 }
        // O app cai: nada mais é salvo.
        let second = await stage.open()
        XCTAssertEqual(second.session(id)?.status, .paused)
        XCTAssertGreaterThanOrEqual(second.session(id)?.summary.analyzed ?? 0, 50)
        XCTAssertEqual(second.session(id)?.summary.photos, 120)
        model.pause(id)
        for _ in 0..<20 { hold.signal() }
        try await stage.wait { !model.isBusy(id) }
        model = second
        _ = model
    }

    @MainActor
    func testPausedCopyGoesOnWhileTheCardIsThere() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(300)
        let model = await stage.open()
        let id = try XCTUnwrap(model.startImport(stage.order()))
        try await stage.wait { model.jobs[id]?.phase == .copying && (model.jobs[id]?.completed ?? 0) > 20 }
        // É o que o app pergunta antes de encerrar.
        let left = try XCTUnwrap(model.photosLeftToCopy)
        XCTAssertGreaterThan(left, 0)
        XCTAssertLessThan(left, 280)
        model.pause(id)
        try await stage.wait { !model.isBusy(id) }
        XCTAssertNil(model.photosLeftToCopy)
        let copied = model.session(id)?.summary.photos ?? 0
        XCTAssertGreaterThan(copied, 20)
        XCTAssertLessThan(copied, 300)
        XCTAssertEqual(model.session(id)?.status, .paused)
        XCTAssertTrue(stage.lab.analyzer.analyzed.isEmpty)
        model.resume(id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.summary.analyzed, 300)
        XCTAssertEqual(model.session(id)?.status, .ready)
    }

    @MainActor
    func testSecondCardWhileTheFirstIsAnalyzed() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(30)
        let model = await stage.open()
        let id = try await stage.importEvent()
        XCTAssertEqual(model.session(id)?.status, .ready)

        // Mais fotos no mesmo evento: dá para decidir enquanto elas são analisadas.
        try stage.shoot(30, from: 101, folder: "101CANON")
        let hold = DispatchSemaphore(value: 0)
        stage.lab.analyzer.onEach { count in if count == 45 { hold.wait() } }
        XCTAssertEqual(model.startImport(stage.order(appendTo: id)), id)
        try await stage.wait { stage.lab.analyzer.analyzed.count > 45 }
        // Só o que o app já escolheu está para revisar: as novas esperam o fim da análise.
        XCTAssertEqual(model.session(id)?.summary.toReview, 30)
        XCTAssertEqual(model.reviewQueue(.remaining, of: id).count, 30)
        XCTAssertEqual(model.reviewQueue(.all, of: id).last, "IMG_0030.CR2")
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        model.setVerdict(.keep, for: ["IMG_0005.CR2"], in: id)
        XCTAssertEqual(model.session(id)?.summary.toReview, 28)
        // E um terceiro cartão entra na fila sem parar o que está rodando.
        try stage.shoot(20, from: 201, folder: "102CANON")
        model.startImport(stage.order(appendTo: id))
        try await stage.wait { model.session(id)?.summary.photos == 80 }
        XCTAssertEqual(model.jobs[id]?.phase, .analyzing, "a análise continua na frente")
        hold.signal()
        try await stage.idle(id)

        let event = try XCTUnwrap(model.session(id))
        XCTAssertEqual(event.summary.analyzed, 80)
        XCTAssertEqual(event.photos.count, 80)
        XCTAssertEqual(event.timings?.parts, 3)
        XCTAssertEqual(event.summary.toReview, 78)
        XCTAssertEqual(model.reviewQueue(.remaining, of: id).count, 78, "as novas entram já escolhidas")
        XCTAssertFalse(event.canContinue)
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.override, .reject)
        XCTAssertEqual(stage.photo("IMG_0005.CR2", of: id)?.override, .keep)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 1)
        XCTAssertEqual(try stage.rating("IMG_0201.CR2", of: id), 1)
        // O que você decidiu no meio ainda dá para desfazer.
        XCTAssertEqual(model.undoName, "Manter Foto")
        await model.undoNow()
        XCTAssertNil(stage.photo("IMG_0005.CR2", of: id)?.override)
    }

    /// O que já foi analisado do segundo cartão fica guardado no meio, mas só
    /// entra na revisão depois que o app escolhe com o evento inteiro.
    @MainActor
    func testNewPhotosWaitForTheSelection() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        let model = await stage.open()
        let id = try await stage.importEvent()
        try stage.shoot(80, from: 101, folder: "101CANON")
        let hold = DispatchSemaphore(value: 0)
        stage.lab.analyzer.onEach { count in if count == 95 { hold.wait() } }
        model.startImport(stage.order(appendTo: id))
        try await stage.wait { (model.session(id)?.summary.analyzed ?? 0) >= 70 }
        let summary = try XCTUnwrap(model.session(id)?.summary)
        XCTAssertEqual(summary.decided, 20)
        XCTAssertEqual(summary.toReview, 20)
        XCTAssertEqual(summary.kept + summary.rejected, 20)
        for scope in [ReviewScope.remaining, .all] { XCTAssertEqual(model.reviewQueue(scope, of: id).count, 20) }
        hold.signal()
        try await stage.idle(id)
        for scope in [ReviewScope.remaining, .all] { XCTAssertEqual(model.reviewQueue(scope, of: id).count, 100) }
    }

    /// Pausado depois da última foto do segundo cartão, antes da seleção: o
    /// evento continua utilizável, mas avisa que falta terminar.
    @MainActor
    func testPausedBeforeTheSelectionCanGoOn() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        var model = await stage.open()
        let id = try await stage.importEvent()
        try stage.shoot(10, from: 101, folder: "101CANON")
        model.startImport(stage.order(appendTo: id))
        try await stage.idle(id)
        // Como fica quando a pausa cai entre a análise e a seleção.
        let folder = try XCTUnwrap(model.session(id)?.folderURL)
        model.update(id) { event in
            for index in event.photos.indices where FakeAnalyzer.number(event.photos[index].id) > 100 {
                event.photos[index].decision = nil
                event.photos[index].plan = nil
                event.photos[index].written = nil
            }
            event.isUnfinished = true
            event.refreshSummary()
        }
        for number in 101...110 { try FileManager.default.removeItem(at: folder.appendingPathComponent("IMG_0\(number).xmp")) }

        let paused = try XCTUnwrap(model.session(id))
        XCTAssertEqual(paused.status, .ready)
        XCTAssertEqual(paused.summary.waiting, 0, "todas foram analisadas")
        XCTAssertEqual(paused.summary.analyzed, 30)
        XCTAssertEqual(paused.summary.decided, 20)
        XCTAssertEqual(paused.summary.kept + paused.summary.rejected, 20)
        XCTAssertTrue(paused.canContinue)
        XCTAssertEqual(model.notices(for: paused).first, .stopped(left: 0))
        // Marcar tudo como revisado não trava uma foto que o app ainda não escolheu.
        model.markAllReviewed(id)
        XCTAssertNil(stage.photo("IMG_0101.CR2", of: id)?.override)
        XCTAssertNotNil(stage.photo("IMG_0002.CR2", of: id)?.override)

        // Vale também depois de fechar o app.
        model.flushPendingWrites()
        model = await stage.open()
        XCTAssertEqual(model.session(id)?.canContinue, true)
        model.resume(id)
        try await stage.idle(id)
        let done = try XCTUnwrap(model.session(id))
        XCTAssertEqual(done.summary.decided, 30)
        XCTAssertFalse(done.canContinue)
        XCTAssertEqual(stage.lab.analyzer.analyzed.count, 30, "não analisa de novo")
        XCTAssertEqual(try stage.rating("IMG_0101.CR2", of: id), 1)
    }

    /// O app caiu enquanto gravava os XMP do segundo cartão.
    @MainActor
    func testMissingSidecarsAreWrittenAfterACrash() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        var model = await stage.open()
        let id = try await stage.importEvent()
        model.update(id) { event in
            event.status = .analyzing
            event.isUnfinished = true
        }
        model.flushPendingWrites()
        let folder = try XCTUnwrap(model.session(id)?.folderURL)
        for name in ["IMG_0002.xmp", "IMG_0003.xmp"] { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        model = await stage.open()
        let event = try XCTUnwrap(model.session(id))
        XCTAssertEqual(event.status, .ready)
        XCTAssertEqual(model.notices(for: event).first, .stopped(left: 0))
        model.resume(id)
        try await stage.idle(id)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), 1)
        XCTAssertEqual(try stage.rating("IMG_0003.CR2", of: id), 1)
        XCTAssertEqual(model.session(id)?.canContinue, false)
    }

    @MainActor
    func testNothingStartsWithoutSpace() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(10)
        stage.lab.freeSpace = 0
        let model = await stage.open()
        let id = try XCTUnwrap(model.startImport(stage.order()))
        try await stage.wait { !model.isBusy(id) }
        XCTAssertNil(model.session(id), "não deixa um evento vazio na lista")
        XCTAssertEqual(model.alert?.title, "A importação não começou")
        XCTAssertTrue(model.alert?.message.contains("espaço") == true)
        XCTAssertEqual(model.selection, .home)
    }

    @MainActor
    func testCardRemovedInTheMiddle() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(200)
        let model = await stage.open()
        let id = try XCTUnwrap(model.startImport(stage.order(ejects: true)))
        try await stage.wait { (model.jobs[id]?.completed ?? 0) > 20 }
        try FileManager.default.moveItem(at: stage.volume, to: stage.root.appendingPathComponent("fora"))
        try await stage.idle(id)
        let event = try XCTUnwrap(model.session(id))
        XCTAssertEqual(event.status, .ready, "o que chegou é analisado")
        XCTAssertGreaterThan(event.photos.count, 20)
        XCTAssertEqual((event.missingFiles?.count ?? 0) + event.photos.count, 200)
        XCTAssertTrue(stage.mac.ejected.isEmpty)
        // O aviso sai quando a cópia para, sem esperar a análise.
        XCTAssertEqual(model.alert?.title, "\(event.missingFiles?.count ?? 0) fotos não foram copiadas")
        XCTAssertEqual(stage.mac.notices.first?.title, model.alert?.title)
        XCTAssertFalse(model.canCopyAgain(id))
        // O cartão volta: continuar copia só o que falta.
        try FileManager.default.moveItem(at: stage.root.appendingPathComponent("fora"), to: stage.volume)
        XCTAssertTrue(model.canCopyAgain(id))
        model.resume(id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.photos.count, 200)
        XCTAssertNil(model.session(id)?.missingFiles)
        try await stage.wait { stage.mac.ejected == [stage.volume] }
    }

    func testMissingPhotosAreExplained() {
        var result = PhotoIntake.Result(copied: 805)
        result.missing = [MissingFile(name: "IMG_0007.CR2", reason: "não deu para abrir o arquivo no cartão")]
        let one = AppModel.missingPhotos(result)
        XCTAssertEqual(one.title, "1 foto não foi copiada")
        XCTAssertTrue(one.message.hasPrefix("IMG_0007.CR2: não deu para abrir o arquivo no cartão\n\n"))
        XCTAssertTrue(one.message.contains("salvar esta foto"))
        result.missing = (1...5).map { MissingFile(name: "IMG_000\($0).CR2", reason: "a cópia não ficou igual ao original") }
        let many = AppModel.missingPhotos(result)
        XCTAssertEqual(many.title, "5 fotos não foram copiadas")
        XCTAssertTrue(many.message.contains("\ne mais 2\n"))
        XCTAssertFalse(many.message.contains("IMG_0004"))
    }

    @MainActor
    func testSameNameAndDate() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(5)
        let model = await stage.open()
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        guard case .free = model.destination(eventName: "Culto", date: date) else { return XCTFail("a pasta não existe") }
        let id = try await stage.importEvent()
        guard case .event(id, _) = model.destination(eventName: "Culto", date: date) else { return XCTFail("deveria achar o evento") }
        let other = model.anotherFolder(eventName: "Culto", date: date)
        XCTAssertNotEqual(other.path, stage.folder(id).path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
        try FileManager.default.createDirectory(at: model.destination(eventName: "Ensaio", date: date).folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: model.destination(eventName: "Ensaio", date: date).folder.appendingPathComponent("a.jpg"))
        guard case .occupied = model.destination(eventName: "Ensaio", date: date) else { return XCTFail("a pasta tem outras coisas") }
    }

    @MainActor
    func testAnEventWithoutSelectionOrEditingStaysThatWay() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(10)
        let model = await stage.open()
        let id = try await stage.importEvent {
            $0.culling.enabled = false
            $0.editingEnabled = false
            $0.allowMonochrome = false
            $0.intensity = .natural
        }
        let event = try XCTUnwrap(model.session(id))
        XCTAssertEqual(event.summary.rejected, 0)
        XCTAssertEqual(event.cullingEnabled, false)
        XCTAssertNil(event.cullingOverride, "só a chave mudou")
        XCTAssertTrue(event.photos.allSatisfy { $0.plan?.settings.values.isEmpty ?? true })
        // Refazer não liga o que você desligou.
        model.reprocess(id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.summary.rejected, 0)
        // O próximo evento começa do perfil, não daqui.
        XCTAssertTrue(EventOptions(profile: model.currentProfile!).culling.enabled)
        XCTAssertTrue(EventOptions(profile: model.currentProfile!).allowMonochrome)
    }

    @MainActor
    func testAFolderOnTheCardIsNeverWritten() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(6)
        let model = await stage.open()
        model.requestImport(folder: stage.card.appendingPathComponent("100CANON"))
        try await stage.wait { model.importRequest != nil }
        XCTAssertEqual(model.importRequest?.isCard, true)
        XCTAssertEqual(model.importRequest?.volume, stage.volume)

        // Um evento antigo que trabalhava na pasta do cartão: o app não grava lá.
        let before = stage.cardFiles()
        var order = stage.order()
        order.source = stage.card.appendingPathComponent("100CANON")
        order.copies = false
        let id = try XCTUnwrap(model.startImport(order))
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.status, .ready)
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        await model.settleSidecars(id)
        await model.checkLightroom(id)
        XCTAssertEqual(stage.cardFiles(), before)
        XCTAssertTrue(model.eventsOnCard.contains(id))
    }

    @MainActor
    func testBrokenPhotosAreCountedNotHidden() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        stage.lab.analyzer.fail(["IMG_0002.CR2", "IMG_0003.CR2"])
        let model = await stage.open()
        let id = try await stage.importEvent()
        XCTAssertEqual(model.session(id)?.status, .ready)
        XCTAssertEqual(model.session(id)?.summary.failed, 2)
        XCTAssertTrue(stage.mac.notices.first?.body.contains("2 fotos com erro") == true)
    }

    @MainActor
    func testAnalyzeEverythingAgainKeepsYourDecisions() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        let model = await stage.open()
        let id = try await stage.importEvent { $0.allowMonochrome = false }
        model.setVerdict(.keep, for: ["IMG_0005.CR2"], in: id)
        await model.settleSidecars(id)
        let count = stage.lab.analyzer.analyzed.count
        model.reanalyze(id, all: true)
        try await stage.wait { stage.lab.analyzer.analyzed.count == count + 20 }
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.status, .ready)
        XCTAssertEqual(stage.photo("IMG_0005.CR2", of: id)?.override, .keep)
        XCTAssertEqual(model.session(id)?.allowMonochrome, false)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 1)
        XCTAssertEqual(model.undoName, "Manter Foto")
    }
}
