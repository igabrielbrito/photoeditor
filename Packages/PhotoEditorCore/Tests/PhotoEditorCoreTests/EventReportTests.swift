import XCTest
@testable import PhotoEditorCore

final class EventReportTests: XCTestCase {
    private let mark = "Canon EOS 5D Mark III", r6 = "Canon EOS R6 Mark II"

    private func face(_ width: Double, _ x: Double = 0.3) -> FaceInfo { FaceInfo(bounds: NormalizedRect(x: x, y: 0.4, width: width, height: width * 1.4)) }

    /// 100 fotos de cada um; o segundo faz muitos rostos de perto e perde mais por foco.
    private func event() -> [SessionPhoto] {
        var photos: [SessionPhoto] = []
        for index in 0..<100 {
            var a = EventClocksTests.photo("A\(index)", Double(index) * 20, camera: mark, verdict: index % 5 == 0 ? .reject : .keep, highlight: index % 10 == 1)
            a.analysis?.faces = index % 2 == 0 ? [] : [face(0.05)]
            a.decision?.rejectReasons = index % 5 == 0 ? [.eyesClosed] : []
            var b = EventClocksTests.photo("B\(index)", Double(index) * 20 + 7, camera: r6, verdict: index % 2 == 0 ? .reject : .keep)
            b.analysis?.faces = [face(0.25)]
            b.decision?.rejectReasons = index % 2 == 0 ? [.missedFocus] : []
            photos += [a, b]
        }
        return photos
    }

    func testEachPhotographerGetsTheirNumbers() throws {
        let report = EventReport(event(), edited: ["A1", "A2", "B1"])
        XCTAssertEqual(report.photos, 200)
        XCTAssertEqual(report.kept, 130)
        XCTAssertEqual(report.rejected, 70)
        XCTAssertEqual(report.highlights, 10)
        XCTAssertEqual(report.edited, 3)
        XCTAssertEqual(report.photographers.map(\.camera.model), [mark, r6], "quem mais aproveitou vem antes")
        let first = report.photographers[0], second = report.photographers[1]
        XCTAssertEqual([first.photos, first.kept, first.highlights, first.edited], [100, 80, 10, 2])
        XCTAssertEqual([second.photos, second.kept, second.highlights, second.edited], [100, 50, 0, 1])
        XCTAssertEqual(first.usage, 0.8)
        XCTAssertEqual(first.reasons, [EventReport.ReasonCount(reason: .eyesClosed, count: 20)])
        XCTAssertEqual(first.first, EventClocksTests.start)
        XCTAssertEqual(first.last, EventClocksTests.start.addingTimeInterval(1980))
        XCTAssertEqual(try XCTUnwrap(first.pace), 3.03, accuracy: 0.01)
        XCTAssertEqual(first.best.count, 5)
        XCTAssertTrue(first.best.allSatisfy { $0.hasPrefix("A") })
    }

    func testHabitsOnlyShowWhatIsClearlyDifferent() throws {
        let report = EventReport(event())
        let first = report.photographers[0], second = report.photographers[1]
        XCTAssertEqual(Set(second.habits.map(\.kind)), [.closeUps, .focus])
        XCTAssertEqual(Set(first.habits.map(\.kind)), [.scenes, .expressions])
        let closeUps = try XCTUnwrap(second.habits.first { $0.kind == .closeUps })
        XCTAssertEqual(closeUps.share, 1)
        XCTAssertEqual(closeUps.others, 0)
        // Quem fez pouca coisa não tem costume, e quem fotografou só também não.
        let few = EventReport(Array(event().prefix(40)))
        XCTAssertTrue(few.photographers.allSatisfy(\.habits.isEmpty))
        XCTAssertEqual(EventReport(event().filter { $0.id.hasPrefix("A") }).photographers.map(\.habits.count), [0])
    }

    func testYourReviewCountsAgainstTheApp() {
        var photos = event()
        photos[0].override = .reject      // concordou
        photos[2].override = .reject      // discordou
        photos[4].override = .keep        // concordou, mas marcou em bloco
        photos[4].reviewedInBulk = true
        let report = EventReport(photos)
        XCTAssertEqual(report.reviewed, 2)
        XCTAssertEqual(report.agreed, 1)
    }

    func testThePhotosStillBeingAnalysedStayOut() {
        XCTAssertEqual(EventReport(event() + [SessionPhoto(id: "NOVA")]).photos, 200)
        let empty = EventReport([])
        XCTAssertEqual(empty.photographers, [])
        XCTAssertEqual(empty.usage, 0)
    }

    // MARK: - Vários eventos

    func testEventsAddUpByNameEvenWithAnotherCamera() {
        var first = EventClocksTests.event(event()), second = EventClocksTests.event(event().filter { $0.id.hasPrefix("A") })
        let a = CameraIdentity(model: mark).primaryKey!, b = CameraIdentity(model: r6).primaryKey!
        first.photographers = [a: "Ana", b: "Bia"]
        second.photographers = [a: "bia"]
        let totals = PhotographerTotal.sum([first, second]) { camera, session in session.photographers[camera.primaryKey ?? ""] ?? camera.model ?? "?" }
        XCTAssertEqual(totals.map(\.name), ["Bia", "Ana"])
        XCTAssertEqual(totals.map(\.events), [2, 1])
        XCTAssertEqual(totals.map(\.photos), [200, 100])
        XCTAssertEqual(totals.map(\.kept), [130, 80])
        XCTAssertEqual(totals[0].cameras.count, 2)
    }

    func testEventsWithoutTheCountStayOutUntilTheyAreOpened() {
        var old = EventClocksTests.event(event())
        for index in old.summary.cameras.indices { old.summary.cameras[index].kept = nil }
        XCTAssertEqual(PhotographerTotal.sum([old]) { camera, _ in camera.model ?? "?" }, [])
        XCTAssertTrue(old.summary.lacksCameraResults)
    }
}
