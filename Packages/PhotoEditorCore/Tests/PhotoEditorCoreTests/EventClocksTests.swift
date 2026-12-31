import XCTest
@testable import PhotoEditorCore

/// Várias câmeras num evento: a ordem do dia, o acerto dos relógios e as
/// contagens de cada uma.
final class EventClocksTests: XCTestCase {
    static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func photo(_ id: String, _ seconds: Double?, camera: String, verdict: Verdict = .keep, highlight: Bool = false, print: [Float]? = nil) -> SessionPhoto {
        var photo = SessionPhoto(id: id)
        photo.analysis = Fixtures.photo(id, date: seconds.map { start.addingTimeInterval($0) }, camera: camera, print: print)
        photo.decision = CullDecision(verdict: verdict, rejectReasons: verdict == .reject ? [.blurry] : [], score: 0.6, isHighlight: highlight)
        return photo
    }

    static func event(_ photos: [SessionPhoto]) -> ImportSession {
        var session = ImportSession(eventName: "Evento", folderPath: "/tmp/evento", profileID: UUID(), eventDate: start)
        session.photos = photos
        session.status = .ready
        session.refreshSummary()
        return session
    }

    private let mark = CameraIdentity(model: "Canon EOS 5D Mark III").primaryKey!
    private let r6 = CameraIdentity(model: "Canon EOS R6 Mark II").primaryKey!

    func testPhotosFollowTheDayWhateverTheCamera() {
        var session = Self.event([
            Self.photo("A1", 0, camera: "Canon EOS 5D Mark III"), Self.photo("A2", 20, camera: "Canon EOS 5D Mark III"), Self.photo("A3", 40, camera: "Canon EOS 5D Mark III"),
            SessionPhoto(id: "SEM"),
            Self.photo("B1", 10, camera: "Canon EOS R6 Mark II"), Self.photo("B2", 20, camera: "Canon EOS R6 Mark II"), Self.photo("B3", nil, camera: "Canon EOS R6 Mark II")
        ])
        session.applyClocks()
        // No empate, quem chegou primeiro; sem hora, no fim.
        XCTAssertEqual(session.photos.map(\.id), ["A1", "B1", "A2", "B2", "A3", "SEM", "B3"])
    }

    func testSettingTheClockMovesOnlyThatCamera() {
        var session = Self.event([
            Self.photo("A1", 0, camera: "Canon EOS 5D Mark III"), Self.photo("A2", 100, camera: "Canon EOS 5D Mark III"),
            Self.photo("B1", 3610, camera: "Canon EOS R6 Mark II"), Self.photo("B2", 3690, camera: "Canon EOS R6 Mark II")
        ])
        session.setClocks([r6: -3600, mark: 0])
        XCTAssertEqual(session.photos.map(\.id), ["A1", "B1", "B2", "A2"])
        XCTAssertEqual(session.clocks, [r6: -3600], "zero não é um acerto")
        XCTAssertEqual(session.photos[1].takenAt, Self.start.addingTimeInterval(10))
        XCTAssertEqual(session.photos[1].analysis?.captureDate, Self.start.addingTimeInterval(3610), "a hora gravada na foto não muda")
        XCTAssertEqual(session.summary.cameras.compactMap(\.last).max(), Self.start.addingTimeInterval(100))

        session.setClocks([:])
        XCTAssertEqual(session.photos.map(\.id), ["A1", "A2", "B1", "B2"])
        XCTAssertEqual(session.photos.map(\.clockOffset), [0, 0, 0, 0])
    }

    func testNewPhotosOfTheCameraComeWithTheClockSet() {
        var session = Self.event([Self.photo("A1", 0, camera: "Canon EOS 5D Mark III"), Self.photo("A2", 100, camera: "Canon EOS 5D Mark III"), Self.photo("B1", 3650, camera: "Canon EOS R6 Mark II")])
        session.setClocks([r6: -3600])
        session.photos.append(SessionPhoto(id: "B2"))
        session.merge(analyses: ["B2": Fixtures.photo("B2", date: Self.start.addingTimeInterval(3605), camera: "Canon EOS R6 Mark II")])
        XCTAssertEqual(session.photos.map(\.id), ["A1", "B2", "B1", "A2"])
        XCTAssertEqual(session.photos[1].takenAt, Self.start.addingTimeInterval(5))
    }

