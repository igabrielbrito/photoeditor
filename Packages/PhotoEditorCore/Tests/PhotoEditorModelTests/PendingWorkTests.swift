import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// O app fecha (ou cai) no meio do trabalho: quando abre de novo, ele termina
/// o que faltava e não confunde o que gravou com o que você fez.
final class PendingWorkTests: XCTestCase {
    @MainActor
    private func ready(_ stage: Stage, photos: Int = 20) async throws -> UUID {
        try stage.shoot(photos)
        await stage.open()
        try stage.addPresets()
        let id = try await stage.importEvent()
        try await stage.wait { stage.model.lightroomChecks.isEmpty }
        return id
    }

    /// Fecha com ⌘Q: grava o que dá, e o que estava sendo calculado para ali.
    @MainActor
    private func quit(_ stage: Stage) async -> AppModel {
        stage.model.flushPendingWrites()
        stage.model.calculations = [:]
        return await stage.open()
    }

    @MainActor
    private func natural(_ model: AppModel, _ id: UUID, replacingEdits: Bool = false) {
        var choice = model.editChoice(for: model.session(id)!)
        choice.intensity = .natural
        model.applyEditing(choice, to: id, replacingEdits: replacingEdits)
    }

    @MainActor
    private func finished(_ stage: Stage, _ id: UUID) async throws {
        await stage.model.waitForCatchUp()
        // Você abre o evento.
        stage.model.selection = .session(id)
        try await stage.wait { stage.model.session(id)?.isLoaded == true }
        try await stage.idle(id)
        await stage.model.checkLightroom(id)
        await stage.model.saveNow(id)
        XCTAssertEqual(stage.model.session(id)?.photos.isEmpty, false)
        XCTAssertNil(stage.model.session(id)?.pending)
        XCTAssertNil(stage.model.sessionStore.load(id)?.pending, "no disco também")
    }

    // MARK: - Fechar no meio de um ajuste

