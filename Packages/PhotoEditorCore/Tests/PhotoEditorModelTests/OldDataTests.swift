import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// Os dados como a 0.10 gravava: um arquivo por evento, as revisões numa lista
/// só e as estrelas de antes (2 = mantida, 3 = destaque).
struct OldData {
    var profile: Profile
    var event: ImportSession
    /// Um evento que já tinha saído da lista (só as revisões ficaram).
    let removedEvent = UUID()

    @MainActor
    init(_ stage: Stage, photos count: Int = 60) throws {
        profile = Profile(name: "Cultos")
        profile.output = OutputSettings(writeKeywords: true, keptRating: 2, highlightRating: 3)
        profile.output.ratingsVersion = 3
        let folder = stage.pictures.appendingPathComponent("2026-12-13 Festa de Gala")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        event = ImportSession(eventName: "Festa de Gala", folderPath: folder.path, profileID: profile.id, createdAt: Date(timeIntervalSince1970: 1_797_000_000), eventDate: Date(timeIntervalSince1970: 1_796_950_000), status: .ready)
        event.photos = try (1...count).map { number in
            let id = String(format: "IMG_%04ld.CR2", number)
            try Data("raw \(number)".utf8).write(to: folder.appendingPathComponent(id))
            var photo = SessionPhoto(id: id, analysis: FakeAnalyzer.analysis(id))
            photo.plan = EditPlan(presetID: "a", settings: DevelopSettings(values: ["Exposure2012": "+0.35"]), source: .preset)
            return photo
        }
        let decisions = CullingEngine.evaluate(event.photos.compactMap(\.analysis), settings: profile.culling, output: profile.output)
        for index in event.photos.indices { event.photos[index].decision = decisions[event.photos[index].id] }
        event.refreshSummary()
        SidecarBatch.write(&event, profile: profile, options: .init(creatorTool: "PhotoEditor 0.10.2"))
        for index in event.photos.indices {
            // A 0.10 não guardava o que tinha pedido.
            event.photos[index].written?.appMarks = nil
            event.photos[index].written?.pick = nil
        }
    }

    var folder: URL { event.folderURL }

    @MainActor
    func write(to stage: Stage, feedback: [CullFeedback] = []) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let profiles = stage.support.appendingPathComponent("Profiles/\(profile.id.uuidString)")
        let sessions = stage.support.appendingPathComponent("Sessions")
        for url in [profiles, sessions] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try encoder.encode(profile).write(to: profiles.appendingPathComponent("profile.json"))
        try encoder.encode(feedback).write(to: profiles.appendingPathComponent("cull-feedback.json"))
        var object = try JSONSerialization.jsonObject(with: encoder.encode(event)) as! [String: Any]
        var photos = object["photos"] as! [[String: Any]]
        for index in photos.indices {
            var analysis = photos[index]["analysis"] as! [String: Any]
            analysis["featurePrint"] = event.photos[index].analysis?.featurePrint?.map { Double($0) }
            photos[index]["analysis"] = analysis
        }
        object["photos"] = photos
        // Campos que a 0.10 não tinha.
        for key in ["summary", "output", "profileSnapshot", "learningScope", "cullingEnabled", "editingEnabled", "lastActivityAt", "reviewsChanged", "missingFiles"] { object[key] = nil }
        try JSONSerialization.data(withJSONObject: object).write(to: sessions.appendingPathComponent("\(event.id.uuidString).json"))
    }

    func feedback(_ id: String, _ chosen: Verdict, at seconds: Double, event other: UUID? = nil) -> CullFeedback {
        let photo = event.photos.first { $0.id == id }!
        return CullFeedback(sessionID: other ?? event.id, photoID: id, camera: "Canon EOS 5D Mark III", automatic: photo.decision!.verdict, chosen: chosen, reasons: photo.decision!.rejectReasons, focus: nil, focusThreshold: nil, date: Date(timeIntervalSince1970: 1_797_100_000 + seconds))
    }
}

