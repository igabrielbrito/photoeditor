import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Vários fotógrafos no mesmo evento: relógios, nomes, destaques e relatório.
final class CamerasTests: XCTestCase {
    private static let first = "model:Canon EOS 5D Mark III", second = "serial:0123456"

    @MainActor
    private func twoCameras(_ stage: Stage, photos: Int = 20) async throws -> UUID {
        try stage.shoot(photos)
        try stage.shoot(photos, folder: "101CANON", camera: FakeAnalyzer.secondCamera)
        await stage.open()
        try stage.addPresets()
        return try await stage.importEvent()
    }

    @MainActor
    func testTheClocksPutThePhotosInOrder() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await twoCameras(stage), model = stage.model
        XCTAssertEqual(Set(model.session(id)!.summary.cameras.map(\.id)), [Self.first, Self.second])
        let raw = model.session(id)!.photos.map(\.id), files = stage.sidecars(of: id), verdicts = Dictionary(uniqueKeysWithValues: model.session(id)!.photos.map { ($0.id, $0.verdict) })
        XCTAssertEqual(raw.firstIndex(of: "SIX_0001.CR2")!, 10, "90 segundos depois: fora de lugar")
        model.setClocks([Self.second: -90, Self.first: 0], in: id)
        XCTAssertEqual(model.session(id)?.clocks, [Self.second: -90])
        let fixed = model.session(id)!.photos
        XCTAssertEqual(Set(fixed.prefix(2).map(\.id)), ["IMG_0001.CR2", "SIX_0001.CR2"])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: fixed.map { ($0.id, $0.verdict) }), verdicts, "a seleção não muda")
        XCTAssertEqual(model.undoName, "Acertar Relógios")
        XCTAssertEqual(model.session(id)?.acceptsClocks, true)
        // Os mesmos valores não são um passo novo.
        model.setClocks([Self.second: -90], in: id)
        await model.undoNow()
        XCTAssertEqual(model.session(id)?.clocks, [:])
        XCTAssertEqual(model.session(id)?.photos.map(\.id), raw)
        XCTAssertNil(model.undoName)
        await model.redoNow()
        XCTAssertEqual(model.session(id)?.photos.map(\.id), fixed.map(\.id))
        await model.settleSidecars(id)
        XCTAssertEqual(stage.sidecars(of: id), files, "os XMP não mudam")

        let again = try await stage.closeNow()
        await again.loadPhotos(of: id)
        XCTAssertEqual(again.session(id)?.photos.map(\.id), fixed.map(\.id))
    }

    @MainActor
    func testSuggestingTheClockFromThePhotos() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await twoCameras(stage), model = stage.model
        // Cada instante tem a sua imagem, e as duas câmeras viram os mesmos.
        var random = SystemRandomNumberGenerator()
        let looks = (0..<90).map { _ in (0..<48).map { _ in Float.random(in: -1...1, using: &random) } }
        model.update(id) { event in
            event.photos = (0..<180).map { index in
                let isSecond = index >= 90, moment = index % 90
                var analysis = FakeAnalyzer.analysis(String(format: isSecond ? "SIX_%04d.CR2" : "IMG_%04d.CR2", moment + 1))
                analysis.captureDate = Date(timeIntervalSinceReferenceDate: 820_000_000 + Double(moment * moment) * 1.7 + (isSecond ? 125 : 0))
                analysis.featurePrint = looks[moment]
                return SessionPhoto(id: analysis.id, analysis: analysis, decision: CullDecision(verdict: .keep))
            }
            // A de referência já tem um acerto: a sugestão continua em relação à hora gravada nela.
            event.setClocks([Self.first: 10])
        }
        let found = await model.suggestClock(for: Self.second, reference: Self.first, in: id)
        let suggestion = try XCTUnwrap(found)
        XCTAssertEqual(suggestion.offset, -125)
        XCTAssertTrue(suggestion.pairs.allSatisfy { $0.reference.hasPrefix("IMG") && $0.other.hasPrefix("SIX") })
        let none = await model.suggestClock(for: "serial:outra", reference: Self.first, in: id)
        XCTAssertNil(none)
    }

    @MainActor
    func testNamesOfThePhotographers() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await twoCameras(stage), model = stage.model
        let camera = CameraIdentity(model: "Canon EOS 6D", serial: "0123456")
        func name(_ id: UUID) -> String { model.photographer(camera, in: model.session(id)!) }
        XCTAssertEqual(name(id), "6D")
        model.setPhotographer("  Ana ", for: camera, in: id)
        XCTAssertEqual(name(id), "Ana")
        // No evento seguinte a mesma câmera já vem com o nome.
        try stage.shoot(5, from: 201, folder: "102CANON", camera: FakeAnalyzer.secondCamera)
        let next = try await stage.importEvent("Outro")
        XCTAssertEqual(name(next), "Ana")
        // Lá ela estava com outra pessoa: o evento de antes não muda.
        model.setPhotographer("Bia", for: camera, in: next)
        XCTAssertEqual(name(next), "Bia")
        XCTAssertEqual(name(id), "Ana")
        model.setPhotographer("", for: camera, in: next)
        XCTAssertEqual(name(next), "6D")
        XCTAssertEqual(name(id), "Ana")
        // Não é um passo do ⌘Z (o próprio campo de texto desfaz).
        XCTAssertNil(model.undoName)
    }

    @MainActor
    func testNamesOfTheCameras() {
        let first = CameraIdentity(model: "Canon EOS 6D", serial: "111222"), second = CameraIdentity(model: "Canon EOS 6D", serial: "333444")
        XCTAssertEqual(AppModel.cameraName(first, among: [first]), "6D")
        XCTAssertEqual(AppModel.cameraName(first, among: [first, second]), "6D (…1222)")
        XCTAssertEqual(AppModel.cameraName(CameraIdentity(model: "Canon EOS 6D", serial: "1", owner: "Ana"), among: [first]), "Ana")
        XCTAssertEqual(AppModel.cameraName(CameraIdentity(model: nil, serial: nil), among: []), "Câmera sem nome")
    }

    @MainActor
    func testPicksBecomeHighlights() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await twoCameras(stage), model = stage.model
        let kept = model.session(id)!.photos.filter { $0.verdict == .keep }.map(\.id)
        XCTAssertEqual(AppModel.suggestedPicks(kept: kept.count), 12)
        XCTAssertEqual(AppModel.suggestedPicks(kept: 5), 5)
        XCTAssertEqual(AppModel.suggestedPicks(kept: 1000), 30)
        XCTAssertEqual(AppModel.suggestedPicks(kept: 9000), 60)
        let picks = await model.choosePicks(6, in: id)
        XCTAssertEqual(picks.ids.count, 6)
        let files = stage.contents(of: id), before = model.session(id)!.photos.filter(\.isHighlight).map(\.id)

        model.setHighlights(picks.ids, in: id)
        await model.settleSidecars(id)
        XCTAssertEqual(Set(model.session(id)!.photos.filter(\.isHighlight).map(\.id)), Set(picks.ids))
        XCTAssertEqual(model.session(id)?.summary.highlights, 6)
        XCTAssertEqual(try kept.map { try stage.rating($0, of: id) }, kept.map { picks.ids.contains($0) ? 2 : 1 })
        XCTAssertEqual(model.session(id)?.summary.reviewed, 0, "marcar destaque não é revisar")

        // Refazer a seleção não tira os destaques que você marcou.
        model.reprocess(id)
        try await stage.idle(id)
        XCTAssertEqual(Set(model.session(id)!.photos.filter(\.isHighlight).map(\.id)), Set(picks.ids))
        XCTAssertEqual(model.undoName, "Marcar Destaques", "nada mudou: não há o que desfazer")
        await model.undoNow()
        await model.settleSidecars(id)
        XCTAssertEqual(model.session(id)!.photos.filter(\.isHighlight).map(\.id), before)
        XCTAssertEqual(stage.contents(of: id), files)
    }

    /// Marcar um destaque é manter a foto: um ajuste da seleção não a rejeita depois.
    @MainActor
    func testTheSelectionNeverRejectsYourHighlight() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(12)
        await stage.open()
        let id = try await stage.importEvent { $0.culling.enabled = false }, model = stage.model
        // Fora de foco: com a seleção ligada, o app rejeita as duas.
        let mine = "IMG_0005.CR2", other = "IMG_0010.CR2"
        model.setHighlight(true, for: [mine], in: id)
        var rules = model.cullingSettings(for: model.session(id)!)
        (rules.enabled, rules.blur, rules.focusLevel) = (true, .reject, .normal)
        model.applyCulling(rules, to: id)
        try await stage.idle(id)
        XCTAssertEqual(stage.photo(other, of: id)?.verdict, .reject)
        XCTAssertEqual(stage.photo(mine, of: id)?.decision?.verdict, .reject, "o app rejeitaria")
        XCTAssertEqual(stage.photo(mine, of: id)?.verdict, .keep)
        XCTAssertEqual(stage.photo(mine, of: id)?.isHighlight, true)
        XCTAssertEqual([try stage.rating(mine, of: id), try stage.rating(other, of: id)], [2, -1])
        XCTAssertNil(stage.photo(mine, of: id)?.override, "marcar destaque não é revisar")

        // Tirar o destaque devolve a escolha para o app, e o ⌘Z traz tudo de volta.
        model.setVerdict(.keep, for: [mine], in: id)
        model.setVerdict(nil, for: [mine], in: id)
        XCTAssertEqual(stage.photo(mine, of: id)?.verdict, .reject)
        await model.undoNow()
        await model.undoNow()
        try await stage.idle(id)
        XCTAssertEqual(stage.photo(mine, of: id)?.isHighlight, true)
        XCTAssertEqual(try stage.rating(mine, of: id), 2)
    }

    @MainActor
    func testHighlightsOfPhotosYouEdited() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await twoCameras(stage), model = stage.model
        // Uma editada no Lightroom, e outra com as estrelas que você deu lá.
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+1.20"], rating: 1)
        try stage.editInLightroom("IMG_0002.CR2", of: id, ["Exposure2012": "+0.80"], rating: 4)
        await model.checkLightroom(id)
        model.setHighlights(["IMG_0001.CR2", "IMG_0002.CR2"], in: id)
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), 2)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), 4, "as suas estrelas ficam")
        XCTAssertEqual(try Sidecar.parse(stage.text("IMG_0001.CR2", of: id)).settings.values["Exposure2012"], "+1.20")
        model.setHighlight(false, for: ["IMG_0001.CR2", "IMG_0002.CR2"], in: id)
        XCTAssertEqual(model.undoName, "Tirar Destaque")
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: id), 1)
        XCTAssertEqual(try stage.rating("IMG_0002.CR2", of: id), 4)
    }

    @MainActor
    func testTheReport() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await twoCameras(stage), model = stage.model
        model.setVerdict(.reject, for: (1...15).map { String(format: "SIX_%04d.CR2", $0) }, in: id)
        try stage.editInLightroom("IMG_0001.CR2", of: id, ["Exposure2012": "+1.20"], rating: 1)
        await model.checkLightroom(id)
        let made = await model.report(of: id)
        let report = try XCTUnwrap(made)
        XCTAssertEqual(report.photographers.map(\.camera.primaryKey), [Self.first, Self.second])
        XCTAssertEqual(report.photographers.map(\.photos), [20, 20])
        XCTAssertEqual(report.photographers.first?.edited, 1)
        XCTAssertLessThan(report.photographers[1].usage, report.photographers[0].usage)

        model.setPhotographer("Ana", for: CameraIdentity(model: "Canon EOS 6D", serial: "0123456"), in: id)
        let totals = model.photographerTotals
        XCTAssertEqual(totals.map(\.name), ["5D Mark III", "Ana"])
        XCTAssertEqual(totals.map(\.photos), [20, 20])
        XCTAssertTrue(model.eventsWithoutCameraResults.isEmpty)
    }

    @MainActor
    func testOldEventsAreCountedLater() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let id = try await twoCameras(stage), model = try await stage.closeNow()
        try await stage.wait { model.session(id)?.isLoaded == false }
        // Como a 0.11 salvava: sem as contagens de cada câmera.
        model.update(id) { event in for index in event.summary.cameras.indices { event.summary.cameras[index].kept = nil } }
        XCTAssertEqual(model.eventsWithoutCameraResults, [id])
        XCTAssertEqual(model.photographerTotals, [])
        await model.countCameraResults()
        XCTAssertEqual(model.eventsWithoutCameraResults, [])
        XCTAssertEqual(model.photographerTotals.map(\.photos), [20, 20])
    }

    @MainActor
    func testPreferencesOfTheNewVersion() {
        let suite = "pe-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.gestureSensitivity, .balanced)
        XCTAssertTrue(preferences.decidesWithPointer)
        XCTAssertTrue(preferences.showsTimeline)
        XCTAssertEqual(preferences.photographers, [:])
        preferences.gestureSensitivity = .firm
        preferences.decidesWithPointer = false
        preferences.showsTimeline = false
        preferences.photographers = ["serial:1": "Ana"]
        preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.gestureSensitivity, .firm)
        XCTAssertFalse(preferences.decidesWithPointer)
        XCTAssertFalse(preferences.showsTimeline)
        XCTAssertEqual(preferences.photographers, ["serial:1": "Ana"])
    }
}