    func testClocksNamesAndHighlightsSurviveSaving() throws {
        let root = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var session = Self.event([Self.photo("A1", 0, camera: "Canon EOS 5D Mark III", highlight: true), Self.photo("A2", 100, camera: "Canon EOS 5D Mark III"), Self.photo("B1", 3650, camera: "Canon EOS R6 Mark II")])
        session.setClocks([r6: -3600])
        session.photographers = [mark: "Ana", r6: "Bia"]
        session.photos[0].highlight = false
        session.photos[1].highlight = true
        session.refreshSummary()
        let store = SessionStore(root: root)
        try store.save(session)

        let opened = try XCTUnwrap(SessionStore(root: root).load(session.id))
        XCTAssertEqual(opened.photos.map(\.id), ["A1", "B1", "A2"])
        XCTAssertEqual(opened.photos.map(\.takenAt), session.photos.map(\.takenAt))
        XCTAssertEqual(opened.clocks, session.clocks)
        XCTAssertEqual(opened.photographers, session.photographers)
        XCTAssertEqual(opened.photos.map(\.isHighlight), [false, true, false])
        XCTAssertEqual(opened.photos.map(\.effectiveDecision?.isHighlight), [false, true, false])
    }

    func testARejectedPhotoIsNeverAHighlight() {
        var photo = Self.photo("A1", 0, camera: "Canon EOS 5D Mark III", highlight: true)
        XCTAssertTrue(photo.isHighlight)
        photo.override = .reject
        XCTAssertFalse(photo.isHighlight)
        photo.highlight = true
        XCTAssertFalse(photo.isHighlight)
        photo.override = .keep
        XCTAssertTrue(photo.isHighlight)
    }

    // MARK: - Contagens

    func testEachCameraCountsWhatStayed() {
        var session = Self.event([
            Self.photo("A1", 0, camera: "Canon EOS 5D Mark III", highlight: true), Self.photo("A2", 1, camera: "Canon EOS 5D Mark III", verdict: .reject),
            Self.photo("A3", 2, camera: "Canon EOS 5D Mark III"), Self.photo("B1", 3, camera: "Canon EOS R6 Mark II", verdict: .reject)
        ])
        func counts() -> [[Int]] { session.summary.cameras.map { [$0.count, $0.kept ?? -1, $0.highlights ?? -1] } }
        XCTAssertEqual(counts(), [[3, 2, 1], [1, 0, 0]])
        XCTAssertEqual(session.summary.highlights, 1)

        // Uma decisão por vez, sem recontar o evento.
        session.editPhotos(["A1"]) { $0.override = .reject }
        session.editPhotos(["B1"]) { $0.override = .keep; $0.highlight = true }
        XCTAssertEqual(counts(), [[3, 1, 0], [1, 1, 1]])
        XCTAssertEqual(session.summary, EventSummary(session.photos), "a conta de uma foto por vez é igual à do evento inteiro")
    }

    func testOldEventsWithoutCameraResultsStillOpen() throws {
        let old = #"{"identity":{"model":"Canon EOS 6D"},"count":12}"#
        let count = try JSONDecoder().decode(CameraCount.self, from: Data(old.utf8))
        XCTAssertEqual(count.count, 12)
        XCTAssertNil(count.kept)
    }
}

/// Os eventos salvos antes da linha do tempo ficam na ordem do dia ao abrir.
final class OldEventOrderTests: XCTestCase {
    func testAnEventFromTheOldVersionOpensInTheOrderOfTheDay() throws {
        let root = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        // Como a 0.11 deixava: um cartão depois do outro.
        let session = EventClocksTests.event([
            EventClocksTests.photo("A1", 0, camera: "Canon EOS 5D Mark III"), EventClocksTests.photo("A2", 100, camera: "Canon EOS 5D Mark III"),
            EventClocksTests.photo("B1", 50, camera: "Canon EOS 6D"), EventClocksTests.photo("B2", 150, camera: "Canon EOS 6D")
        ])
        let store = SessionStore(root: root)
        try store.save(session)
        let header = store.folder(for: session.id).appendingPathComponent("event.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: header)) as? [String: Any])
        json["isChronological"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: header)

        let opened = try XCTUnwrap(SessionStore(root: root).load(session.id))
        XCTAssertEqual(opened.photos.map(\.id), ["A1", "B1", "A2", "B2"])
        // Depois de salvo, abre igual, sem ordenar de novo.
        try store.save(opened)
        let again = try XCTUnwrap(SessionStore(root: root).load(session.id))
        XCTAssertEqual(again.photos.map(\.id), ["A1", "B1", "A2", "B2"])
        XCTAssertEqual(again, opened)
    }
}
