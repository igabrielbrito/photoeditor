import Foundation
import XCTest
import PhotoEditorTestSupport
@testable import PhotoEditorCore

/// A gravação dos XMP de um evento e a volta das notas do Lightroom.
final class SidecarBatchTests: XCTestCase {
    private var folder: URL!
    private var backups: URL { folder.appendingPathComponent("Backups") }
    private let settings = DevelopSettings(values: ["Exposure2012": "+0.35", "Contrast2012": "+15"])

    override func setUpWithError() throws { folder = try Fixtures.temporaryDirectory() }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func event(_ count: Int = 4) throws -> ImportSession {
        let photos = try (1...count).map { index -> SessionPhoto in
            let id = "IMG_\(index).CR2"
            try Data("raw \(index)".utf8).write(to: folder.appendingPathComponent(id))
            return SessionPhoto(id: id, analysis: Fixtures.photo(id), decision: CullDecision(verdict: .keep, score: 0.5), plan: EditPlan(presetID: "a", settings: settings, source: .preset))
        }
        return ImportSession(eventName: "Culto", folderPath: folder.path, profileID: UUID(), eventDate: Date(), photos: photos)
    }

    private let profile = Profile(name: "Teste")
    private func options(only: Set<String>? = nil, decided: Set<String> = [], replacing: Bool = false, backup: Bool = true) -> SidecarBatch.Options {
        .init(creatorTool: "Teste", only: only, decided: decided, replacingEdits: replacing, backupFolder: backup ? backups : nil)
    }

    private func url(_ id: String) -> URL { Sidecar.sidecarURL(for: folder.appendingPathComponent(id)) }
    private func text(_ id: String) throws -> String { try String(contentsOf: url(id), encoding: .utf8) }
    private func file(_ id: String) throws -> Sidecar { try Sidecar.parse(text(id)) }
    private func lightroom(_ id: String, _ values: [String: String] = [:], rating: Int? = 1) throws {
        var edited = settings
        for (key, value) in values { edited.values[key] = value }
        try LightroomFile(edited, rating: rating).xml().write(to: url(id), atomically: true, encoding: .utf8)
    }

