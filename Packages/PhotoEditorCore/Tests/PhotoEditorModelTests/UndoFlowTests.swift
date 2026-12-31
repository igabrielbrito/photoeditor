import Dispatch
import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Tudo o que dá para desfazer, com os XMP acompanhando.
final class UndoFlowTests: XCTestCase {
    /// Um evento pronto, com um preset de verdade no perfil.
    @MainActor
    private func ready(_ stage: Stage, photos: Int = 20) async throws -> UUID {
        try stage.shoot(photos)
        await stage.open()
        try stage.addPresets()
        return try await stage.importEvent()
    }

    @MainActor
    func testDecisionsGoBackOneByOne() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        XCTAssertNil(model.undoName)
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        model.setVerdict(.keep, for: ["IMG_0005.CR2", "IMG_0010.CR2"], in: id)
        model.confirmVerdict(of: "IMG_0002.CR2", in: id)
        // Repetir a mesma decisão não é um passo novo.
        model.setVerdict(.keep, for: ["IMG_0002.CR2"], in: id)
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        XCTAssertEqual(try stage.rating("IMG_0010.CR2", of: id), 1)
        XCTAssertEqual(model.session(id)?.summary.reviewed, 4)

        XCTAssertEqual(model.undoName, "Manter Foto")
        var step = await model.undoNow()
        XCTAssertEqual(step?.photoIDs, ["IMG_0002.CR2"])
        XCTAssertNil(stage.photo("IMG_0002.CR2", of: id)?.override)
        XCTAssertEqual(model.undoName, "Manter 2 Fotos")
        step = await model.undoNow()
        XCTAssertEqual(step?.photoIDs.sorted(), ["IMG_0005.CR2", "IMG_0010.CR2"])
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0010.CR2", of: id), -1)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        await model.undoNow()
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), 1)
        XCTAssertEqual(model.session(id)?.summary.reviewed, 0)
        // Nada mais para desfazer: só um aviso sonoro.
        XCTAssertNil(model.undoName)
        let none = await model.undoNow()
        XCTAssertNil(none)
        XCTAssertEqual(stage.mac.beeps, 1)

        // Refazer.
        XCTAssertEqual(model.redoName, "Rejeitar Foto")
        await model.redoNow()
        await model.redoNow()
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        XCTAssertEqual(try stage.rating("IMG_0005.CR2", of: id), 1)
        model.setVerdict(nil, for: ["IMG_0001.CR2"], in: id)
        XCTAssertNil(model.redoName, "uma ação nova encerra o refazer")
        XCTAssertEqual(model.undoName, "Voltar à Decisão do App")
    }

    @MainActor
    func testMarkAllReviewed() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        await model.settleSidecars(id)
        let before = try stage.text("IMG_0002.CR2", of: id)
        model.markAllReviewed(id)
        XCTAssertEqual(model.session(id)?.summary.toReview, 0)
        XCTAssertEqual(model.undoName, "Marcar 19 como Revisadas")
        await model.learnReviews(of: id)
        XCTAssertEqual(model.profileStore.loadReviews(of: id, for: model.profiles[0].id)?.photos.count, 1, "só a que você decidiu ensina")
        XCTAssertEqual(try stage.text("IMG_0002.CR2", of: id), before)
        await model.undoNow()
        XCTAssertEqual(model.session(id)?.summary.toReview, 19)
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.override, .reject)
    }

    @MainActor
    func testAdjustingTheSelection() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        model.setVerdict(.keep, for: ["IMG_0005.CR2"], in: id)
        await model.settleSidecars(id)
        XCTAssertEqual(model.session(id)?.summary.rejected, 3)
        let session = try XCTUnwrap(model.session(id))

        // Vários cliques no mesmo painel são um passo só.
        let panel = UUID()
        var rules = model.cullingSettings(for: session)
        rules.blur = .flag
        model.applyCulling(rules, to: id, group: panel)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.summary.rejected, 0)
        rules.focusLevel = .off
        model.applyCulling(rules, to: id, group: panel)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.summary.rejected, 0)
        XCTAssertEqual(model.session(id)?.cullingOverride?.focusLevel, .off)
        XCTAssertEqual(try stage.rating("IMG_0010.CR2", of: id), 1)

        // Uma decisão no meio não se perde quando o ajuste volta.
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        XCTAssertEqual(model.undoName, "Rejeitar Foto")
        await model.undoNow()
        XCTAssertEqual(model.undoName, "Ajustar Seleção")
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertNil(model.session(id)?.cullingOverride)
        XCTAssertEqual(model.session(id)?.summary.rejected, 3)
        XCTAssertEqual(stage.photo("IMG_0005.CR2", of: id)?.override, .keep)
        XCTAssertEqual(try stage.rating("IMG_0010.CR2", of: id), -1)
        XCTAssertEqual(model.undoName, "Manter Foto")
        await model.redoNow()
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.cullingOverride?.focusLevel, .off)
        XCTAssertEqual(try stage.rating("IMG_0010.CR2", of: id), 1)
    }

    @MainActor
    func testAdjustingTheEdit() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        let original = try stage.text("IMG_0001.CR2", of: id)
        XCTAssertEqual(try Sidecar.parse(original).settings.values["Contrast2012"], "+40")
        var choice = model.editChoice(for: model.session(id)!)
        XCTAssertEqual(choice, EditChoice(profileID: model.profiles[0].id))
        choice.intensity = .natural
        model.applyEditing(choice, to: id)
        XCTAssertTrue(model.replanning.contains(id))
        try await stage.idle(id)
        XCTAssertFalse(model.replanning.contains(id))
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0001.CR2", of: id)).settings.values["Contrast2012"], "+20")
        XCTAssertEqual(model.undoName, "Ajustar Edição")
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertNil(model.session(id)?.intensity)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0001.CR2", of: id)).settings.values["Contrast2012"], "+40")

        // Desistir antes de terminar: volta às escolhas de antes, sem deixar passo.
        model.applyEditing(choice, to: id)
        let step = await model.undoNow()
        XCTAssertEqual(step?.event, id)
        XCTAssertNil(model.session(id)?.intensity)
        try await Task.sleep(for: .milliseconds(200))
        try await stage.idle(id)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0001.CR2", of: id)).settings.values["Contrast2012"], "+40")
        XCTAssertNil(model.undoName)
    }

    // MARK: - Com um ajuste ainda sendo calculado

    @MainActor
    private func natural(_ model: AppModel, _ id: UUID, replacingEdits: Bool = false) {
        var choice = model.editChoice(for: model.session(id)!)
        choice.intensity = .natural
        model.applyEditing(choice, to: id, replacingEdits: replacingEdits)
    }

    /// O ⌘Z desfaz o que você fez por último, e o menu diz o que é.
    @MainActor
    func testTheLastThingIsUndoneFirst() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        model.setVerdict(.keep, for: ["IMG_0002.CR2"], in: id)
        await model.undoNow()
        XCTAssertEqual(model.redoName, "Manter Foto")
        natural(model, id)
        XCTAssertNil(model.redoName, "uma ação nova encerra o que dava para refazer")
        XCTAssertEqual(model.undoName, "Ajustar Edição")
        XCTAssertEqual(model.nextUndoEvent, id)
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        XCTAssertEqual(model.undoName, "Rejeitar Foto")
        var step = await model.undoNow()
        XCTAssertEqual(step?.photoIDs, ["IMG_0001.CR2"])
        XCTAssertNil(stage.photo("IMG_0001.CR2", of: id)?.override)
        XCTAssertEqual(model.session(id)?.intensity, .natural, "o ajuste continua")
        XCTAssertEqual(model.undoName, "Ajustar Edição")
        step = await model.undoNow()
        XCTAssertEqual(step?.name, "Ajustar Edição")
        XCTAssertNil(model.session(id)?.intensity)
        XCTAssertNil(model.undoName)
        try await stage.idle(id)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0001.CR2", of: id)).settings.values["Contrast2012"], "+40")
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), 1)
    }

    /// Você aperta ⌘Z e, antes de ele acontecer, faz outra coisa: vale o que
    /// você fez por último, e nada sai da ordem.
    @MainActor
    func testDoingSomethingElseRightAfterUndoing() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model, first = EventChoices(model.session(id)!)
        natural(model, id)
        try await stage.idle(id)

        var step = try await stage.undo(id) { model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id) }
        XCTAssertNil(step)
        XCTAssertEqual(model.session(id)?.intensity, .natural)
        XCTAssertEqual(model.undoName, "Rejeitar Foto")
        await model.undoNow()
        XCTAssertEqual(model.undoName, "Ajustar Edição")

        // O mesmo com um ajuste, que ainda está sendo calculado.
        var rules = model.cullingSettings(for: model.session(id)!)
        rules.blur = .flag
        step = try await stage.undo(id) { model.applyCulling(rules, to: id) }
        XCTAssertNil(step)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.intensity, .natural)
        XCTAssertEqual(model.session(id)?.cullingOverride?.blur, .flag)
        XCTAssertEqual(model.session(id)?.summary.rejected, 0)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20"])

        await model.undoNow()
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertNil(model.undoName)
        XCTAssertEqual(EventChoices(model.session(id)!), first)
        XCTAssertEqual(model.session(id)?.summary.rejected, 4)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+40"])
    }

    /// ⌘Z enquanto o app termina sozinho o que ficou pela metade: ele recomeça,
    /// com as escolhas que voltaram.
    @MainActor
    func testUndoingWhileTheAppFinishesTheRest() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        natural(model, id)
        try await stage.idle(id)
        model.update(id) { $0.pending = PendingWork(selects: true, edits: true) }
        // A conta espera até o ⌘Z passar.
        let goOn = stage.hold(model.knowledgeLoads, model.profiles[0].id)
        let finish = Task { await model.finishPendingWork(of: id) }
        try await stage.wait { model.calculations[id]?.isResumed == true }
        let step = await model.undoNow()
        XCTAssertEqual(step?.name, "Ajustar Edição")
        goOn()
        await finish.value
        try await stage.idle(id)
        XCTAssertNil(model.session(id)?.pending)
        XCTAssertNil(model.session(id)?.intensity)
        XCTAssertEqual(Set(model.session(id)!.photos.map { $0.plan?.settings.values["Contrast2012"] }), ["+40"])
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+40"])
        XCTAssertNil(model.undoName)
    }

    /// Um evento em que esta foto tem outra versão da edição.
    @MainActor
    private func withVersion(_ stage: Stage, of name: String) async throws -> (id: UUID, version: EditAlternative) {
        let id = try await ready(stage), model = stage.model
        model.update(id) { event in
            event.editPhotos([name]) { $0.analysis?.sceneLabels = ["tripod", "camera"].map { SceneLabel(identifier: $0, confidence: 0.9) } }
        }
        model.reprocess(id)
        try await stage.idle(id)
        return (id, try XCTUnwrap(stage.photo(name, of: id)?.plan?.alternatives?.first))
    }

    /// Com um ajuste sendo calculado, você troca a versão de uma foto e volta
    /// atrás: a troca é desfeita na hora, e o ajuste continua.
    @MainActor
    func testUndoingAVersionDuringAnAdjustment() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let name = "IMG_0004.CR2", (id, version) = try await withVersion(stage, of: name), model = stage.model
        let plan = stage.photo(name, of: id)?.plan
        let goOn = stage.hold(model.knowledgeLoads, model.profiles[0].id)
        natural(model, id)
        model.useAlternative(version.id, for: name, in: id)
        let step = await model.undoNow()
        XCTAssertEqual(step?.name, "Trocar Versão")
        XCTAssertEqual(stage.photo(name, of: id)?.plan, plan)
        XCTAssertNil(stage.photo(name, of: id)?.preferredVersion)
        XCTAssertEqual(model.undoName, "Ajustar Edição")
        goOn()
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.intensity, .natural)
        XCTAssertNil(stage.photo(name, of: id)?.preferredVersion)
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.plan?.settings.values["Contrast2012"], "+20")
        XCTAssertEqual(model.undoName, "Ajustar Edição")
        await model.undoNow()
        XCTAssertEqual(stage.photo(name, of: id)?.plan, plan)
        XCTAssertEqual(model.undoName, "Refazer Evento")
    }

    /// Você troca a versão de uma foto enquanto o app termina um ajuste que
    /// tinha ficado pela metade: o ⌘Z volta a versão, na edição nova.
    @MainActor
    func testUndoingAVersionKeepsTheNewEdit() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let name = "IMG_0004.CR2", (id, version) = try await withVersion(stage, of: name), model = stage.model
        model.update(id) { event in
            event.intensity = .natural
            event.pending = PendingWork(edits: true)
        }
        let goOn = stage.hold(model.knowledgeLoads, model.profiles[0].id)
        let finish = Task { await model.finishPendingWork(of: id) }
        try await stage.wait { model.calculations[id]?.isResumed == true }
        model.useAlternative(version.id, for: name, in: id)
        goOn()
        await finish.value
        try await stage.idle(id)
        XCTAssertEqual(stage.photo(name, of: id)?.preferredVersion, version.reason)
        XCTAssertEqual(stage.photo(name, of: id)?.plan?.activeAlternative, version.reason)
        let step = await model.undoNow()
        XCTAssertEqual(step?.photoIDs, [name])
        try await stage.idle(id)
        XCTAssertNil(stage.photo(name, of: id)?.preferredVersion)
        let plan = try XCTUnwrap(stage.photo(name, of: id)?.plan)
        XCTAssertEqual(try Sidecar.parse(stage.text(name, of: id)).settings.values["Contrast2012"], plan.settings.values["Contrast2012"])
        await model.redoNow()
        XCTAssertEqual(stage.photo(name, of: id)?.plan?.activeAlternative, version.reason)
        // É a mesma edição que o app faz com os ajustes de agora.
        await model.undoNow()
        model.reprocess(id)
        try await stage.idle(id)
        XCTAssertEqual(stage.photo(name, of: id)?.plan, plan)
    }

    /// Trocar a versão de uma foto no meio do cálculo é um passo só dela.
    @MainActor
    func testChangingAVersionDuringAnAdjustment() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let name = "IMG_0004.CR2", (id, version) = try await withVersion(stage, of: name), model = stage.model
        let before = EventChoices(model.session(id)!), plan = stage.photo(name, of: id)?.plan
        natural(model, id)
        model.useAlternative(version.id, for: name, in: id)
        try await stage.idle(id)
        XCTAssertEqual(stage.photo(name, of: id)?.preferredVersion, version.reason)
        await model.undoNow()
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(EventChoices(model.session(id)!), before)
        XCTAssertEqual(stage.photo(name, of: id)?.plan, plan)
        XCTAssertEqual(model.undoName, "Refazer Evento")
        await model.redoNow()
        await model.redoNow()
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.intensity, .natural)
        XCTAssertEqual(stage.photo(name, of: id)?.preferredVersion, version.reason)
    }

    /// Tirar o evento da lista espera o ajuste: ele volta (e está no disco) com a edição nova.
    @MainActor
    func testRemovingAnEventDuringAnAdjustment() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model, sidecar = stage.sidecar("IMG_0001.CR2", of: id)
        model.update(id) { $0.learningScope = .profile }
        natural(model, id)
        model.forgetSession(id)
        try await stage.wait { model.session(id) == nil && model.undoName?.hasPrefix("Remover") == true }
        XCTAssertEqual(try Sidecar.parse(String(contentsOf: sidecar, encoding: .utf8)).settings.values["Contrast2012"], "+20")
        await model.undoNow()
        await model.loadPhotos(of: id)
        XCTAssertEqual(model.session(id)?.intensity, .natural)
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.plan?.settings.values["Contrast2012"], "+20")
        XCTAssertNil(model.session(id)?.pending)
    }

    /// ⌘Z com as editadas no Lightroom ainda sendo trocadas: todas ficam como
    /// você deixou, e refazer troca todas.
    @MainActor
    func testUndoingInTheMiddleOfReplacing() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage, photos: 30), model = stage.model
        let names = model.session(id)!.photos.map(\.id), edited = names.enumerated().filter { $0.offset % 3 != 0 }.map(\.element)
        for name in edited { try stage.editInLightroom(name, of: id, ["Exposure2012": "+1.35"], rating: try stage.rating(name, of: id)) }
        await model.checkLightroom(id)
        XCTAssertEqual(model.editedCount(id), 20)
        func texts() throws -> [String] { try edited.map { try stage.text($0, of: id) } }
        let mine = try texts()

        // A gravação para na 12ª foto até o ⌘Z chegar.
        let first = DispatchSemaphore(value: 0), reached = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        first.signal()
        model.sidecarHolds[id] = 1
        natural(model, id, replacingEdits: true)
        try await stage.wait { model.pendingSidecars[id] != nil && model.sidecarTimers[id] == nil }
        model.pendingSidecars[id]?.progress = { done in
            guard done == 12, first.wait(timeout: .now()) == .success else { return }
            reached.signal()
            goOn.wait()
        }
        model.sidecarHolds[id] = nil
        model.writeWaitingSidecars(id)
        try await stage.wait { reached.wait(timeout: .now()) == .success }
        XCTAssertNotEqual(try texts(), mine)
        let undo = Task { await model.undoNow() }
        try await stage.wait { model.sidecarsInFlight[id]?.isStopped == true }
        goOn.signal()
        let step = await undo.value
        XCTAssertEqual(step?.name, "Ajustar Edição")
        try await stage.idle(id)
        XCTAssertEqual(try texts(), mine)
        XCTAssertEqual(try Sidecar.parse(stage.text(names[0], of: id)).settings.values["Contrast2012"], "+40")
        try await stage.wait { model.lightroomChecks.isEmpty }
        XCTAssertEqual(model.editedCount(id), 20)

        await model.redoNow()
        try await stage.idle(id)
        XCTAssertEqual(stage.values("Contrast2012", of: id), ["+20"])
        XCTAssertFalse(stage.values("Exposure2012", of: id).contains("+1.35"))
        try await stage.wait { model.lightroomChecks.isEmpty }
        XCTAssertEqual(model.editedCount(id), 0)
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(try texts(), mine)
    }

    /// Num evento de uma versão antiga, as regras de hoje escolheriam outras
    /// fotos: mudar só a edição não pode trocar a seleção nem as estrelas.
    @MainActor
    func testAdjustingTheEditNeverRedoesTheSelection() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        model.update(id) { event in
            for index in event.photos.indices {
                let isHighlight = event.photos[index].id == "IMG_0002.CR2"
                event.photos[index].decision?.isHighlight = isHighlight
            }
            guard let kept = event.photos.firstIndex(where: { $0.id == "IMG_0003.CR2" }) else { return }
            event.photos[kept].decision = CullDecision(verdict: .reject, rejectReasons: [.duplicate])
        }
        func decisions() -> [CullDecision?] { model.session(id)?.photos.map(\.decision) ?? [] }
        let old = decisions()
        var choice = model.editChoice(for: model.session(id)!)
        choice.intensity = .natural
        model.applyEditing(choice, to: id)
        try await stage.idle(id)
        XCTAssertEqual(decisions(), old)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), 2)
        XCTAssertEqual(try stage.rating("IMG_0003.CR2", of: id), -1)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0002.CR2", of: id)).settings.values["Contrast2012"], "+20")

        // Refazer o evento, sim, escolhe de novo.
        model.reprocess(id)
        try await stage.idle(id)
        XCTAssertNotEqual(decisions(), old)
        XCTAssertEqual(try stage.rating("IMG_0003.CR2", of: id), 1)

        // As duas mudanças seguidas, em qualquer ordem e sem esperar: as duas valem.
        let rejected = model.session(id)!.summary.rejected
        var rules = model.cullingSettings(for: model.session(id)!)
        rules.enabled = false
        model.applyCulling(rules, to: id)
        choice.intensity = .full
        model.applyEditing(choice, to: id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.summary.rejected, 0)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0002.CR2", of: id)).settings.values["Contrast2012"], "+40")
        choice.intensity = .natural
        model.applyEditing(choice, to: id)
        rules.enabled = true
        model.applyCulling(rules, to: id)
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.summary.rejected, rejected)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0002.CR2", of: id)).settings.values["Contrast2012"], "+20")
    }

    @MainActor
    func testPhotosEditedInLightroomOnlyChangeIfYouAsk() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+1.10"], rating: 1)
        try stage.editInLightroom("IMG_0002.CR2", of: id, ["Contrast2012": "-15"], rating: 4)
        await model.checkLightroom(id)
        XCTAssertEqual(model.editedCount(id), 2)
        let edited = try [stage.text("IMG_0001.CR2", of: id), stage.text("IMG_0002.CR2", of: id)]

        // Refazer sem pedir: as suas ficam, e o app avisa.
        var choice = model.editChoice(for: model.session(id)!)
        choice.intensity = .natural
        model.applyEditing(choice, to: id)
        try await stage.idle(id)
        XCTAssertEqual(try [stage.text("IMG_0001.CR2", of: id), stage.text("IMG_0002.CR2", of: id)], edited)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0003.CR2", of: id)).settings.values["Contrast2012"], "+20")

        // Pedindo: elas mudam, e o ⌘Z traz os seus arquivos de volta, iguais.
        choice.intensity = .full
        model.applyEditing(choice, to: id, replacingEdits: true)
        try await stage.idle(id)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0002.CR2", of: id)).settings.values["Contrast2012"], "+40")
        XCTAssertNotEqual(try Sidecar.parse(stage.text("IMG_0001.CR2", of: id)).settings.values["Exposure2012"], "+1.10")
        await model.checkLightroom(id)
        XCTAssertEqual(model.editedCount(id), 0)
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(try [stage.text("IMG_0001.CR2", of: id), stage.text("IMG_0002.CR2", of: id)], edited)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0003.CR2", of: id)).settings.values["Contrast2012"], "+20")
        await model.checkLightroom(id)
        XCTAssertEqual(model.editedCount(id), 2)
        // E dá para refazer e desfazer de novo.
        await model.redoNow()
        try await stage.idle(id)
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0002.CR2", of: id)).settings.values["Contrast2012"], "+40")
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(try [stage.text("IMG_0001.CR2", of: id), stage.text("IMG_0002.CR2", of: id)], edited)

        // Editou de novo no Lightroom depois da troca: o ⌘Z não passa por cima.
        await model.redoNow()
        try await stage.idle(id)
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+0.35"], rating: 1)
        let newer = try stage.text("IMG_0001.CR2", of: id)
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(try [stage.text("IMG_0001.CR2", of: id), stage.text("IMG_0002.CR2", of: id)], [newer, edited[1]])
        await model.checkLightroom(id)
        XCTAssertEqual(model.editedCount(id), 2)
    }

    @MainActor
    func testRedoingTellsWhatStayed() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+1.10"], rating: 1)
        model.reprocess(id)
        try await stage.idle(id)
        XCTAssertEqual(model.alert?.message, "1 foto com edição sua no Lightroom ficou como estava. O resto foi atualizado.")
    }

    @MainActor
    func testRemovedEventComesBack() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        // Já ensina o perfil: sai da lista sem perguntar nada.
        model.update(id) { $0.learningScope = .profile }
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        model.forgetSession(id)
        try await stage.wait { model.session(id) == nil && model.undoName?.hasPrefix("Remover") == true }
        XCTAssertEqual(model.undoName, "Remover “Culto” da Lista")
        XCTAssertEqual(model.selection, .home)
        let folder = stage.pictures.appendingPathComponent(try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: stage.pictures.path).first))
        XCTAssertEqual(try Sidecar.parse(String(contentsOf: folder.appendingPathComponent("IMG_0001.xmp"), encoding: .utf8)).rating, -1, "o que você decidiu há pouco foi gravado antes")
        XCTAssertEqual(model.profileStore.loadReviews(for: model.profiles[0].id).count, 1)

        await model.undoNow()
        XCTAssertEqual(model.session(id)?.eventName, "Culto")
        await model.loadPhotos(of: id)
        XCTAssertEqual(stage.photo("IMG_0001.CR2", of: id)?.override, .reject)
        // O passo de antes ainda funciona.
        await model.undoNow()
        XCTAssertNil(stage.photo("IMG_0001.CR2", of: id)?.override)
        await model.redoNow()
        await model.redoNow()
        XCTAssertNil(model.session(id))
        // Depois de reabrir o app, ele continua fora da lista, e a miniatura não é apagada antes da hora.
        model.flushPendingWrites()
        let again = await stage.open()
        XCTAssertTrue(again.sessions.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: again.place.thumbnails(for: id).path))
    }

    @MainActor
    func testDeletedProfileComesBack() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        let profile = model.profiles[0]
        let other = model.addProfile(copying: profile)
        XCTAssertEqual(other.name, "Cultos e eventos (cópia)")
        try await stage.wait { model.presets[other.id]?.isEmpty == false }
        model.deleteProfile(profile.id)
        try await stage.wait { model.profiles.count == 1 }
        XCTAssertNil(model.presets[profile.id])
        // O evento continua funcionando com a cópia que guardou.
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), -1)
        model.reprocess(id)
        XCTAssertEqual(model.alert?.title, "O perfil deste evento foi apagado")
        model.alert = nil
        await model.undoNow()
        await model.undoNow()
        XCTAssertEqual(model.profiles.map(\.id), [profile.id, other.id])
        XCTAssertEqual(model.presets[profile.id]?.count, 2)
        // O último perfil nunca sai.
        model.deleteProfile(profile.id)
        try await stage.wait { model.profiles.count == 1 }
        model.deleteProfile(other.id)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.profiles.count, 1)
    }

    @MainActor
    func testChangingTheProfileOfAnEvent() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await ready(stage), model = stage.model
        let first = model.profiles[0]
        var second = model.addProfile(copying: first)
        second.name = "Casamentos"
        second.culling.blur = .ignore
        second.output.keptRating = 3
        model.save(second)
        try await stage.wait { model.presets[second.id]?.isEmpty == false }
        model.setVerdict(.reject, for: ["IMG_0001.CR2"], in: id)
        await model.learnReviews(of: id)
        XCTAssertNotNil(model.profileStore.loadReviews(of: id, for: first.id))
        var choice = model.editChoice(for: model.session(id)!)
        choice.profileID = second.id
        model.applyEditing(choice, to: id)
        try await stage.idle(id)
        // A seleção e as estrelas do evento continuam as mesmas.
        XCTAssertEqual(model.session(id)?.summary.rejected, 5)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), 1)
        try await stage.wait { model.profileStore.loadReviews(of: id, for: second.id) != nil }
        XCTAssertNil(model.profileStore.loadReviews(of: id, for: first.id))
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.profileID, first.id)
        try await stage.wait { model.profileStore.loadReviews(of: id, for: first.id) != nil }
    }
}
