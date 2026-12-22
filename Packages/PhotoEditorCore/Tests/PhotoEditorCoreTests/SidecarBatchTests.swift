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
        XCTAssertEqual(found.filter(\.value.isNewEdit).map(\.key).sorted(), ["IMG_2.CR2", "IMG_3.CR2"])
        let decisions = event.merge(lightroom: found, output: profile.output)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: decisions.map { ($0.photoID, $0.verdict) }), ["IMG_1.CR2": .reject, "IMG_2.CR2": .reject])
        XCTAssertNil(event.photos[0].reviewedInBulk, "esta você decidiu")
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

        XCTAssertEqual(SidecarBatch.restoreEdits(of: ["IMG_1.CR2", "IMG_2.CR2"], in: folder, from: backups), ["IMG_1.CR2"])
        XCTAssertEqual(try text("IMG_1.CR2"), mine)
        XCTAssertFalse(SidecarWriter.status(for: folder.appendingPathComponent("IMG_1.CR2"), reference: event.photos[0].sidecarReference).isAppOwned)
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
}