    func testOnlyWhatChangedIsWritten() throws {
        var event = try event()
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options()).written, 4)
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options()).written, 0)
        event.editPhotos(["IMG_2.CR2"]) { $0.override = .reject }
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options(decided: ["IMG_2.CR2"])).written, 1)
        XCTAssertEqual(try file("IMG_2.CR2").rating, -1)
        XCTAssertEqual(try file("IMG_1.CR2").rating, 1)
        XCTAssertNil(try file("IMG_1.CR2").keywords.first)
    }

    func testAPhotoThatLeftTheFolderGetsNoXMP() throws {
        var event = try event()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("IMG_3.CR2"))
        let report = SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(report.written, 3)
        XCTAssertEqual(report.failed, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url("IMG_3.CR2").path))
    }

    func testTheRatingYouGaveInLightroomBecomesTheDecision() throws {
        var event = try event()
        SidecarBatch.write(&event, profile: profile, options: options())
        try lightroom("IMG_1.CR2", rating: -1)
        try lightroom("IMG_2.CR2", ["Exposure2012": "+1.20"], rating: -1)
        try lightroom("IMG_3.CR2", ["Exposure2012": "-0.40"], rating: 4)
        event.photos[0].reviewedInBulk = true

        let found = SidecarBatch.check(event)
        XCTAssertEqual(Set(found.keys), ["IMG_1.CR2", "IMG_2.CR2", "IMG_3.CR2"])
        XCTAssertEqual(found.filter { $0.value.isNewEdit(since: nil) }.map(\.key).sorted(), ["IMG_2.CR2", "IMG_3.CR2"])
        // O que você editou antes de o app ler para aprender já virou exemplo; o que veio depois, não.
        let edit = try XCTUnwrap(found["IMG_2.CR2"]), changed = try XCTUnwrap(edit.modifiedAt)
        XCTAssertFalse(edit.isNewEdit(since: changed.addingTimeInterval(1)))
        XCTAssertTrue(edit.isNewEdit(since: changed.addingTimeInterval(-1)))
        let decisions = event.merge(lightroom: found, output: profile.output)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: decisions.map { ($0.photoID, $0.verdict) }), ["IMG_1.CR2": .reject, "IMG_2.CR2": .reject, "IMG_3.CR2": .keep])
        XCTAssertNil(event.photos[0].reviewedInBulk, "esta você decidiu")
        XCTAssertEqual(event.photos[2].override, .keep, "4 estrelas suas: não vira rejeitada depois")
        // A mesma nota não vale duas vezes: se você mudar de ideia aqui, fica o que decidiu aqui.
        event.editPhotos(["IMG_2.CR2"]) { $0.override = .keep }
        XCTAssertTrue(event.merge(lightroom: SidecarBatch.check(event), output: profile.output).isEmpty)
        XCTAssertEqual(event.photos[1].verdict, .keep)
        // Gravar agora não desfaz nada seu.
        let before = try text("IMG_3.CR2")
        let report = SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(report.protected, 2)
        XCTAssertEqual(try text("IMG_3.CR2"), before)
        XCTAssertEqual(event.photos[1].verdict, .keep)
    }

    /// As estrelas que você deu no Lightroom nunca são trocadas pelas do app,
    /// por mais vezes que o evento seja refeito.
    func testYourStarsStayHoweverManyTimesTheEventIsRedone() throws {
        var event = try event(4)
        event.photos[1].decision = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        event.refreshSummary()
        SidecarBatch.write(&event, profile: profile, options: options())
        try lightroom("IMG_1.CR2", rating: 3)
        try lightroom("IMG_2.CR2", rating: 4)
        event.merge(lightroom: SidecarBatch.check(event), output: profile.output)
        XCTAssertEqual(event.photos[1].override, .keep, "você recuperou a foto lá")
        for round in 1...3 {
            for index in event.photos.indices {
                event.photos[index].plan?.settings.values["Contrast2012"] = "+\(round)"
                // O app muda de ideia sobre todas: destaque, depois rejeitada, depois mantida.
                event.photos[index].decision = CullDecision(verdict: round == 2 ? .reject : .keep, rejectReasons: round == 2 ? [.blurry] : [], isHighlight: round == 1)
            }
            SidecarBatch.write(&event, profile: profile, options: options())
            event.merge(lightroom: SidecarBatch.check(event), output: profile.output)
            XCTAssertEqual(try file("IMG_1.CR2").rating, 3, "vez \(round)")
            XCTAssertEqual(try file("IMG_2.CR2").rating, 4, "vez \(round)")
            XCTAssertEqual(try file("IMG_3.CR2").rating, [2, -1, 1][round - 1], "vez \(round)")
            XCTAssertEqual(try file("IMG_1.CR2").settings.values["Contrast2012"], "+\(round)", "os ajustes continuam sendo atualizados")
        }
        // Decidir aqui vale mais.
        event.editPhotos(["IMG_2.CR2"]) { $0.override = .reject }
        SidecarBatch.write(&event, profile: profile, options: options(decided: ["IMG_2.CR2"]))
        XCTAssertEqual(try file("IMG_2.CR2").rating, -1)
    }

    /// O Lightroom troca a marca de rejeitada por "sem estrelas" sozinho: não é você.
    func testRejectedThatLightroomTurnedIntoZeroStillGetsAStar() throws {
        var event = try event(1)
        event.photos[0].decision = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        event.refreshSummary()
        SidecarBatch.write(&event, profile: profile, options: options())
        for rating in [0, nil] as [Int?] {
            try lightroom("IMG_1.CR2", rating: rating)
            XCTAssertTrue(event.merge(lightroom: SidecarBatch.check(event), output: profile.output).isEmpty)
        }
        let same = try text("IMG_1.CR2")
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options()).written, 0)
        XCTAssertEqual(try text("IMG_1.CR2"), same)
        event.photos[0].decision = CullDecision(verdict: .keep)
        event.refreshSummary()
        SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(try file("IMG_1.CR2").rating, 1)
    }

    /// Registros da 0.10 não diziam o que o app tinha pedido.
    func testStarsGivenBeforeTheUpdateAreRecognized() throws {
        var event = try event(4)
        var old = profile
        old.output = OutputSettings(keptRating: 2, highlightRating: 3)
        event.photos[2].decision = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        event.refreshSummary()
        SidecarBatch.write(&event, profile: old, options: options())
        try lightroom("IMG_1.CR2", rating: 5)
        // Como a 0.10 deixava: a nota do arquivo como se fosse do app.
        event.merge(lightroom: SidecarBatch.check(event), output: old.output)
        for index in event.photos.indices { event.photos[index].written?.appMarks = nil }
        // Uma rejeitada com 1 estrela é marca antiga do próprio app.
        event.photos[2].written?.rating = 1
        event.completeOldRecords(output: old.output)
        XCTAssertEqual(event.photos.map { $0.written?.appMarks?.rating }, [2, 2, 1, 2])
        for index in event.photos.indices { event.photos[index].plan?.settings.values["Contrast2012"] = "+1" }
        SidecarBatch.write(&event, profile: old, options: options())
        XCTAssertEqual(try file("IMG_1.CR2").rating, 5)
        XCTAssertEqual(try file("IMG_2.CR2").rating, 2)
    }

    func testACheckThatBecameOldIsIgnored() throws {
        var event = try event(1)
        SidecarBatch.write(&event, profile: profile, options: options())
        try lightroom("IMG_1.CR2", rating: -1)
        let found = SidecarBatch.check(event)
        // Enquanto isso, você manteve a foto aqui, e o app gravou.
        event.editPhotos(["IMG_1.CR2"]) { $0.override = .keep }
        SidecarBatch.write(&event, profile: profile, options: options(decided: ["IMG_1.CR2"]))
        XCTAssertEqual(try file("IMG_1.CR2").rating, 1)
        XCTAssertTrue(event.merge(lightroom: found, output: profile.output).isEmpty)
        XCTAssertEqual(event.photos[0].verdict, .keep)
    }

    func testDecidingAPhotoYouEditedChangesOnlyTheRating() throws {
        var event = try event(2)
        SidecarBatch.write(&event, profile: profile, options: options())
        try lightroom("IMG_1.CR2", ["Exposure2012": "+1.20"])
        event.editPhotos(["IMG_1.CR2"]) { $0.override = .reject }
        let report = SidecarBatch.write(&event, profile: profile, options: options(only: ["IMG_1.CR2"], decided: ["IMG_1.CR2"]))
        XCTAssertEqual(report.protected, 1)
        XCTAssertEqual(report.written, 1)
        let now = try file("IMG_1.CR2")
        XCTAssertEqual(now.rating, -1)
        XCTAssertEqual(now.settings.values["Exposure2012"], "+1.20")
        XCTAssertEqual(SidecarWriter.status(for: folder.appendingPathComponent("IMG_1.CR2"), reference: event.photos[0].sidecarReference).isExample, true)
    }

    /// Ao trocar de perfil, você pode mandar atualizar também as que editou no Lightroom.
    func testReplacingYourEditsCanBeUndone() throws {
        var event = try event(3)
        SidecarBatch.write(&event, profile: profile, options: options())
        try lightroom("IMG_1.CR2", ["Exposure2012": "+1.20"], rating: 3)
        let mine = try text("IMG_1.CR2")
        for index in event.photos.indices { event.photos[index].plan?.settings.values["Exposure2012"] = "+0.80" }

        // Sem pedir: a sua fica.
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options()).protected, 1)
        XCTAssertEqual(try text("IMG_1.CR2"), mine)
        // Sem onde guardar a cópia: também.
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options(replacing: true, backup: false)).protected, 1)
        XCTAssertEqual(try text("IMG_1.CR2"), mine)

        let report = SidecarBatch.write(&event, profile: profile, options: options(replacing: true))
        XCTAssertEqual(report.replaced, ["IMG_1.CR2"])
        XCTAssertEqual(report.protected, 0)
        XCTAssertEqual(try file("IMG_1.CR2").settings.values["Exposure2012"], "+0.80")
        XCTAssertEqual(try file("IMG_1.CR2").rating, 3, "a nota que você deu fica")

        XCTAssertEqual(SidecarBatch.restoreEdits(of: event.photos, in: folder, from: backups), ["IMG_1.CR2"])
        XCTAssertEqual(try text("IMG_1.CR2"), mine)
        XCTAssertFalse(SidecarWriter.status(for: folder.appendingPathComponent("IMG_1.CR2"), reference: event.photos[0].sidecarReference).isAppOwned)
    }

    /// Editou de novo depois da troca: desfazer não passa por cima da edição nova.
    func testUndoingKeepsWhatYouEditedAfterTheReplacement() throws {
        var event = try event(2)
        SidecarBatch.write(&event, profile: profile, options: options())
        try lightroom("IMG_1.CR2", ["Exposure2012": "+1.20"])
        try lightroom("IMG_2.CR2", ["Exposure2012": "+1.30"])
        let old = try text("IMG_2.CR2")
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options(replacing: true)).replaced, ["IMG_1.CR2", "IMG_2.CR2"])
        try lightroom("IMG_1.CR2", ["Exposure2012": "+0.60"])
        let new = try text("IMG_1.CR2")

        XCTAssertEqual(SidecarBatch.restoreEdits(of: event.photos, in: folder, from: backups), ["IMG_2.CR2"])
        XCTAssertEqual(try text("IMG_1.CR2"), new)
        XCTAssertEqual(try text("IMG_2.CR2"), old)
    }

    func testAFolderThatCannotBeWrittenIsReported() throws {
        var event = try event(2)
        event.folderPath = "/proc"
        event.photos[0].id = "version"
        event.photos[1].id = "uptime"
        let report = SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(report.failed, 2)
        XCTAssertNotNil(report.firstError)
        XCTAssertNil(event.photos[0].written)
    }

    func testTheOtherVersionGoesToACopy() throws {
        var event = try event(1)
        event.photos[0].plan?.alternatives = [EditAlternative(reason: .backstage, presetID: "pb", settings: DevelopSettings(values: ["ConvertToGrayscale": "True"]), confidence: 0.6)]
        var profile = profile
        profile.editing.alternativeOutput = .duplicate
        SidecarBatch.write(&event, profile: profile, options: options())
        let copy = try XCTUnwrap(event.photos[0].alternativeFile)
        XCTAssertEqual(try file(copy).settings.values["ConvertToGrayscale"], "True")
        XCTAssertNil(try file("IMG_1.CR2").settings.values["ConvertToGrayscale"])
        let reference = try XCTUnwrap(SidecarBatch.alternativeReference(event.photos[0]))
        XCTAssertEqual(SidecarWriter.status(for: folder.appendingPathComponent(copy), reference: reference), .unchanged)
    }

    /// Eventos até a 0.7 só guardavam o hash do XMP.
    func testOldEventsAreRecognizedBeforeTheEditChanges() throws {
        var event = try event(2)
        for index in event.photos.indices {
            let photo = event.photos[index]
            let data = Data(SidecarComposer.compose(decision: photo.decision, plan: photo.plan, output: OutputSettings(), creatorTool: "Antigo").xmlString().utf8)
            try data.write(to: url(photo.id))
            event.photos[index].writtenSidecarHash = ContentHash.hex(ContentHash.fnv1a64(data))
        }
        // Você deu 4 estrelas numa delas no Lightroom.
        try lightroom("IMG_2.CR2", rating: 4)
        EventProcessor.decide(&event, profile: profile, knowledge: ProfileKnowledge())
        XCTAssertNotEqual(event.photos[0].plan?.settings.values["Contrast2012"], "+15", "a edição mudou")
        XCTAssertTrue(event.photos.allSatisfy { $0.written != nil })
        let report = SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(report.protected, 0)
        XCTAssertEqual(try file("IMG_2.CR2").rating, 4)
    }

    // MARK: - Parar no meio

    /// A edição mudou no meio da gravação: ela para, e o que faltou continua na fila.
    func testStoppingInTheMiddle() throws {
        var event = try event(6)
        var checked = 0
        let report = SidecarBatch.write(&event, profile: profile, options: options(only: ["IMG_1.CR2", "IMG_2.CR2", "IMG_4.CR2", "IMG_5.CR2"]), shouldStop: {
            checked += 1
            return checked > 2
        })
        XCTAssertEqual(report.written, 2)
        XCTAssertEqual(report.left, ["IMG_4.CR2", "IMG_5.CR2"], "só as que estavam no pedido")
        XCTAssertEqual(event.photos.filter { $0.written != nil }.map(\.id), ["IMG_1.CR2", "IMG_2.CR2"])
        let rest = SidecarBatch.write(&event, profile: profile, options: options(only: report.left))
        XCTAssertNil(rest.left)
        let all = report.adding(rest)
        XCTAssertEqual(all.written, 4)
        XCTAssertNil(all.left)
    }

    /// Você mandou trocar algumas das editadas no Lightroom: as outras não mudam.
    func testOnlyThePhotosYouAskedForAreReplaced() throws {
        var event = try event(3)
        SidecarBatch.write(&event, profile: profile, options: options())
        for photo in event.photos { try lightroom(photo.id, ["Exposure2012": "+1.20"]) }
        let mine = try text("IMG_2.CR2")
        var options = options(replacing: true)
        options.replaceable = ["IMG_1.CR2", "IMG_3.CR2"]
        let report = SidecarBatch.write(&event, profile: profile, options: options)
        XCTAssertEqual(report.replaced, ["IMG_1.CR2", "IMG_3.CR2"])
        XCTAssertEqual(report.protected, 1)
        XCTAssertEqual(try text("IMG_2.CR2"), mine)
        XCTAssertEqual(try file("IMG_3.CR2").settings.values["Exposure2012"], "+0.35")
    }

    // MARK: - O app fechou no meio da gravação

    /// Os XMP foram gravados, mas o app fechou antes de guardar o registro deles.
    private func crash(_ event: ImportSession) -> ImportSession {
        var written = event
        SidecarBatch.write(&written, profile: profile, options: options())
        return event
    }

    private func adopt(_ event: inout ImportSession) -> Set<String> {
        let found = SidecarBatch.unrecorded(event, profile: profile, options: options())
        event.editPhotos(Set(found.keys)) { photo in
            if let record = found[photo.id] { photo.recordWritten(record) }
        }
        return Set(found.keys)
    }

    func testTheFirstWriteWasInterrupted() throws {
        var event = crash(try event(3))
        // Uma você já editou no Lightroom, e a outra só ganhou nota lá.
        try lightroom("IMG_1.CR2", ["Exposure2012": "+1.20"])
        try lightroom("IMG_3.CR2", rating: 4)
        XCTAssertEqual(adopt(&event), ["IMG_2.CR2", "IMG_3.CR2"])
        XCTAssertEqual(event.photos[1].writtenSidecarHash, ContentHash.hex(ContentHash.fnv1a64(try Data(contentsOf: url("IMG_2.CR2")))))
        let found = SidecarBatch.check(event)
        XCTAssertEqual(found.filter { !$0.value.status.isAppOwned }.map(\.key), ["IMG_1.CR2"], "a editada continua sua")
        let decisions = event.merge(lightroom: found, output: profile.output)
        XCTAssertEqual(decisions.map(\.photoID), ["IMG_3.CR2"], "a nota também")
        XCTAssertEqual(event.photos[2].override, .keep)
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options()).protected, 1)
        XCTAssertEqual(try file("IMG_3.CR2").rating, 4)
        XCTAssertEqual(adopt(&event), [], "não sobra nada")
    }

    /// A edição e as estrelas mudaram, e parte dos XMP já estava com as novas.
    func testALaterWriteWasInterrupted() throws {
        var event = try event(4)
        SidecarBatch.write(&event, profile: profile, options: options())
        let old = try text("IMG_4.CR2")
        for index in event.photos.indices { event.photos[index].plan?.settings.values["Contrast2012"] = "-10" }
        event.photos[0].decision = CullDecision(verdict: .reject, rejectReasons: [.blurry])
        event = crash(event)
        try old.write(to: url("IMG_4.CR2"), atomically: true, encoding: .utf8)
        // Esta você decidiu enquanto o app gravava: no arquivo ainda está a escolha dele.
        event.photos[1].override = .reject
        XCTAssertEqual(adopt(&event), ["IMG_1.CR2", "IMG_2.CR2", "IMG_3.CR2"], "a 4 já estava registrada")
        XCTAssertTrue(event.merge(lightroom: SidecarBatch.check(event), output: profile.output).isEmpty, "nenhuma nota é sua")
        XCTAssertNil(event.photos[0].override)
        let report = SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(report.protected, 0)
        XCTAssertEqual(report.written, 2)
        XCTAssertEqual(try (1...4).map { try file("IMG_\($0).CR2").rating }, [-1, -1, 1, 1])
        XCTAssertEqual(try file("IMG_4.CR2").settings.values["Contrast2012"], "-10")
    }

    /// Só a seleção mudou (a edição é a mesma): o XMP com a sua nota não parece do app.
    func testYourRatingInAnInterruptedWrite() throws {
        var event = try event(3)
        SidecarBatch.write(&event, profile: profile, options: options())
        try lightroom("IMG_1.CR2", rating: 3)
        try lightroom("IMG_2.CR2", rating: 1)
        for index in event.photos.indices { event.photos[index].decision = CullDecision(verdict: .reject, rejectReasons: [.blurry]) }
        XCTAssertEqual(adopt(&event), ["IMG_1.CR2", "IMG_2.CR2"])
        XCTAssertEqual(event.merge(lightroom: SidecarBatch.check(event), output: profile.output).map(\.photoID), ["IMG_1.CR2"])
        SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(try (1...3).map { try file("IMG_\($0).CR2").rating }, [3, -1, -1])
        XCTAssertNil(event.photos[1].override, "regravada sem mudar a nota")
    }

    /// A versão da edição foi trocada enquanto o app gravava a de antes.
    func testAnotherVersionInAnInterruptedWrite() throws {
        var event = try event(1)
        event.photos[0].plan?.alternatives = [EditAlternative(reason: .backstage, presetID: "pb", settings: DevelopSettings(values: ["ConvertToGrayscale": "True"]), confidence: 0.6)]
        event = crash(event)
        let version = try XCTUnwrap(event.photos[0].plan?.alternatives?.first)
        event.photos[0].plan?.useAlternative(version.id)
        XCTAssertEqual(adopt(&event), ["IMG_1.CR2"])
        XCTAssertEqual(SidecarBatch.write(&event, profile: profile, options: options()).written, 1)
        XCTAssertEqual(try file("IMG_1.CR2").settings.values["ConvertToGrayscale"], "True")
    }

    /// A cópia com a outra versão também é reconhecida sem registro.
    func testTheCopyOfAnInterruptedWrite() throws {
        var event = try event(1)
        event.photos[0].plan?.alternatives = [EditAlternative(reason: .backstage, presetID: "pb", settings: DevelopSettings(values: ["ConvertToGrayscale": "True"]), confidence: 0.6)]
        var profile = profile
        profile.editing.alternativeOutput = .duplicate
        var lost = event
        SidecarBatch.write(&lost, profile: profile, options: options())
        let copy = try XCTUnwrap(lost.photos[0].alternativeFile)
        SidecarBatch.write(&event, profile: profile, options: options())
        XCTAssertEqual(event.photos[0].alternativeFile, copy)
        XCTAssertNotNil(event.photos[0].alternativeSidecarHash, "é do app: a próxima edição chega nela")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".CR2") }.count, 2)
    }
}
