import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Se a Apple mudar a conta que diz se duas fotos se parecem, o app percebe e
/// refaz a das fotos que já conhece.
final class PrintsTests: XCTestCase {
    /// Exemplos de duas origens: do evento (com miniatura) e de uma pasta de fora.
    @MainActor
    private func examples(_ stage: Stage, event: UUID, count: Int) -> [ExampleRecord] {
        let session = stage.model.session(event)!
        return session.photos.prefix(count).map { photo in
            var settings = DevelopSettings(values: ["Contrast2012": "+40", "Vibrance": "+20"])
            settings.setNumber("Exposure2012", 0.4)
            var example = ExampleRecord(id: "ex-\(photo.id)", analysis: photo.analysis!, featurePrint: photo.analysis!.featurePrint!, presetID: nil, settings: settings, source: "Culto")
            example.sessionID = event
            return example
        }
    }

    @MainActor
    private func thumbnails(_ stage: Stage, event: UUID) throws {
        for photo in stage.model.session(event)!.photos {
            let url = stage.model.thumbnail(photo.id, in: event)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("jpg".utf8).write(to: url)
        }
    }

    @MainActor
    func testRedoesThePrintsWhenTheMacChangesThem() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(24)
        await stage.open()
        let id = try await stage.importEvent(), profileID = stage.model.profiles[0].id
        try thumbnails(stage, event: id)
        let model = stage.model
        XCTAssertTrue(model.session(id)!.photos.allSatisfy { $0.analysis!.hasPrint(revision: FeaturePrint.revision) })
        var known = examples(stage, event: id, count: 20)
        // Uma foto de fora do app, sem o original: fica como está.
        known[0].sessionID = nil
        known[0].originalPath = "/não/existe/IMG_0001.CR2"
        try model.profileStore.saveExamples(known, for: profileID)
        await model.settleSidecars(id)
        await model.saveNow(id)

        // Outro dia, com outro macOS.
        stage.lab.analyzer.printRevision = 3
        await stage.open()
        let today = stage.model, analyzed = stage.lab.analyzer.analyzed.count
        await today.waitForCatchUp()
        let refreshed = today.profileStore.loadExamples(for: profileID)
        XCTAssertEqual(refreshed.filter { $0.hasPrint(revision: 3) }.count, 19)
        XCTAssertEqual(refreshed.first { $0.id == known[0].id }?.featurePrint, known[0].featurePrint)
        XCTAssertEqual(refreshed.map(\.settings), known.map(\.settings))

        // O evento, quando você abre.
        today.selection = .session(id)
        try await stage.wait { today.session(id)!.photos.allSatisfy { $0.analysis?.hasPrint(revision: 3) == true } && !today.session(id)!.photos.isEmpty }
        XCTAssertEqual(today.session(id)!.photos.first?.analysis?.featurePrint, FakeAnalyzer.print("IMG_0001.CR2", revision: 3))
        XCTAssertEqual(stage.lab.analyzer.analyzed.count, analyzed, "não analisa tudo de novo")
        // Fica no disco.
        await today.saveNow(id)
        await stage.open()
        await stage.model.loadPhotos(of: id)
        XCTAssertTrue(stage.model.session(id)!.photos.allSatisfy { $0.analysis!.hasPrint(revision: 3) })
    }

    /// Com o Mac de sempre, nada é refeito.
    @MainActor
    func testNothingToDoOnTheSameMac() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(24)
        await stage.open()
        let id = try await stage.importEvent(), profileID = stage.model.profiles[0].id
        try thumbnails(stage, event: id)
        let known = examples(stage, event: id, count: 20)
        try stage.model.profileStore.saveExamples(known, for: profileID)
        await stage.model.trainNow(profileID: profileID, announce: false)
        let report = try XCTUnwrap(stage.model.reports[profileID])
        await stage.model.saveNow(id)
        await stage.open()
        await stage.model.waitForCatchUp()
        XCTAssertEqual(stage.model.reports[profileID]?.createdAt.timeIntervalSince1970 ?? 0, report.createdAt.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(stage.model.profileStore.loadExamples(for: profileID).map(\.featurePrint), known.map(\.featurePrint))
    }

    /// O app fechou no meio do treino: os exemplos novos entram no perfil quando ele abre.
    @MainActor
    func testATrainingThatStoppedIsDoneAgain() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(24)
        await stage.open()
        let id = try await stage.importEvent(), profileID = stage.model.profiles[0].id
        let known = examples(stage, event: id, count: 24)
        try stage.model.profileStore.saveExamples(Array(known.prefix(20)), for: profileID)
        await stage.model.trainNow(profileID: profileID, announce: false)
        XCTAssertEqual(stage.model.reports[profileID]?.exampleCount, 20)
        try stage.model.profileStore.saveExamples(known, for: profileID)
        await stage.model.saveNow(id)

        await stage.open()
        await stage.model.waitForCatchUp()
        XCTAssertEqual(stage.model.reports[profileID]?.exampleCount, 24)
        XCTAssertNil(stage.model.alert)

        // Você respondeu que elas valem só no evento, e o app fechou antes de
        // esquecer o que tinha treinado com elas.
        _ = try stage.model.profileStore.setExamplesScope(.event, of: id, for: profileID)
        await stage.open()
        await stage.model.waitForCatchUp()
        XCTAssertEqual(stage.model.exampleCounts[profileID], 0)
        XCTAssertNil(stage.model.models[profileID])
        XCTAssertNil(stage.model.reports[profileID])
        XCTAssertNil(stage.model.alert)
    }

    /// A precisão medida do jeito antigo é medida de novo, uma vez, sem aviso.
    @MainActor
    func testOldReportsAreMeasuredAgain() async throws {
        let stage = try Stage()
        defer { stage.close() }
        try stage.shoot(24)
        await stage.open()
        let id = try await stage.importEvent(), profileID = stage.model.profiles[0].id
        try stage.model.profileStore.saveExamples(examples(stage, event: id, count: 24), for: profileID)
        await stage.model.trainNow(profileID: profileID, announce: false)
        var old = try XCTUnwrap(stage.model.reports[profileID])
        XCTAssertFalse(old.isOutdated)
        old.measurement = nil
        old.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        try stage.model.profileStore.saveReport(old, for: profileID)
        await stage.model.saveNow(id)

        let notices = stage.mac.notices.count
        await stage.open()
        await stage.model.waitForCatchUp()
        let report = try XCTUnwrap(stage.model.reports[profileID])
        XCTAssertFalse(report.isOutdated)
        XCTAssertGreaterThan(report.createdAt, old.createdAt)
        XCTAssertEqual(stage.mac.notices.count, notices)
        XCTAssertNil(stage.model.alert)
    }
}
