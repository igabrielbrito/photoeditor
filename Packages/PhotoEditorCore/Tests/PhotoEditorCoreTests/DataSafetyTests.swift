import Foundation
import XCTest
@testable import PhotoEditorCore

/// O que o app aprendeu nunca some por causa de um arquivo com defeito.
final class DataSafetyTests: XCTestCase {
    private var root: URL!
    private var safety: DataSafety!
    private var profiles: URL { root.appendingPathComponent("Profiles") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("dados-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        safety = DataSafety(root: root)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    /// Um app aberto de novo: nada na memória.
    private func store() -> ProfileStore { ProfileStore(root: profiles, safety: safety) }

    private func example(_ index: Int, event: UUID? = nil) -> ExampleRecord {
        var example = ExampleRecord(id: "e\(index)", fileName: "IMG_\(index).CR2", featurePrint: [Float(index), 0.5, -0.25], iso: 800, meanLuma: 0.4, asShotTemperature: 5000, asShotTint: 3, cameraModel: "Canon EOS 6D", presetID: "p", settings: DevelopSettings(values: ["Exposure2012": "+0.\(index % 10)", "Texto": "a\"}},{\"b"]))
        example.sessionID = event
        return example
    }

    private func file(_ id: UUID, _ name: String) -> URL { profiles.appendingPathComponent(id.uuidString).appendingPathComponent(name) }

    func testOneBadExampleDoesNotLoseTheOthers() throws {
        let profile = Profile(name: "Cultos")
        try store().save(profile)
        try store().saveExamples((0..<300).map { example($0) }, for: profile.id)
        // Um registro no meio do arquivo fica com defeito.
        let url = file(profile.id, "examples.json")
        var list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        list[120]["settings"] = "estragado"
        try JSONSerialization.data(withJSONObject: list).write(to: url)

        let examples = store().loadExamples(for: profile.id)
        XCTAssertEqual(examples.count, 299)
        let problem = try XCTUnwrap(safety.takeProblems().first)
        XCTAssertEqual(problem.what, "Exemplos do perfil Cultos")
        XCTAssertEqual(problem.recovered, 299)
        XCTAssertEqual(problem.lost, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(problem.keptAt).path), "o original fica guardado")
        // Na próxima vez já abre sem defeito.
        XCTAssertEqual(store().loadExamples(for: profile.id).count, 299)
        XCTAssertTrue(safety.takeProblems().isEmpty)
    }

    func testACutFileIsReadUpToWhereItGoes() throws {
        let profile = Profile(name: "Cultos")
        try store().save(profile)
        try store().saveExamples((0..<100).map { example($0) }, for: profile.id)
        let url = file(profile.id, "examples.json")
        let data = try Data(contentsOf: url)
        try data.prefix(data.count * 3 / 4).write(to: url)
        let examples = store().loadExamples(for: profile.id)
        XCTAssertGreaterThanOrEqual(examples.count, 73)
        XCTAssertLessThan(examples.count, 77)
        XCTAssertEqual(examples.prefix(50).map(\.id), (0..<50).map { "e\($0)" })
        XCTAssertEqual(examples[10].settings["Texto"], "a\"}},{\"b")
    }

    func testWhatIsMissingComesBackFromTheBackup() throws {
        let profile = Profile(name: "Cultos")
        try store().save(profile)
        try store().saveExamples((0..<100).map { example($0) }, for: profile.id)
        XCTAssertNotNil(safety.dailyBackup())
        try store().saveExamples((0..<110).map { example($0) }, for: profile.id)
        try Data("lixo".utf8).write(to: file(profile.id, "examples.json"))
        let examples = store().loadExamples(for: profile.id)
        XCTAssertEqual(examples.count, 100)
        XCTAssertNotNil(safety.takeProblems().first?.restoredFrom)
    }

    func testABrokenProfileIsNeverReplacedByAnEmptyOne() throws {
        var profile = Profile(name: "Cultos", eventNamePrefix: "Culto")
        profile.culling.rigor = .strict
        try store().save(profile)
        try store().saveExamples([example(1)], for: profile.id)
        safety.dailyBackup()
        try Data("{".utf8).write(to: file(profile.id, "profile.json"))

        let loaded = store().loadOrCreateDefault()
        XCTAssertEqual(loaded.map(\.id), [profile.id])
        XCTAssertEqual(loaded[0].name, "Cultos")
        XCTAssertEqual(loaded[0].culling.rigor, .strict)
        XCTAssertEqual(store().loadExamples(for: profile.id).count, 1)
        XCTAssertNotNil(safety.takeProblems().first?.keptAt)
    }

    func testABrokenProfileWithoutBackupKeepsPresetsAndExamples() throws {
        let profile = Profile(name: "Cultos")
        try store().save(profile)
        try store().saveExamples([example(1), example(2)], for: profile.id)
        try Data("{".utf8).write(to: file(profile.id, "profile.json"))
        let loaded = store().loadOrCreateDefault()
        XCTAssertEqual(loaded.map(\.id), [profile.id])
        XCTAssertEqual(loaded[0].name, "Perfil recuperado")
        XCTAssertEqual(store().loadExamples(for: profile.id).count, 2)
    }

    func testOneInvalidValueOnlyResetsThatValue() throws {
        var profile = Profile(name: "Cultos")
        profile.culling.keepPerSequence = 3
        profile.editing.neighbors = 9
        try store().save(profile)
        let url = file(profile.id, "profile.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var culling = try XCTUnwrap(object["culling"] as? [String: Any])
        culling["keepPerSequence"] = "três"
        culling["rigor"] = "de uma versão futura"
        object["culling"] = culling
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        let loaded = try XCTUnwrap(store().loadAll().first)
        XCTAssertEqual(loaded.name, "Cultos")
        XCTAssertEqual(loaded.culling.keepPerSequence, CullingSettings().keepPerSequence)
        XCTAssertEqual(loaded.editing.neighbors, 9)
        XCTAssertTrue(safety.takeProblems().isEmpty)
    }

    func testBackupsAreOnePerDayAndOldOnesLeave() throws {
        try store().save(Profile(name: "Cultos"))
        let day: TimeInterval = 86_400
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        try safety.backUpProfiles(reason: "antes da 0.11", now: start)
        for index in 0..<12 {
            safety.dailyBackup(keep: 7, now: start.addingTimeInterval(Double(index) * day))
            safety.dailyBackup(keep: 7, now: start.addingTimeInterval(Double(index) * day + 60))
        }
        let backups = safety.backups()
        XCTAssertEqual(backups.filter { !$0.isKept }.count, 7)
        XCTAssertEqual(backups.filter(\.isKept).count, 1, "a cópia feita antes de uma mudança grande fica")
        XCTAssertEqual(backups.first?.url.lastPathComponent, DataSafety.stamp(start.addingTimeInterval(11 * day)))
    }

    func testDeletedProfileCanComeBack() throws {
        let profile = Profile(name: "Ensaios")
        try store().save(profile)
        try store().saveExamples([example(1)], for: profile.id)
        let trash = root.appendingPathComponent("Backups/Removidos")
        let store = store()
        try store.delete(profile.id, keepingIn: trash)
        XCTAssertTrue(store.loadAll().isEmpty)
        XCTAssertEqual(try store.restore(profile.id, from: trash)?.name, "Ensaios")
        XCTAssertEqual(store.loadExamples(for: profile.id).count, 1)
    }

    func testExportedCopyCanBeRestored() throws {
        let profile = Profile(name: "Cultos")
        try store().save(profile)
        try store().saveExamples([example(1), example(2)], for: profile.id)
        let copy = root.appendingPathComponent("Copia")
        try safety.export(to: copy)
        XCTAssertEqual(safety.profiles(in: copy).map(\.name), ["Cultos"])

        // Outro Mac (ou depois de perder tudo).
        try store().saveExamples([], for: profile.id)
        try store().save(Profile(name: "Ensaios"))
        XCTAssertEqual(try safety.restoreProfiles(from: copy).map(\.id), [profile.id])
        XCTAssertEqual(store().loadExamples(for: profile.id).count, 2)
        XCTAssertEqual(store().loadAll().count, 2, "os outros perfis ficam")
        XCTAssertTrue(safety.backups().contains { $0.isKept }, "o que havia antes foi guardado")
        XCTAssertTrue(try safety.restoreProfiles(from: root.appendingPathComponent("nada")).isEmpty)
    }

    func testFormatVersion() throws {
        XCTAssertNil(safety.storedFormat())
        try store().save(Profile(name: "Cultos"))
        XCTAssertEqual(safety.storedFormat(), 1, "dados até a 0.10 não tinham versão")
        try safety.recordFormat(app: "0.11.0")
        XCTAssertEqual(safety.storedFormat(), DataSafety.currentFormat)
        XCTAssertFalse(safety.isFromNewerVersion)
        try Data(#"{"version":99}"#.utf8).write(to: root.appendingPathComponent("format.json"))
        XCTAssertTrue(safety.isFromNewerVersion)
    }

    func testExamplesInfoDoesNotNeedTheExamples() throws {
        let profile = Profile(name: "Cultos")
        try store().save(profile)
        try store().saveExamples((0..<5).map { example($0) }, for: profile.id)
        try FileManager.default.removeItem(at: file(profile.id, "examples.json"))
        let info = store().examplesInfo(for: profile.id)
        XCTAssertEqual(info.count, 5)
        XCTAssertEqual(info.cameras.first?.identity.model, "Canon EOS 6D")
    }

    // MARK: - Revisões

    private func reviewedEvent(_ count: Int) -> ImportSession {
        let photos = (0..<count).map { index -> SessionPhoto in
            let id = "IMG_\(index).CR2"
            var photo = SessionPhoto(id: id, analysis: Fixtures.photo(id, date: Date(timeIntervalSinceReferenceDate: Double(index) * 9.5), camera: "Canon EOS 6D"), decision: CullDecision(verdict: .keep, focus: 0.5, focusThreshold: 0.4))
            photo.override = index % 3 == 0 ? .reject : .keep
            return photo
        }
        return ImportSession(eventName: "Culto", folderPath: "/tmp/c", profileID: UUID(), eventDate: Date(timeIntervalSinceReferenceDate: 0), status: .ready, photos: photos)
    }

    func testReviewsOutliveTheEvent() throws {
        let profile = Profile(name: "Cultos")
        try store().save(profile)
        var event = reviewedEvent(90)
        event.learningScope = .profile
        let reviews = EventReviews(event)
        XCTAssertEqual(reviews.photos.count, 90)
        try store().saveReviews(reviews, for: profile.id)
        // O evento saiu da lista: as revisões continuam ensinando.
        let loaded = store().loadReviews(for: profile.id)
        XCTAssertEqual(loaded.map(\.id), [event.id])
        XCTAssertEqual(loaded[0].photos.map(\.features), reviews.photos.map(\.features))
        let samples = SelectionLearning.samples(from: loaded)
        XCTAssertEqual(samples.count, 90)
        XCTAssertEqual(samples.map(\.keep), SelectionLearning.samples(from: [event]).map(\.keep))
        XCTAssertEqual(Set(samples.map(\.block)).count, 3)
        XCTAssertEqual(loaded.flatMap(\.feedback).count, 90)
    }

    func testReviewsRememberWhatTheAppSaidAtTheTime() {
        var event = reviewedEvent(4)
        event.photos[0].decision = CullDecision(verdict: .keep, focus: 0.5, focusThreshold: 0.4)
        let first = EventReviews(event, now: Date(timeIntervalSince1970: 100))
        // Depois de aprender, o app já decide como você.
        event.photos[0].decision = CullDecision(verdict: .reject, rejectReasons: [.learned], focus: 0.5, focusThreshold: 0.6)
        event.photos[1].override = .reject
        let second = EventReviews(event, previous: first, now: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(second.photos[0].automatic, .keep)
        XCTAssertEqual(second.photos[0].date, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(second.photos[1].date, Date(timeIntervalSince1970: 200), "você mudou de ideia nesta")
        XCTAssertEqual(second.photos[1].chosen, .reject)
    }

    func testOnlySharedEventsTeachTheProfile() {
        var events: [EventReviews] = []
        for scope in [LearningScope.profile, .pending, .event] {
            var event = reviewedEvent(10)
            event.learningScope = scope
            events.append(EventReviews(event))
        }
        XCTAssertEqual(events.teaching(nil).map(\.scope), [.profile])
        XCTAssertEqual(events.teaching(events[1].id).map(\.scope), [.profile, .pending])
        XCTAssertNotEqual(events.signature, Array(events.dropLast()).signature)
    }

    func testOldFeedbackOfRemovedEventsIsKept() {
        let gone = UUID(), present = UUID()
        let feedback = [gone, present].flatMap { event in
            (0..<3).map { CullFeedback(sessionID: event, photoID: "\($0)", camera: "6D", automatic: .reject, chosen: .keep, reasons: [.missedFocus], focus: 0.3, focusThreshold: 0.4, date: Date(timeIntervalSince1970: Double($0))) }
        }
        let recovered = EventReviews.fromFeedback(feedback, excluding: [present])
        XCTAssertEqual(recovered.map(\.id), [gone])
        XCTAssertEqual(recovered[0].feedback.count, 3)
        XCTAssertTrue(SelectionLearning.samples(from: recovered).isEmpty, "sem as medidas, só calibra o foco")
    }

    func testLessonsFollowTheEvent() throws {
        let old = Profile(name: "A"), new = Profile(name: "B"), third = Profile(name: "C"), store = store()
        for profile in [old, new, third] { try store.save(profile) }
        let reviews = EventReviews(reviewedEvent(5)), event = reviews.id, all = [old.id, new.id, third.id]
        try store.saveReviews(reviews, for: old.id)
        try store.saveExamples([example(1), example(2, event: event), example(3, event: event)], for: old.id)
        try store.setExamplesScope(.pending, of: event, for: old.id)
        try store.addExamples([example(4, event: event)], to: old.id)

        XCTAssertEqual(store.collectLessons(of: event, to: new.id, scope: .pending, from: all), [old.id, new.id])
        XCTAssertTrue(store.loadReviews(for: old.id).isEmpty)
        XCTAssertEqual(store.loadReviews(for: new.id).first?.photos.count, 5)
        // As correções que já ensinam o perfil continuam nele.
        XCTAssertEqual(Set(store.loadExamples(for: old.id).map(\.id)), [example(1).id, example(4).id])
        XCTAssertEqual(Set(store.loadExamples(for: new.id).map(\.id)), [example(2).id, example(3).id])
        XCTAssertEqual(store.collectLessons(of: event, to: new.id, scope: .pending, from: all), [], "já está tudo no lugar")
        // Você respondeu, e as que esperavam seguem a resposta.
        XCTAssertEqual(store.collectLessons(of: event, to: new.id, scope: .profile, from: all), [new.id])
        XCTAssertEqual(store.examplesInfo(for: new.id).teaching, 2)
        // Com o perfil do evento apagado, as revisões não ensinam nenhum outro.
        XCTAssertEqual(store.collectLessons(of: event, to: nil, scope: .profile, from: all), [new.id])
        XCTAssertTrue(store.loadReviews(for: new.id).isEmpty)
    }

    /// Vários eventos do mesmo perfil guardam as revisões ao mesmo tempo.
    func testEventsSaveTheirReviewsTogether() throws {
        let store = store()
        for _ in 0..<20 {
            let profile = Profile(name: "Cultos"), events = (0..<8).map { _ in EventReviews(reviewedEvent(2)) }
            try store.save(profile)
            DispatchQueue.concurrentPerform(iterations: events.count) { try? store.saveReviews(events[$0], for: profile.id) }
            XCTAssertEqual(Set(store.loadReviews(for: profile.id).map(\.id)), Set(events.map(\.id)))
        }
    }

    /// Um trabalho que termina depois de o perfil ser apagado não traz a pasta dele de volta.
    func testADeletedProfileStaysDeleted() throws {
        let profile = Profile(name: "Cultos"), store = store(), aside = root.appendingPathComponent("Fora")
        try store.save(profile)
        try store.saveExamples([example(1)], for: profile.id)
        try store.delete(profile.id, keepingIn: aside)
        XCTAssertThrowsError(try store.saveReviews(EventReviews(reviewedEvent(5)), for: profile.id))
        XCTAssertThrowsError(try store.saveExamples([example(2)], for: profile.id))
        XCTAssertThrowsError(try store.saveSelection(SelectionTraining(outcome: SelectionLearning.train([]), signature: ""), for: profile.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(for: profile.id).path))
        XCTAssertEqual(try store.restore(profile.id, from: aside)?.name, "Cultos")
        XCTAssertEqual(store.loadExamples(for: profile.id).map(\.id), [example(1).id])
    }

    func testCorrectionsOfAnEventChangeScope() throws {
        let profile = Profile(name: "Cultos"), event = UUID()
        try store().save(profile)
        try store().saveExamples([example(1), example(2, event: event)], for: profile.id)
        XCTAssertEqual(try store().setExamplesScope(.event, of: event, for: profile.id), 1)
        XCTAssertEqual(store().loadExamples(for: profile.id).map(\.scope), [nil, .event])
    }
}