/// Abrir a 0.11 com o que a versão anterior tinha gravado.
final class OldDataTests: XCTestCase {
    @MainActor
    private func files(_ folder: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) { result[name] = "\(try FileCopier.hashFile(folder.appendingPathComponent(name)))" }
        return result
    }

    @MainActor
    func testEverythingComesAlong() async throws {
        let stage = try Stage()
        defer { stage.close() }
        var old = try OldData(stage)
        // 4 revisadas uma a uma; o resto pelo "Marcar todas".
        old.event.photos[4].override = .keep
        old.event.photos[0].override = .reject
        old.event.photos[1].override = .keep
        old.event.photos[9].override = .reject
        var feedback = [
            old.feedback("IMG_0005.CR2", .keep, at: 0), old.feedback("IMG_0001.CR2", .reject, at: 4),
            old.feedback("IMG_0002.CR2", .keep, at: 9), old.feedback("IMG_0010.CR2", .reject, at: 15),
            // De um evento que já saiu da lista.
            old.feedback("IMG_0003.CR2", .reject, at: -900, event: old.removedEvent)
        ]
        for index in old.event.photos.indices where old.event.photos[index].override == nil {
            let verdict = old.event.photos[index].decision!.verdict
            old.event.photos[index].override = verdict
            feedback.append(old.feedback(old.event.photos[index].id, verdict, at: 60))
        }
        SidecarBatch.write(&old.event, profile: old.profile, options: .init(creatorTool: "PhotoEditor 0.10.2"))
        for index in old.event.photos.indices { old.event.photos[index].written?.appMarks = nil }
        try old.write(to: stage, feedback: feedback)
        let before = try files(old.folder)

        let model = await stage.open()
        XCTAssertNil(model.alert)
        XCTAssertNil(model.preparing)
        XCTAssertTrue(model.isReady)
        let id = old.event.id
        let event = try XCTUnwrap(model.session(id))
        XCTAssertFalse(event.isLoaded, "abre sem ler as fotos")
        XCTAssertEqual(event.eventName, "Festa de Gala")
        XCTAssertEqual(event.summary.photos, 60)
        XCTAssertEqual(event.status, .ready)
        XCTAssertEqual(event.learningScope, .profile)
        // O evento pronto continua com as estrelas que já tinha; o próximo usa as novas.
        XCTAssertEqual(event.output?.keptRating, 2)
        XCTAssertEqual(event.output?.highlightRating, 3)
        XCTAssertEqual(event.output?.writeKeywords, true)
        XCTAssertEqual(model.profiles.first?.output.keptRating, 1)
        XCTAssertEqual(model.profiles.first?.output.highlightRating, 2)
        XCTAssertEqual(model.profiles.first?.output.writeKeywords, false)
        XCTAssertEqual(try files(old.folder), before, "nenhum XMP muda sozinho")

        // Uma cópia de tudo, antes de mudar.
        let backup = try XCTUnwrap(model.safety.backups().first { $0.isKept })
        XCTAssertTrue(backup.url.lastPathComponent.hasSuffix("antes da 0.11.0"))
        let kept = backup.url.appendingPathComponent("Profiles/\(old.profile.id.uuidString)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.appendingPathComponent("cull-feedback.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.url.appendingPathComponent("Sessions/\(id.uuidString).json").path))

        // As suas revisões, sem as respostas do próprio app.
        let reviews = model.profileStore.loadReviews(for: old.profile.id)
        XCTAssertEqual(Set(reviews.map(\.id)), [id, old.removedEvent])
        XCTAssertEqual(reviews.first { $0.id == id }?.photos.map(\.id), ["IMG_0001.CR2", "IMG_0002.CR2", "IMG_0005.CR2", "IMG_0010.CR2"])
        XCTAssertEqual(reviews.first { $0.id == id }?.photos.last?.date, Date(timeIntervalSince1970: 1_797_100_015))
        XCTAssertEqual(reviews.first { $0.id == old.removedEvent }?.photos.count, 1)
        await model.loadPhotos(of: id)
        XCTAssertEqual(model.session(id)?.photos.filter { $0.reviewedInBulk == true }.count, 56)
        XCTAssertEqual(model.session(id)?.photos.map(\.plan), old.event.photos.map(\.plan))
        XCTAssertEqual(model.session(id)?.profileSnapshot?.output.keptRating, 2)

        // Mexer numa foto do evento antigo segue a regra dele.
        await model.checkLightroom(id)
        XCTAssertEqual(try files(old.folder), before)
        model.setVerdict(.keep, for: ["IMG_0010.CR2"], in: id)
        await model.settleSidecars(id)
        XCTAssertEqual(try stage.rating("IMG_0010.CR2", of: id), 2)
        XCTAssertEqual(try files(old.folder).filter { before[$0.key] != $0.value }.keys.sorted(), ["IMG_0010.xmp"])
        model.flushPendingWrites()

        // Da segunda vez, só abre.
        let again = await stage.open()
        XCTAssertNil(again.alert)
        XCTAssertEqual(again.sessions.count, 1)
        XCTAssertEqual(again.session(id)?.output?.keptRating, 2)
        XCTAssertEqual(again.safety.storedFormat(), 2)
        XCTAssertEqual(again.safety.backups().filter(\.isKept).count, 1)
        try stage.shoot(5)
        let new = try await stage.importEvent("Culto novo")
        XCTAssertEqual(try stage.rating("IMG_0001.CR2", of: new), 1)
        XCTAssertNil(try Sidecar.parse(stage.text("IMG_0005.CR2", of: new)).keywords.first)
    }

    @MainActor
    func testNothingIsTouchedWithoutACopyFirst() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let old = try OldData(stage, photos: 5)
        try old.write(to: stage)
        // A cópia de segurança não dá (disco cheio, por exemplo).
        let blocker = stage.support.appendingPathComponent("Backups")
        try Data("x".utf8).write(to: blocker)
        var model = await stage.open()
        XCTAssertEqual(model.alert?.title, "Os seus eventos ainda não foram abertos")
        XCTAssertTrue(model.sessions.isEmpty)
        XCTAssertEqual(model.safety.storedFormat(), 1)
        XCTAssertEqual(model.profiles.first?.output.keptRating, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stage.support.appendingPathComponent("Sessions/\(old.event.id.uuidString).json").path))

        try FileManager.default.removeItem(at: blocker)
        model = await stage.open()
        XCTAssertNil(model.alert)
        XCTAssertEqual(model.sessions.map(\.id), [old.event.id])
        XCTAssertEqual(model.safety.storedFormat(), 2)
        XCTAssertEqual(model.profiles.first?.output.keptRating, 1)
    }

    @MainActor
    func testADamagedOldEventDoesNotStopTheOthers() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let old = try OldData(stage, photos: 5)
        try old.write(to: stage)
        try Data("{\"id\":".utf8).write(to: stage.support.appendingPathComponent("Sessions/\(UUID().uuidString).json"))
        let model = await stage.open()
        XCTAssertEqual(model.sessions.map(\.id), [old.event.id])
        XCTAssertEqual(model.alert?.title, "Um arquivo do app estava com defeito")
        XCTAssertEqual(model.safety.storedFormat(), 2)
    }

    @MainActor
    func testAnalysisStoppedByTheUpdateGoesOn() async throws {
        let stage = try Stage()
        defer { stage.close() }
        var old = try OldData(stage, photos: 20)
        old.event.status = .analyzing
        for index in old.event.photos.indices {
            old.event.photos[index].decision = nil
            old.event.photos[index].plan = nil
            if index >= 8 { old.event.photos[index].analysis = nil }
        }
        // A 0.10 gravava as fotos sem análise do mesmo jeito.
        var saved = old
        saved.event.photos = Array(old.event.photos.prefix(8))
        try saved.write(to: stage)
        let model = await stage.open()
        XCTAssertEqual(model.session(old.event.id)?.status, .paused)
        XCTAssertEqual(model.session(old.event.id)?.summary.analyzed, 8)
    }

    /// A versão anterior ficou aberta ao mesmo tempo e gravou o arquivo antigo
    /// de novo, depois de o evento já ter passado para o formato novo.
    @MainActor
    func testAnOldCopyLeftOpenNeverUndoesTheNewWork() async throws {
        let stage = try Stage()
        defer { stage.close() }
        var old = try OldData(stage, photos: 20)
        old.event.photos[2].override = .keep
        try old.write(to: stage)
        let id = old.event.id, file = stage.support.appendingPathComponent("Sessions/\(id.uuidString).json")
        func write(at date: Date) throws {
            try old.write(to: stage)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        func copies(_ model: AppModel) throws -> [String] {
            try model.safety.backups().filter(\.isKept).flatMap { try FileManager.default.contentsOfDirectory(atPath: $0.url.appendingPathComponent("Sessions").path) }.filter { $0.hasPrefix(id.uuidString) }.sorted()
        }

        var model = await stage.open()
        XCTAssertEqual(try copies(model).count, 1)
        await model.loadPhotos(of: id)
        model.setVerdict(.reject, for: ["IMG_0007.CR2"], in: id)
        await model.settleSidecars(id)
        model.flushPendingWrites()

        // O arquivo antigo é mais velho que a sua última decisão: vale o que está no formato novo.
        old.event.photos[8].override = .reject
        try write(at: Date(timeIntervalSinceNow: -600))
        model = await stage.open()
        XCTAssertEqual(model.sessions.map(\.id), [id])
        await model.loadPhotos(of: id)
        XCTAssertEqual(model.session(id)?.photos.filter { $0.override != nil }.map(\.id), ["IMG_0003.CR2", "IMG_0007.CR2"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try copies(model).count, 2, "nenhum dos arquivos antigos é apagado")
        model.flushPendingWrites()

        // Você continuou na versão anterior: vale o que você fez lá, e o que estava aqui fica guardado.
        old.event.photos[9].override = .reject
        try write(at: Date(timeIntervalSinceNow: 600))
        model = await stage.open()
        XCTAssertEqual(model.sessions.map(\.id), [id])
        await model.loadPhotos(of: id)
        XCTAssertEqual(model.session(id)?.photos.filter { $0.override != nil }.map(\.id), ["IMG_0003.CR2", "IMG_0009.CR2", "IMG_0010.CR2"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try copies(model).count, 4)
        XCTAssertNil(model.alert)
    }

    @MainActor
    func testDataFromANewerVersionIsLeftAlone() async throws {
        let stage = try Stage()
        defer { stage.close() }
        let old = try OldData(stage, photos: 5)
        try old.write(to: stage)
        try Data("{\"version\":99}".utf8).write(to: stage.support.appendingPathComponent("format.json"))
        let model = await stage.open()
        XCTAssertTrue(model.dataIsNewer)
        XCTAssertFalse(model.isReady)
        XCTAssertTrue(model.profiles.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.support.appendingPathComponent("Backups").path))
    }
}
