@testable import PhotoEditorCore
import PhotoEditorModel
import XCTest

final class EventFilterTests: XCTestCase {
    private func photo(_ id: String, _ decision: CullDecision?, override: Verdict? = nil) -> SessionPhoto {
        let analysis = PhotoAnalysis(id: id, sharpness: 100, exposure: ExposureStats(meanLuma: 0.4, highlightClip: 0, shadowClip: 0))
        return SessionPhoto(id: id, analysis: decision == nil ? nil : analysis, decision: decision, override: override)
    }

    private var photos: [SessionPhoto] {
        [
            photo("a", CullDecision(verdict: .keep)),
            photo("b", CullDecision(verdict: .reject, rejectReasons: [.duplicate])),
            photo("c", CullDecision(verdict: .reject, rejectReasons: [.duplicate]), override: .keep),
            photo("d", CullDecision(verdict: .keep, flags: [.eyesClosed]), override: .reject),
            photo("e", nil)
        ]
    }

    private func names(_ filter: EventFilter) -> String {
        photos.filter(filter.matches).map(\.id).joined()
    }

    func testShowsOnlyWhatWasAnalyzed() {
        XCTAssertEqual(names(EventFilter()), "abcd")
        XCTAssertEqual(names(EventFilter(show: .kept)), "ac")
        XCTAssertEqual(names(EventFilter(show: .rejected)), "bd")
        XCTAssertEqual(names(EventFilter(onlyToReview: true)), "ab")
        XCTAssertEqual(names(EventFilter(reason: .duplicate)), "bc")
        XCTAssertEqual(names(EventFilter(show: .rejected, reason: .eyesClosed)), "d")
    }

    /// O número ao lado de cada filtro é o de fotos que ele mostra.
    func testCountsMatchWhatIsShown() {
        var session = ImportSession(eventName: "Festa", folderPath: "/tmp/festa", profileID: UUID(), eventDate: Date())
        session.photos = photos
        session.refreshSummary()
        for show in EventFilter.Show.allCases {
            XCTAssertEqual(show.count(in: session.summary), names(EventFilter(show: show)).count, show.label)
        }
        for reason in CullReason.allCases {
            XCTAssertEqual(session.summary.count(of: reason), names(EventFilter(reason: reason)).count, reason.label)
        }
        XCTAssertEqual(session.summary.toReview, names(EventFilter(onlyToReview: true)).count)
    }

    func testOnlyPhotoOfTheMoment() {
        var decision = CullDecision(verdict: .keep, flags: [.blurry, .underexposed])
        decision.isOnlyOfMoment = true
        let only = photo("f", decision), reviewed = photo("g", decision, override: .keep)
        let filter = EventFilter(onlyOfMoment: true)
        XCTAssertEqual((photos + [only, reviewed]).filter(filter.matches).map(\.id), ["f", "g"])
        XCTAssertEqual(EventSummary(photos + [only, reviewed]).onlyOfMoment, 2)
        XCTAssertTrue(filter.isNarrowed)
        XCTAssertNil(filter.scope)
        XCTAssertEqual(filter.narrowing, "as únicas do momento")
        XCTAssertEqual(only.note, "Única do momento")
        XCTAssertEqual(only.reasonText, "Desfocada e escura, mas é a única do momento")
        XCTAssertNil(reviewed.note, "você já decidiu")
    }

    func testReviewOpensTheSamePhotos() {
        let all = photos
        for show in EventFilter.Show.allCases {
            for onlyToReview in [false, true] {
                let filter = EventFilter(show: show, onlyToReview: onlyToReview)
                guard let scope = filter.scope else { continue }
                XCTAssertEqual(all.filter { $0.analysis != nil && scope.matches($0) }.map(\.id), all.filter(filter.matches).map(\.id), "\(show) \(onlyToReview)")
            }
        }
        XCTAssertNil(EventFilter(show: .rejected, onlyToReview: true).scope)
        XCTAssertNil(EventFilter(reason: .duplicate).scope)
    }

    func testFilterInWords() {
        XCTAssertNil(EventFilter(show: .kept).narrowing)
        XCTAssertFalse(EventFilter(show: .kept).isNarrowed)
        XCTAssertEqual(EventFilter(reason: .duplicate, onlyToReview: true).narrowing, "as que faltam revisar, repetidas")
    }

    @MainActor
    func testGridAsksForTheRightReview() async throws {
        let stage = try Stage()
        let id = UUID(), visible = ["a", "b", "c", "d"]
        var selection = GridSelection()
        selection.select("b")
        stage.model.requestReview(id, filter: EventFilter(), visible: visible, selection: selection)
        XCTAssertEqual(stage.model.reviewRequests[id]?.scope, .all)
        XCTAssertEqual(stage.model.reviewRequests[id]?.startID, "b")

        selection.select("d", .toggle, in: visible)
        stage.model.requestReview(id, filter: EventFilter(), visible: visible, selection: selection)
        XCTAssertEqual(stage.model.reviewRequests[id]?.scope, .chosen)
        XCTAssertEqual(stage.model.reviewRequests[id]?.chosen, ["b", "d"], "várias escolhidas: só elas")

        selection.select("c")
        stage.model.requestReview(id, filter: EventFilter(reason: .duplicate), visible: ["b", "c"], selection: selection)
        XCTAssertEqual(stage.model.reviewRequests[id]?.chosen, ["b", "c"], "um motivo no filtro: as que ele mostra")
        XCTAssertEqual(stage.model.reviewRequests[id]?.startID, "c")
    }
}
