import XCTest
@testable import PhotoEditorCore

final class EventConclusionTests: XCTestCase {
    private func event() -> ImportSession {
        var photos = (0..<120).map { EventClocksTests.photo("P\($0)", Double($0) * 10, camera: "Canon EOS 5D Mark III", verdict: $0 % 3 == 0 ? .reject : .keep) }
        photos[1].override = .reject
        photos[2].highlight = true
        photos[3].override = .keep
        photos[3].reviewedInBulk = true
        photos[4].written = WrittenSidecar(develop: [:], rating: 1, label: nil, keywords: [], hash: "h")
        var session = EventClocksTests.event(photos)
        session.allowMonochrome = true
        return session
    }

    func testConcludingLocksAndReopeningUnlocks() {
        var session = event()
        XCTAssertFalse(session.isConcluded)
        var conclusion = EventConclusion(versions: [])
        XCTAssertFalse(conclusion.isLocked)
        XCTAssertEqual(conclusion.add(.init(of: session.summary)), [])
        session.conclusion = conclusion
        XCTAssertTrue(session.isConcluded)
        XCTAssertEqual(session.conclusion?.latest?.kept, session.summary.kept)
        session.conclusion?.reopenedAt = Date()
        XCTAssertFalse(session.isConcluded)
        XCTAssertTrue(session.isReopened)
        _ = session.conclusion?.add(.init(of: session.summary))
        XCTAssertTrue(session.isConcluded)
        XCTAssertEqual(session.conclusion?.versions.count, 2)
    }

    func testOnlyTheLastVersionsAreKept() {
        var conclusion = EventConclusion(versions: [])
        var dropped: [EventConclusion.Version] = []
        for _ in 0..<13 { dropped += conclusion.add(.init()) }
        XCTAssertEqual(conclusion.versions.count, EventConclusion.maximumVersions)
        XCTAssertEqual(dropped.count, 3)
        XCTAssertTrue(Set(dropped.map(\.id)).isDisjoint(with: conclusion.versions.map(\.id)))
    }

    func testTheConcludedVersionComesBackWhole() throws {
        let root = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(root: root), concluded = event()
        try store.save(concluded)
        let id = UUID()
        try store.saveVersion(id, of: concluded)

        // Alguém mexeu em tudo.
        var session = concluded
        session.editPhotos(Set(session.photos.map(\.id))) { photo in
            photo.override = photo.verdict == .keep ? .reject : .keep
            photo.highlight = nil
            photo.reviewedInBulk = false
            photo.decision?.score = 0
        }
        session.allowMonochrome = false
        session.setClocks([CameraIdentity(model: "Canon EOS 5D Mark III").primaryKey!: 60])
        XCTAssertNotEqual(session.photos.map(\.verdict), concluded.photos.map(\.verdict))

        let version = try XCTUnwrap(store.loadVersion(id, of: concluded.id))
        let mess = session.apply(version)
        XCTAssertEqual(session.photos.map(\.override), concluded.photos.map(\.override))
        XCTAssertEqual(session.photos.map(\.verdict), concluded.photos.map(\.verdict))
        XCTAssertEqual(session.photos.map(\.highlight), concluded.photos.map(\.highlight))
        XCTAssertEqual(session.photos.map(\.reviewedInBulk), concluded.photos.map(\.reviewedInBulk))
        XCTAssertEqual(session.photos.map { $0.decision?.score }, concluded.photos.map { $0.decision?.score })
        XCTAssertEqual(session.photos.map(\.takenAt), concluded.photos.map(\.takenAt))
        XCTAssertEqual(session.allowMonochrome, true)
        XCTAssertNotNil(session.photos[4].written, "o que está gravado nos XMP não é da versão")

        // E dá para desfazer a volta.
        _ = session.apply(mess)
        XCTAssertEqual(session.allowMonochrome, false)
        XCTAssertNotEqual(session.photos.map(\.verdict), concluded.photos.map(\.verdict))
    }

    func testPhotosAddedAfterwardsKeepTheirDecision() throws {
        let root = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(root: root)
        var session = event()
        let id = UUID()
        try store.save(session)
        try store.saveVersion(id, of: session)
        session.photos.append(EventClocksTests.photo("NOVA", 5000, camera: "Canon EOS 5D Mark III", verdict: .reject))
        _ = session.apply(try XCTUnwrap(store.loadVersion(id, of: session.id)))
        XCTAssertEqual(session.photos.last?.decision?.verdict, .reject)
        XCTAssertEqual(session.photos.count, 121)
    }

    func testAMissingOrBrokenVersionIsSaidNotInvented() throws {
        let root = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(root: root), session = event()
        try store.save(session)
        XCTAssertNil(store.loadVersion(UUID(), of: session.id))
        let id = UUID()
        try store.saveVersion(id, of: session)
        let file = store.folder(for: session.id).appendingPathComponent("versions/\(id.uuidString).json")
        try Data("{}".utf8).write(to: file)
        XCTAssertNil(store.loadVersion(id, of: session.id))
        store.deleteVersion(id, of: session.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTheConclusionIsSavedWithTheEvent() throws {
        let root = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        var session = event()
        var conclusion = EventConclusion(versions: [])
        _ = conclusion.add(.init(of: session.summary, date: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        session.conclusion = conclusion
        try SessionStore(root: root).save(session)
        let opened = SessionStore(root: root).loadIndex().first
        XCTAssertEqual(opened?.conclusion, conclusion)
        XCTAssertEqual(opened?.isConcluded, true)
        // Um evento salvo por uma versão antiga não tem nada disso.
        let old = try DataCoding.decoder().decode(EventConclusion.self, from: Data("{}".utf8))
        XCTAssertFalse(old.isLocked)
    }
}
