import Foundation
import PhotoEditorTestSupport
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Escolher primeiro, editar depois.
final class ChooseFirstTests: XCTestCase {
    @MainActor
    private func chosen(_ stage: Stage, photos: Int = 100) async throws -> UUID {
        await stage.open()
        try stage.shoot(photos)
        try stage.addPresets()
        return try await stage.importEvent("Culto") {
            $0.choosesFirst = true
            $0.previewSize = .compact
        }
    }

    @MainActor
    private func kept(_ stage: Stage, _ id: UUID) -> Set<String> { Set(stage.model.session(id)!.photos.filter { $0.verdict == .keep }.map(\.id)) }

    @MainActor
    func testNothingIsEditedBeforeYouAsk() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let card = try { try stage.shoot(1); return stage.cardFiles() }()
        XCTAssertEqual(card.count, 1)
        let id = try await chosen(stage), model = stage.model, session = model.session(id)!
        XCTAssertEqual(stage.sidecars(of: id), [:], "nenhum XMP antes de editar")
        XCTAssertTrue(session.photos.allSatisfy { $0.plan == nil && $0.isDecided })
        XCTAssertEqual(stage.lab.analyzer.measured, [], "a luz fica para depois")
        XCTAssertGreaterThan(session.toEdit, 0)
        XCTAssertLessThan(session.toEdit, 60)
        XCTAssertEqual(session.nextStep, .edit(session.toEdit))
        XCTAssertTrue(session.isChoosing)
        XCTAssertEqual(stage.cardFiles().count, 100, "o cartão fica como estava")
    }

    @MainActor
    func testEditsOnlyTheChosenOnes() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage), model = stage.model
        let outside = model.session(id)!.photos.first { $0.decision?.rejectReasons == [.notChosen] }!.id
        let removed = model.session(id)!.photos.first { $0.verdict == .keep }!.id
        model.choose(true, [outside], in: id)
        model.choose(false, [removed], in: id)
        let wanted = kept(stage, id)
        XCTAssertTrue(wanted.contains(outside))
        XCTAssertFalse(wanted.contains(removed))
        await model.editChosenNow(id)
        try await stage.idle(id)

        let session = model.session(id)!
        XCTAssertEqual(session.status, .ready)
        XCTAssertNil(session.editsChosen)
        XCTAssertEqual(Set(session.photos.filter { $0.plan != nil }.map(\.id)), wanted)
        XCTAssertEqual(Set(stage.lab.analyzer.measured), wanted)
        XCTAssertEqual(Set(stage.sidecars(of: id).keys.map { $0.replacingOccurrences(of: ".xmp", with: ".CR2") }), wanted)
        XCTAssertEqual(kept(stage, id), wanted, "editar não muda a seleção")
        XCTAssertEqual(session.toEdit, 0)
        XCTAssertEqual(session.nextStep, .lightroom)
        XCTAssertTrue(session.photos.allSatisfy { !($0.isReviewedByHand) }, "mudar a quantidade não ensina a rejeitar")
    }

    @MainActor
    func testAddingLaterEditsOnlyWhatIsMissing() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage), model = stage.model
        await model.editChosenNow(id)
        try await stage.idle(id)
        let before = stage.contents(of: id), first = Set(stage.lab.analyzer.measured)
        let more = model.session(id)!.photos.filter { $0.decision?.rejectReasons == [.notChosen] }.prefix(3).map(\.id)
        model.choose(true, more, in: id)
        try await stage.idle(id)
        XCTAssertEqual(stage.contents(of: id), before, "as novas esperam você clicar em Editar")
        XCTAssertEqual(model.session(id)?.nextStep, .edit(3))
        await model.editChosenNow(id)
        try await stage.idle(id)
        XCTAssertEqual(Set(stage.lab.analyzer.measured).subtracting(first), Set(more))
        let after = stage.contents(of: id)
        XCTAssertEqual(after.count, before.count + 3)
        for (name, text) in before { XCTAssertEqual(after[name], text, "\(name) não muda") }

        // Tirar uma já editada deixa o arquivo, marcada como rejeitada.
        model.choose(false, [more[0]], in: id)
        try await stage.idle(id)
        let sidecar = try Sidecar.parse(stage.sidecars(of: id)[more[0].replacingOccurrences(of: ".CR2", with: ".xmp")]!)
        XCTAssertEqual(sidecar.rating, -1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stage.folder(id).appendingPathComponent(more[0]).path))
    }

    @MainActor
    func testASecondCardKeepsWhatWasEdited() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage), model = stage.model
        await model.editChosenNow(id)
        try await stage.idle(id)
        let edited = kept(stage, id), before = stage.contents(of: id), old = Set(model.session(id)!.photos.map(\.id))
        try stage.shoot(50, from: 101)
        model.startImport(stage.order(appendTo: id))
        try await stage.idle(id)
        XCTAssertTrue(kept(stage, id).isSuperset(of: edited))
        XCTAssertEqual(stage.contents(of: id), before)
        XCTAssertGreaterThan(model.session(id)!.toEdit, 0)
        XCTAssertEqual(kept(stage, id).intersection(old), edited, "as antigas que ficaram de fora não voltam sozinhas")
        XCTAssertEqual(model.session(id)!.photos.count, 150)
    }

    @MainActor
    func testClosingInTheMiddleContinuesTheEditing() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage)
        var model = stage.model
        let wanted = kept(stage, id)
        model.update(id) { event in
            event.editsChosen = true
            event.isUnfinished = true
            event.status = .analyzing
        }
        model = try await stage.closeNow()
        XCTAssertEqual(model.session(id)?.canContinue, true)
        model.resume(id)
        try await stage.idle(id)
        await model.loadPhotos(of: id)
        XCTAssertEqual(Set(model.session(id)!.photos.filter { $0.plan != nil }.map(\.id)), wanted)
    }

    @MainActor
    func testTheKindChangesThePreview() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage), model = stage.model, small = kept(stage, id).count
        model.setKind(.special, size: nil, of: id)
        try await stage.idle(id)
        XCTAssertGreaterThan(kept(stage, id).count, small)
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(kept(stage, id).count, small)
        XCTAssertEqual(model.session(id)?.kind, .service)
    }

    @MainActor
    func testTheBoardShowsEveryChosenPhotoOnce() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage), session = stage.model.session(id)!
        let board = SelectionBoard(session), shown = board.sections.flatMap(\.chosen)
        XCTAssertEqual(Set(shown), kept(stage, id))
        XCTAssertEqual(shown.count, Set(shown).count)
        XCTAssertTrue(board.sections.allSatisfy { Set($0.chosen).isSubset(of: $0.all) })
        XCTAssertFalse(board.coverage.briefing.isEmpty)
    }

    // MARK: - Segurança

    /// Você editou no Lightroom, por sua conta, uma que tinha ficado de fora.
    @MainActor
    func testYourOwnEditIsNeverReplaced() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage), model = stage.model
        let outside = model.session(id)!.photos.first { $0.decision?.rejectReasons == [.notChosen] }!.id
        let yours = LightroomFile(DevelopSettings(values: ["Exposure2012": "+1.25", "ProcessVersion": "15.4"]), rating: 4).xml()
        try yours.write(to: stage.sidecar(outside, of: id), atomically: true, encoding: .utf8)
        await model.editChosenNow(id)
        try await stage.idle(id)
        XCTAssertEqual(try stage.text(outside, of: id), yours)
        // Mesmo depois de ela entrar na seleção.
        model.choose(true, [outside], in: id)
        await model.editChosenNow(id)
        try await stage.idle(id)
        XCTAssertEqual(try Sidecar.parse(stage.text(outside, of: id)).settings.values["Exposure2012"], "+1.25")
    }

    /// O app caiu depois de copiar e antes de anotar: a foto está na pasta e no
    /// registro, mas o evento não sabe dela. Importar de novo traz de volta.
    @MainActor
    func testAPhotoTheEventLostComesBack() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await chosen(stage, photos: 10), model = stage.model
        model.update(id) { event in
            event.photos.removeAll { $0.id == "IMG_0004.CR2" }
            event.unfinishedCards = [stage.card.path]
        }
        XCTAssertEqual(model.notices(for: model.session(id)!).first, .unfinishedCard)
        model.startImport(stage.order(appendTo: id))
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.photos.count, 10)
        XCTAssertNil(model.session(id)?.unfinishedCards)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stage.folder(id).path).filter { $0.hasSuffix(".CR2") }.count, 10, "sem cópia repetida")
    }

    /// Escolher, editar, mudar o tipo, mais cartões, Lightroom, ⌘Z e fechar o
    /// app, em qualquer ordem: nenhuma foto some, só as editadas têm XMP, e o
    /// que você editou no Lightroom continua lá.
    @MainActor
    func testAnyOrderIsSafe() async throws {
        for seed in 1...6 {
            let stage = try Stage()
            defer { stage.close() }
            var dice = Dice(seed), next = 41, steps: [String] = [], yours: [String: String] = [:]
            await stage.open()
            try stage.shoot(40)
            try stage.addPresets()
            let id = try await stage.importEvent("Culto") {
                $0.choosesFirst = true
                $0.previewSize = .compact
            }
            for _ in 0..<22 {
                let model = stage.model
                await model.loadPhotos(of: id)
                let photos = model.session(id)!.photos
                switch dice.pick(Array(0..<9)) {
                case 0, 1:
                    let some = (0..<3).map { _ in dice.pick(photos).id }
                    steps.append("pôr \(some)")
                    model.choose(true, some, in: id)
                case 2:
                    let one = dice.pick(photos).id
                    steps.append("tirar \(one)")
                    model.choose(false, [one], in: id)
                case 3, 4:
                    steps.append("editar")
                    await model.editChosenNow(id)
                case 5:
                    let kind = dice.pick(EventKind.allCases)
                    steps.append("tipo \(kind)")
                    model.setKind(kind, size: nil, of: id)
                case 6:
                    steps.append("desfazer")
                    await model.undoNow()
                case 7:
                    steps.append("fechar")
                    try await stage.closeNow()
                    // O app diz que ficou cartão para trás, e importar de novo completa.
                    if stage.model.session(id)?.unfinishedCards != nil {
                        XCTAssertTrue(stage.model.notices(for: stage.model.session(id)!).contains(.unfinishedCard))
                        steps.append("importar de novo")
                        stage.model.startImport(stage.order(appendTo: id))
                    } else if stage.model.session(id)?.canContinue == true {
                        stage.model.resume(id)
                    }
                default:
                    try await stage.idle(id)
                    if let photo = model.session(id)!.photos.first(where: { $0.plan != nil && $0.verdict == .keep && yours[$0.id] == nil }), next > 60 {
                        steps.append("Lightroom \(photo.id)")
                        try stage.editInLightroom(photo.id, of: id, ["Exposure2012": "+0.77"], rating: 1)
                        yours[photo.id] = "+0.77"
                    } else {
                        steps.append("outro cartão")
                        try stage.shoot(10, from: next)
                        next += 10
                        model.startImport(stage.order(appendTo: id))
                    }
                }
                if dice.pick([true, false]) { try await stage.idle(id) }
            }
            try await stage.idle(id)
            let model = stage.model
            await model.loadPhotos(of: id)
            await model.settleSidecars(id)
            XCTAssertNil(model.session(id)!.unfinishedCards)
            let session = model.session(id)!, sidecars = stage.sidecars(of: id), story = "semente \(seed): \(steps.joined(separator: ", "))"
            XCTAssertEqual(session.photos.count, next - 1, story)
            XCTAssertEqual(stage.cardFiles().count, next - 1, story)
            for photo in session.photos {
                let name = photo.id, file = stage.folder(id).appendingPathComponent(name)
                XCTAssertEqual(try? Data(contentsOf: file), try? Data(contentsOf: stage.card.appendingPathComponent("100CANON/\(name)")), "\(name): \(story)")
                let sidecar = sidecars[name.replacingOccurrences(of: ".CR2", with: ".xmp")]
                XCTAssertEqual(sidecar != nil, photo.plan != nil, "\(name), XMP: \(story)")
                guard let sidecar, let parsed = try? Sidecar.parse(sidecar) else { continue }
                if let value = yours[name] {
                    XCTAssertEqual(parsed.settings.values["Exposure2012"], value, "\(name), Lightroom: \(story)")
                }
                XCTAssertEqual(parsed.rating == -1, photo.verdict == .reject, "\(name), nota \(String(describing: parsed.rating)): \(story)")
            }
        }
    }

    // MARK: - Perfil novo a partir do evento

    @MainActor
    func testANewProfileTakesWhatYouTaughtInTheEvent() async throws {
        let stage = try Stage()
        defer { stage.close() }
        await stage.open()
        try stage.shoot(30)
        try stage.addPresets()
        let id = try await stage.importEvent("Noite Azul") { $0.allowMonochrome = false }
        let model = stage.model, old = model.profiles[0]
        for number in 1...4 { try stage.editInLightroom(String(format: "IMG_%04ld.CR2", number), of: id, ["Exposure2012": "+0.90"], rating: 1) }
        model.setVerdict(.reject, for: ["IMG_0010.CR2", "IMG_0011.CR2"], in: id)
        await model.createProfileNow(named: " Azul ", from: id)
        try await stage.idle(id)

        let new = try XCTUnwrap(model.profiles.first { $0.id != old.id })
        XCTAssertEqual(new.name, "Azul")
        XCTAssertEqual(model.session(id)?.profileID, new.id)
        XCTAssertFalse(new.editing.allowMonochrome)
        XCTAssertEqual(model.profileStore.loadExamples(for: new.id).filter { $0.sessionID == id && $0.teachesProfile }.count, 4)
        XCTAssertEqual(model.profileStore.loadExamples(for: old.id).count, 0, "o perfil de antes não aprende com este evento")
        XCTAssertEqual(model.profileStore.loadReviews(for: new.id).flatMap(\.photos).count, 2)
        XCTAssertEqual(model.profileStore.loadReviews(for: old.id).count, 0)
        XCTAssertEqual(model.presets[new.id]?.count, model.presets[old.id]?.count)
        XCTAssertEqual(model.profile(old.id)?.editing, old.editing)

        // Fotos novas do evento usam o perfil novo, e as suas edições continuam.
        let edited = stage.sidecars(of: id)["IMG_0001.xmp"]
        try stage.shoot(10, from: 31)
        model.startImport(stage.order(appendTo: id))
        try await stage.idle(id)
        XCTAssertEqual(model.session(id)?.profileID, new.id)
        XCTAssertEqual(stage.sidecars(of: id)["IMG_0001.xmp"], edited)
    }
}