    @MainActor
    func testClosingWhileTheEditIsRedone() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage)
        let decisions = stage.model.session(id)!.photos.map(\.decision)
        natural(stage.model, id)
        let model = await quit(stage)
        XCTAssertEqual(model.session(id)?.pending, PendingWork(edits: true))
        try await finished(stage, id)
        XCTAssertEqual(model.session(id)?.intensity, .natural)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20"])
        XCTAssertEqual(model.session(id)!.photos.map(\.decision), decisions, "a seleção não é refeita")
        XCTAssertNil(model.undoName)
        XCTAssertEqual(model.editedCount(id), 0)
    }

    @MainActor
    func testClosingWhileTheSelectionIsRedone() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage)
        XCTAssertGreaterThan(stage.model.session(id)!.summary.rejected, 0)
        var rules = stage.model.cullingSettings(for: stage.model.session(id)!)
        rules.enabled = false
        stage.model.applyCulling(rules, to: id)
        let model = await quit(stage)
        XCTAssertEqual(model.session(id)?.pending, PendingWork(selects: true))
        // Você já mexe em outra coisa antes de ele terminar: as duas valem.
        await model.loadPhotos(of: id)
        natural(model, id)
        XCTAssertEqual(model.undoName, "Ajustar Edição")
        try await finished(stage, id)
        XCTAssertEqual(model.session(id)?.summary.rejected, 0)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 1)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20"])
    }

    /// Se é isso que derruba o app, ele para de insistir. O próximo ajuste seu termina tudo.
    @MainActor
    func testItDoesNotInsistForever() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage)
        natural(stage.model, id)
        stage.model.flushPendingWrites()
        stage.model.calculations = [:]
        var event = try XCTUnwrap(stage.model.sessionStore.load(id))
        event.pending?.attempts = 2
        try stage.model.sessionStore.save(event)
        let model = await stage.open()
        await model.waitForCatchUp()
        XCTAssertEqual(model.session(id)?.pending, PendingWork(edits: true, attempts: 2))
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+40"])
        model.selection = .session(id)
        try await stage.wait { model.session(id)?.isLoaded == true }
        // Uma decisão não dá o trabalho por terminado.
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.pending?.edits, true)
        model.applyCulling(model.cullingSettings(for: model.session(id)!), to: id)
        try await finished(stage, id)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20"])
    }

    // MARK: - Cair no meio da gravação

    @MainActor
    func testACrashWhileWriting() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage)
        // Uma editada e uma com nota sua, que o app ainda não viu.
        try stage.editInLightroom("IMG_0003.CR2", of: id, ["Exposure2012": "+1.35"], rating: 1)
        try stage.editInLightroom("IMG_0005.CR2", of: id, rating: 1)
        let mine = try stage.text("IMG_0003.CR2", of: id)
        XCTAssertEqual(stage.photo("IMG_0005.CR2", of: id)?.verdict, .reject)
        XCTAssertNil(stage.photo("IMG_0005.CR2", of: id)?.override)
        let model = try await stage.crash(writing: id, keeping: 8) { natural(stage.model, id) }
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20", "+40"], "caiu no meio")
        XCTAssertEqual(model.session(id)?.pending, PendingWork(writes: true))
        try await finished(stage, id)
        XCTAssertEqual(model.lightroomEdited[id], ["IMG_0003.CR2"], "as que o app gravou são dele")
        XCTAssertEqual(try stage.text("IMG_0003.CR2", of: id), mine)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: model.session(id)!.photos.compactMap { photo in photo.override.map { (photo.id, $0) } }), ["IMG_0005.CR2": .keep], "só a nota que você deu")
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 1)
        for photo in model.session(id)!.photos where photo.id != "IMG_0003.CR2" {
            XCTAssertEqual(try Sidecar.parse(stage.text(photo.id, of: id)).settings.values["Contrast2012"], "+20", photo.id)
        }
        // E o app continua dono delas: o próximo ajuste chega.
        model.reprocess(id)
        try await stage.idle(id)
        XCTAssertNil(model.alert.flatMap { $0.title.contains("não foram") ? $0 : nil })
        XCTAssertEqual(model.editedCount(id), 1)
    }

    /// O app já não insiste sozinho neste evento: ao abrir, ele confere o
    /// Lightroom e, no caminho, termina os XMP.
    @MainActor
    func testOpeningTheEventFinishesTheSidecars() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage)
        try await stage.crash(writing: id, keeping: 8) { natural(stage.model, id) }
        // De novo no meio do que ele tentou terminar.
        let model = try await stage.crash(writing: id, keeping: 4, changing: { event in
            XCTAssertEqual(event.pending, PendingWork(writes: true, attempts: 1), "a tentativa contou")
            event.pending?.attempts = 2
        }, { await stage.model.waitForCatchUp() })
        await model.waitForCatchUp()
        await model.saveNow(id)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20", "+40"])
        try await finished(stage, id)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20"])
        XCTAssertEqual(model.editedCount(id), 0)
        XCTAssertTrue(model.session(id)!.photos.allSatisfy { $0.override == nil })
    }

    /// As estrelas mudaram com a seleção nova: elas também são do app, e não decisões suas.
    @MainActor
    func testACrashWhileWritingNewStars() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage)
        let model = try await stage.crash(writing: id, keeping: 2) {
            var rules = stage.model.cullingSettings(for: stage.model.session(id)!)
            rules.enabled = false
            stage.model.applyCulling(rules, to: id)
        }
        try await finished(stage, id)
        XCTAssertTrue(model.session(id)!.photos.allSatisfy { $0.override == nil })
        XCTAssertEqual(model.session(id)?.summary.rejected, 0)
        for photo in model.session(id)!.photos { XCTAssertGreaterThan(try stage.rating(photo.id, of: id) ?? 0, 0, photo.id) }
    }

    /// Na primeira importação nenhum XMP tinha registro: nada pode parecer "de fora".
    @MainActor
    func testACrashAtTheEndOfTheFirstImport() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(20)
        await stage.open()
        try stage.addPresets()
        let id = try XCTUnwrap(stage.model.startImport(stage.order()))
        let model = try await stage.crash(writing: id, keeping: 9) {}
        XCTAssertEqual(stage.sidecars(of: id).count, 9)
        XCTAssertEqual(model.session(id)?.status, .paused)
        XCTAssertEqual(model.session(id)?.pending, PendingWork(writes: true))
        await model.waitForCatchUp()
        XCTAssertEqual(stage.sidecars(of: id).count, 9, "espera você continuar")
        model.resume(id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.status, .ready)
        try await finished(stage, id)
        XCTAssertEqual(stage.sidecars(of: id).count, 20)
        XCTAssertEqual(model.editedCount(id), 0)
        XCTAssertTrue(model.session(id)!.photos.allSatisfy { $0.override == nil })
        // Os XMP são do app: a edição nova chega neles.
        natural(model, id)
        try await stage.idle(id)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20"])
    }

    // MARK: - A pasta que não está no lugar

    /// O disco das fotos estava desconectado: o que você decidiu chega nos XMP quando ele volta.
    @MainActor
    func testTheFolderComesBack() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        // Uma você já tinha editado no Lightroom: nela, só a nota muda.
        try stage.editInLightroom("IMG_0002.CR2", of: id, ["Exposure2012": "+1.35"], rating: 1)
        await model.checkLightroom(id)
        let folder = stage.folder(id), away = stage.root.appendingPathComponent("Outro lugar")
        try FileManager.default.moveItem(at: folder, to: away)
        model.setVerdict(.reject, for: ["IMG_0001.CR2", "IMG_0002.CR2"], in: id)
        natural(model, id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.pending, PendingWork(writes: true, decided: ["IMG_0001.CR2", "IMG_0002.CR2"], edited: ["IMG_0002.CR2"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "o app não cria a pasta no lugar dela")
        XCTAssertTrue(model.notices(for: model.session(id)!).contains(.folderGone(path: folder.path)))
        model.setVerdict(.keep, for: ["IMG_0005.CR2"], in: id)
        try await stage.idle(id)
        let waiting = PendingWork(writes: true, decided: ["IMG_0001.CR2", "IMG_0002.CR2", "IMG_0005.CR2"], edited: ["IMG_0002.CR2"])
        // Fecha e abre, ainda sem o disco.
        let again = await quit(stage)
        await again.waitForCatchUp()
        XCTAssertEqual(again.session(id)?.pending, waiting)
        again.selection = .session(id)
        try await stage.wait { again.session(id)?.isLoaded == true && again.lightroomChecks.isEmpty }
        XCTAssertEqual(again.session(id)?.pending, waiting)
        XCTAssertTrue(again.notices(for: again.session(id)!).contains(.folderGone(path: folder.path)))
        XCTAssertNil(again.alert)

        try FileManager.default.moveItem(at: away, to: folder)
        again.becameActive()
        try await stage.wait { again.session(id)?.pending == nil }
        try await finished(stage, id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 1)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), -1)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0002.CR2", of: id)).settings.values["Exposure2012"], "+1.35")
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0003.CR2", of: id)).settings.values["Contrast2012"], "+20")
        XCTAssertEqual(again.editedCount(id), 1)
        XCTAssertFalse(again.notices(for: again.session(id)!).contains(.folderGone(path: folder.path)))
    }

    /// Depois de aprender com a sua edição, o app quer para a foto exatamente
    /// o que você fez. Ela continua sua, mesmo se ele cai no meio de uma
    /// gravação ou a pasta some por um tempo.
    @MainActor
    func testAnEditTheAppLearnedStaysYours() async throws {
        for crashes in [false, true] {
            let stage = try Stage()
            defer { stage.close() }
            let id = try await ready(stage), name = "IMG_0003.CR2"
            func learn() async throws {
                stage.model.learn(fromSession: id)
                try await stage.wait { stage.model.alert != nil && stage.model.training == nil }
                stage.model.alert = nil
            }
            // Com a primeira, o app aprende também o balanço de branco.
            try stage.editInLightroom("IMG_0002.CR2", of: id, ["Exposure2012": "+0.80"], rating: 1)
            try await learn()
            try await stage.idle(id)
            try stage.editInLightroom(name, of: id, ["Exposure2012": "+1.35"], rating: 1)
            let mine = try stage.text(name, of: id)
            if crashes {
                try await stage.crash(writing: id, keeping: 5, learn)
            } else {
                try await learn()
                try await stage.idle(id)
                let folder = stage.folder(id), away = stage.root.appendingPathComponent("Outro lugar")
                try FileManager.default.moveItem(at: folder, to: away)
                stage.model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
                try await stage.idle(id)
                try FileManager.default.moveItem(at: away, to: folder)
                stage.model.becameActive()
                try await stage.wait { stage.model.session(id)?.pending == nil }
            }
            try await finished(stage, id)
            let plan = try XCTUnwrap(stage.photo(name, of: id)?.plan), wanted = DevelopComparison.fingerprint(SidecarComposer.compose(decision: nil, plan: plan, output: OutputSettings(), creatorTool: "").settings)
            XCTAssertEqual(DevelopComparison.change(try Sidecar.parse(mine).settings, fingerprint: wanted), .none, "o app aprendeu e faria igual")
            XCTAssertEqual(stage.model.lightroomEdited[id], ["IMG_0002.CR2", name])
            natural(stage.model, id)
            try await finished(stage, id)
            XCTAssertEqual(try stage.text(name, of: id), mine)
        }
    }

    /// Sem a pasta, o app não esquece o que já sabia do Lightroom.
    @MainActor
    func testWhatWasEditedIsNotForgottenWithoutTheFolder() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 5), model = stage.model
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+1.35"], rating: 1)
        await model.checkLightroom(id)
        let folder = stage.folder(id), away = stage.root.appendingPathComponent("Outro lugar")
        try FileManager.default.moveItem(at: folder, to: away)
        await model.checkLightroom(id)
        XCTAssertEqual(model.editedCount(id), 1)
        XCTAssertTrue(model.foldersGone.contains(id))
        try FileManager.default.moveItem(at: away, to: folder)
        await model.checkLightroom(id)
        XCTAssertEqual(model.editedCount(id), 1)
        XCTAssertTrue(model.foldersGone.isEmpty)

        // E nem se o disco sair bem no meio da leitura.
        stage.lab.isInCloud = true
        stage.lab.onReading { try? FileManager.default.moveItem(at: folder, to: away) }
        await model.checkLightroom(id)
        stage.lab.onReading(nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(model.lightroomEdited[id], ["IMG_0001.CR2"])
    }

    // MARK: - O que faltava aprender

    @MainActor
    func testReviewsWaitingWhenTheAppClosed() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), profileID = stage.model.profiles[0].id
        stage.model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        XCTAssertNil(stage.model.profileStore.loadReviews(of: id, for: profileID))
        let model = await quit(stage)
        await model.waitForCatchUp()
        XCTAssertEqual(model.profileStore.loadReviews(of: id, for: profileID)?.photos.count, 1)
        XCTAssertNotEqual(model.session(id)?.reviewsChanged, true)
    }
}
