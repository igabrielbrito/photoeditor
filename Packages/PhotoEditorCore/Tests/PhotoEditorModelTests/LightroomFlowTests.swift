import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// O vai e volta com o Lightroom e o que o app aprende com ele.
final class LightroomFlowTests: XCTestCase {
    @MainActor
    private func ready(_ stage: Stage, photos: Int = 20) async throws -> UUID {
        try stage.shoot(photos)
        await stage.open()
        try stage.addPresets()
        return try await stage.importEvent()
    }

    @MainActor
    func testRatingsFromLightroomBecomeYourDecisions() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        try stage.editInLightroom("IMG_0001.CR2", of: id, rating: -1)
        try stage.editInLightroom("IMG_0005.CR2", of: id, rating: 3)
        // O Lightroom regravou esta sem mudar nada.
        try stage.editInLightroom("IMG_0002.CR2", of: id, rating: 1)
        model.selection = .home
        model.selection = .session(id)
        model.becameActive()
        try await stage.wait { stage.photo("IMG_0001.CR2", of: id)?.override == .reject }
        XCTAssertEqual(stage.photo("IMG_0005.CR2", of: id)?.override, .keep)
        XCTAssertNil(stage.photo("IMG_0002.CR2", of: id)?.override)
        XCTAssertEqual(model.editedCount(id), 0, "nota não é edição")
        // As notas que você deu lá não são trocadas pelas do app.
        await model.settleSidecars(id)
        model.reprocess(id)
        try await stage.idle(id)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 3)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
    }

    /// O app não regrava uma foto que você editou no Lightroom. Por isso ela
    /// também não muda de lado no app quando a seleção é refeita: os dois
    /// dizem o mesmo até você decidir.
    @MainActor
    func testEditedPhotosDoNotChangeSides() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        func edit(_ number: Int) throws {
            let name = String(format: "IMG_%04d.CR2", number)
            try stage.editInLightroom(name, of: id, ["Exposure2012": "+1.35"], rating: stage.rating(name, of: id))
        }
        func select(_ blur: RuleAction) async throws {
            var rules = model.cullingSettings(for: model.session(id)!)
            rules.blur = blur
            model.applyCulling(rules, to: id)
            try await stage.idle(id)
        }
        /// As rejeitadas no app, que têm que ser as mesmas dos arquivos.
        func rejected(line: UInt = #line) throws -> [Int] {
            let photos = model.session(id)!.photos, files = try photos.filter { try stage.rating($0.id, of: id) == -1 }.map(\.id)
            XCTAssertEqual(files, photos.filter { $0.verdict == .reject }.map(\.id), "o app e o Lightroom dizem o mesmo", line: line)
            return files.map(FakeAnalyzer.number)
        }
        XCTAssertEqual(try rejected(), [5, 10, 15, 20])
        // Rejeitada pelo app e editada por você, que o app ainda nem conferiu.
        try edit(5)
        try await select(.ignore)
        XCTAssertEqual(try rejected(), [5])
        // Mantida e editada: não é rejeitada sozinha, nem analisando tudo de novo.
        try edit(10)
        try await select(.reject)
        XCTAssertEqual(try rejected(), [5, 15, 20])
        // Editada depois do ajuste: ⌘Z traz as outras de volta, e refazer também.
        try edit(15)
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(try rejected(), [5, 15])
        await model.redoNow()
        try await stage.idle(id)
        XCTAssertEqual(try rejected(), [5, 15, 20])
        model.reanalyze(id, all: true)
        try await stage.wait { model.isBusy(id) }
        try await stage.idle(id)
        XCTAssertEqual(try rejected(), [5, 15, 20])
        // Você decidiu: aí a nota muda, e a sua edição fica.
        model.setVerdict(.keep, for: ["IMG_0005.CR2"], in: id)
        model.setVerdict(.reject, for: ["IMG_0010.CR2"], in: id)
        try await stage.idle(id)
        XCTAssertEqual(try rejected(), [10, 15, 20])
        for name in ["IMG_0005.CR2", "IMG_0010.CR2", "IMG_0015.CR2"] {
            XCTAssertEqual(try Sidecar.parse(stage.text(name, of: id)).settings.values["Exposure2012"], "+1.35")
        }
    }

    /// Sem espaço no Mac, o macOS deixa até os XMP só no iCloud: o app pede
    /// todos juntos antes de ler, e não baixa as fotos sem você pedir.
    @MainActor
    func testSidecarsOnlyInICloudComeTogether() async throws {
        let stage = try Stage()
        defer { stage.close() }
        stage.lab.isInCloud = true
        try stage.shoot(5)
        let model = await stage.open()
        let id = try await stage.importEvent()
        try await stage.idle(id)
        let away: Set = ["IMG_0001.CR2", "IMG_0001.xmp", "IMG_0002.xmp"]
        stage.lab.onlyInCloud = away
        await model.checkLightroom(id)
        XCTAssertEqual(stage.lab.onlyInCloud, ["IMG_0001.CR2"])
        // Antes de gravar também, mas só o que vai ser gravado.
        stage.lab.onlyInCloud = away
        model.setVerdict(.reject, for: ["IMG_0002.CR2"], in: id)
        try await stage.idle(id)
        XCTAssertEqual(stage.lab.onlyInCloud, ["IMG_0001.CR2", "IMG_0001.xmp"])
        // E, num ajuste, as que mudariam de lado, para ver se são edições suas.
        stage.lab.onlyInCloud = away.union(["IMG_0005.xmp"])
        let session = try XCTUnwrap(model.session(id))
        var decided = session.photos
        decided[4].decision?.verdict = .keep
        let edited = await model.editedChangingSides(in: session, with: decided)
        XCTAssertEqual(edited, [])
        XCTAssertEqual(stage.lab.onlyInCloud, away)
    }

    /// Ir e voltar do Lightroom várias vezes não empilha conferências, e a última mudança aparece.
    @MainActor
    func testChecksDoNotPileUp() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(5)
        let model = await stage.open()
        let id = try await stage.importEvent()
        try await stage.idle(id)
        try await stage.wait { model.lightroomChecks.isEmpty }
        for _ in 0..<5 { model.checkLightroomEdits(id) }
        XCTAssertEqual(model.lightroomChecks, [id: true])
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+1.35"], rating: 1)
        model.checkLightroomEdits(id)
        try await stage.wait { model.lightroomChecks.isEmpty }
        XCTAssertEqual(model.editedCount(id), 1)
    }

    /// Você decide aqui enquanto o app confere o Lightroom: vale a sua última
    /// decisão, e as notas das outras fotos chegam do mesmo jeito.
    @MainActor
    func testDecidingWhileTheAppChecksLightroom() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        try await stage.wait { model.lightroomChecks.isEmpty }
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+1.35"], rating: 3)
        try stage.editInLightroom("IMG_0002.CR2", of: id, rating: -1)
        try stage.editInLightroom("IMG_0005.CR2", of: id, rating: 1)
        try await stage.checkLightroom(id) {
            // Uma já foi gravada quando a leitura termina; a outra ainda espera.
            model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
            await model.settleSidecars(id)
            model.setVerdict(.keep, for: ["IMG_0002.CR2"], in: id)
            XCTAssertTrue(model.hasSidecarWork(id))
        }
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.override, .reject)
        XCTAssertEqual(stage.photo("IMG_0002.CR2", of: id)?.override, .keep)
        XCTAssertEqual(stage.photo("IMG_0005.CR2", of: id)?.override, .keep, "a nota do Lightroom")
        try await stage.idle(id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), 1)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0001.CR2", of: id)).settings.values["Exposure2012"], "+1.35")
        await model.checkLightroom(id)
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.override, .reject)
        XCTAssertEqual(model.editedCount(id), 1)
    }

    @MainActor
    func testOpenInLightroomWritesWhatWasWaiting() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        model.openInLightroom(model.session(id)!)
        XCTAssertEqual(model.openingLightroom, id)
        try await stage.wait { !stage.mac.opened.isEmpty }
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        XCTAssertEqual(stage.mac.opened.first?.folder.path, stage.folder(id).path)
        XCTAssertNil(model.openingLightroom)
        model.lightroomChanged(terminated: false)
        XCTAssertTrue(model.lightroomRunning)
        XCTAssertFalse(model.lightroomNeedsReopen(model.session(id)!))

        // Mudou aqui com ele aberto: precisa abrir de novo.
        model.setVerdict(.reject, for: ["IMG_0002.CR2"], in: id)
        await model.settleSidecars(id)
        XCTAssertTrue(model.lightroomNeedsReopen(model.session(id)!))
        model.reopenLightroom(id)
        try await stage.wait { stage.mac.opened.count == 2 }
        model.lightroomChanged(terminated: false)
        XCTAssertFalse(model.lightroomNeedsReopen(model.session(id)!))
        XCTAssertNil(model.reopeningLightroom)
    }

    @MainActor
    func testLightroomIsNotOpenedWithoutTheFolder() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model, folder = stage.folder(id)
        let away = stage.root.appendingPathComponent("fora")
        try FileManager.default.moveItem(at: folder, to: away)
        model.openInLightroom(model.session(id)!)
        XCTAssertNil(model.openingLightroom)
        XCTAssertEqual(model.alert?.title, "Pasta do evento não encontrada")
        XCTAssertTrue(model.foldersGone.contains(id))
        model.reopenLightroom(id)
        XCTAssertNil(model.reopeningLightroom)
        XCTAssertTrue(stage.mac.opened.isEmpty)
        XCTAssertNil(model.session(id)?.openedInLightroomAt)

        // O disco voltou: abre normalmente, e o aviso sai.
        try FileManager.default.moveItem(at: away, to: folder)
        model.openInLightroom(model.session(id)!)
        XCTAssertTrue(model.foldersGone.isEmpty)
        try await stage.wait { stage.mac.opened.count == 1 }
        XCTAssertNotNil(model.session(id)?.openedInLightroomAt)
    }

    @MainActor
    func testLightroomThatDoesNotQuit() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        stage.mac.state = LightroomState(isRunning: true, launchedAt: Date())
        stage.mac.quits = false
        model.lightroomChanged(terminated: false)
        model.reopenLightroom(id)
        try await stage.wait { model.waitingLightroomQuit }
        XCTAssertTrue(stage.mac.opened.isEmpty)
        // Você fecha: o app abre de novo.
        stage.mac.state = LightroomState()
        model.lightroomChanged(terminated: true)
        try await stage.wait { !stage.mac.opened.isEmpty }
        XCTAssertFalse(model.waitingLightroomQuit)
    }

    @MainActor
    func testLearningFromYourEdits() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 40), model = stage.model
        let profile = model.profiles[0].id
        model.update(id) { $0.learningScope = .profile }
        for number in [1, 2, 3, 4, 6, 7, 8, 9, 11, 12, 13, 14] {
            try stage.editInLightroom(String(format: "IMG_%04ld.CR2", number), of: id, ["Exposure2012": "+0.90"], rating: 1)
        }
        await model.checkLightroom(id)
        XCTAssertEqual(model.lightroomEdits[id], 12)
        let before = try stage.text("IMG_0001.CR2", of: id)
        model.learn(fromSession: id)
        XCTAssertNotNil(model.learning)
        try await stage.wait { model.learning == nil && model.training == nil && model.alert != nil }
        try await stage.idle(id)
        XCTAssertEqual(model.exampleCounts[profile], 12)
        XCTAssertEqual(model.lightroomEdits[id], 0)
        XCTAssertNotNil(model.session(id)?.learnedAt)
        XCTAssertTrue(model.alert?.message.contains("12 fotos viraram exemplo") == true, model.alert?.message ?? "")
        XCTAssertEqual(try stage.text("IMG_0001.CR2", of: id), before, "as suas edições não mudam")
        // O resto do evento acompanha a sua correção.
        XCTAssertGreaterThan(Double(try Sidecar.parse(stage.text("IMG_0016.CR2", of: id)).settings.values["Exposure2012"] ?? "") ?? 0, 0.5)
        XCTAssertEqual(model.undoName, "Aprender com as Correções")
        // Não ensina duas vezes a mesma coisa.
        await model.checkLightroom(id)
        XCTAssertEqual(model.lightroomEdits[id], 0)
    }

    /// Você muda a edição do evento enquanto o app aprende: a edição dele não vira exemplo seu.
    @MainActor
    func testAdjustingWhileTheAppLearns() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 40), model = stage.model
        for number in [1, 2, 3] { try stage.editInLightroom(String(format: "IMG_%04ld.CR2", number), of: id, ["Exposure2012": "+0.90"], rating: 1) }
        for (turn, intensity) in [StyleIntensity.natural, .full, .balanced].enumerated() {
            var choice = model.editChoice(for: model.session(id)!)
            choice.intensity = intensity
            model.applyEditing(choice, to: id)
            try await Task.sleep(for: .milliseconds(turn * 7))
            model.learn(fromSession: id)
            try await stage.wait { model.learning == nil && model.alert != nil }
            model.alert = nil
            try await stage.idle(id)
            let examples = model.profileStore.loadExamples(for: model.profiles[0].id)
            XCTAssertEqual(Set(examples.map(\.fileName)), ["IMG_0001.CR2", "IMG_0002.CR2", "IMG_0003.CR2"])
            XCTAssertEqual(Set(examples.map { $0.settings.values["Exposure2012"] }), ["+0.90"])
        }
    }

    /// Uma conferência que começou antes de o app aprender não oferece as mesmas fotos de novo.
    @MainActor
    func testACheckInTheMiddleOfLearning() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 5), model = stage.model
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+0.90"], rating: 1)
        await model.checkLightroom(id)
        XCTAssertEqual(model.lightroomEdits[id], 1)
        try await stage.checkLightroom(id) { model.update(id) { $0.learnedAt = Date().addingTimeInterval(1) } }
        XCTAssertEqual(model.lightroomEdits[id], 0)
        XCTAssertEqual(model.editedCount(id), 1)
    }

    // MARK: - Aprender com as revisões

    /// Revisa como quem gosta de fotos claras (`n % 10 >= 5` nas fotos de mentira).
    @MainActor
    private func review(_ range: ClosedRange<Int>, of id: UUID, in model: AppModel) {
        func ids(_ keep: Bool) -> [String] { range.filter { ($0 % 10 >= 5) == keep }.map { String(format: "IMG_%04ld.CR2", $0) } }
        model.setVerdict(.keep, for: ids(true), in: id)
        model.setVerdict(.reject, for: ids(false), in: id)
    }

    @MainActor
    func testClosingTheReviewOffersYourCriterion() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 300), model = stage.model
        let automatic = try XCTUnwrap(model.session(id)?.summary.rejected)
        XCTAssertEqual(automatic, 60)
        review(1...200, of: id, in: model)
        model.reviewClosed(id)
        try await stage.wait { model.criterionOffers[id] != nil }
        let offer = try XCTUnwrap(model.criterionOffers[id])
        XCTAssertEqual(offer.remaining, 100)
        XCTAssertGreaterThan(offer.toReject, 25)
        // Nada muda sozinho.
        XCTAssertEqual(stage.photo("IMG_0231.CR2", of: id)?.verdict, .keep)
        XCTAssertEqual(try stage.rating("IMG_0231.CR2", of: id), 1)

        model.applyCriterion(to: id)
        try await stage.idle(id)
        XCTAssertNil(model.criterionOffers[id])
        XCTAssertEqual(stage.photo("IMG_0231.CR2", of: id)?.verdict, .reject)
        XCTAssertEqual(try stage.rating("IMG_0231.CR2", of: id), -1)
        XCTAssertEqual(model.undoName, "Aplicar o Seu Critério")
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(stage.photo("IMG_0231.CR2", of: id)?.verdict, .keep)
        XCTAssertEqual(try stage.rating("IMG_0231.CR2", of: id), 1)

        // Esquecer as revisões esquece também a seleção aprendida.
        let profile = model.profiles[0].id
        XCTAssertNotNil(model.learningState(for: model.session(id)!)?.model)
        model.forgetReviews(profileID: profile)
        try await stage.wait { model.learningState(for: model.session(id)!)?.outcome == nil }
        XCTAssertTrue(model.profileStore.loadReviews(for: profile).isEmpty)
        XCTAssertNil(model.profileStore.loadSelection(for: profile))
        XCTAssertTrue(model.safety.backups().contains { $0.url.lastPathComponent.contains("esquecer as revisões") })
    }

    /// Segurar E na revisão: a edição do app ou, depois que você mexeu, a sua.
    @MainActor
    func testEditPreviewShowsWhatLightroomReads() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 6), model = stage.model
        let photo = try XCTUnwrap(stage.photo("IMG_0001.CR2", of: id))
        let gray = EditPreview.RGB(0.4, 0.4, 0.4)
        let planned = await model.editPreview(of: photo, in: id)
        XCTAssertEqual(planned?.color(gray), EditPreview(try XCTUnwrap(photo.plan).settings, photo: photo.analysis).color(gray))

        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+2.00", "ConvertToGrayscale": "True"], rating: 1)
        await model.checkLightroom(id)
        let yours = await model.editPreview(of: photo, in: id)
        XCTAssertEqual(yours?.isMonochrome, true)
        XCTAssertGreaterThan(try XCTUnwrap(yours).color(gray).red, 0.6)

        var bare = photo
        bare.id = "OUTRA.CR2"
        bare.plan = nil
        let none = await model.editPreview(of: bare, in: id)
        XCTAssertNil(none)
    }

    @MainActor
    func testReviewsSurviveWithoutTheEvent() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 200), model = stage.model
        review(1...200, of: id, in: model)
        await model.learnReviews(of: id)
        let profile = model.profiles[0].id
        XCTAssertNil(model.selectionModels[profile], "ainda vale só para o evento")
        // Antes de sair da lista, o app pergunta se vale para o perfil.
        model.forgetSession(id)
        try await stage.wait { model.leavingLesson != nil }
        let lesson = try XCTUnwrap(model.leavingLesson)
        XCTAssertEqual(lesson.reviews, 200)
        XCTAssertNotNil(model.session(id))
        model.remove(lesson, using: Set(lesson.parts))
        try await stage.wait { model.session(id) == nil }
        // O app fecha antes de terminar de aprender com elas.
        try await stage.closeNow()
        try await stage.settleLessons()
        let again = stage.model
        XCTAssertNotNil(again.selectionModels[profile], "o que você ensinou continua")
        XCTAssertNotNil(again.reviewResults[profile])
    }
}
