import Foundation
import XCTest
@testable import PhotoEditorCore

/// O trabalho em segundo plano nunca desfaz o que você decidiu enquanto ele rodava.
final class EventChangesTests: XCTestCase {
    private func event(_ count: Int = 6) -> ImportSession {
        let photos = (0..<count).map { index -> SessionPhoto in
            let id = "IMG_\(index).CR2"
            let plan = EditPlan(presetID: "p", settings: DevelopSettings(values: ["Exposure2012": "+0.10"]), source: .preset)
            return SessionPhoto(id: id, analysis: Fixtures.photo(id, camera: "Canon EOS 6D"), decision: CullDecision(verdict: index % 2 == 0 ? .keep : .reject, rejectReasons: index % 2 == 0 ? [] : [.blurry], score: Double(index) / 10), plan: plan)
        }
        return ImportSession(eventName: "Culto", folderPath: "/tmp/culto", profileID: UUID(), eventDate: Date(), status: .ready, photos: photos)
    }

    func testEditingAPhotoKeepsTheCountsRight() {
        var event = event(40)
        let before = event.editPhotos(["IMG_1.CR2", "IMG_2.CR2", "IMG_38.CR2"]) { $0.override = $0.id == "IMG_1.CR2" ? .keep : .reject }
        XCTAssertEqual(before.count, 3)
        XCTAssertNil(before[0].override)
        XCTAssertEqual(event.summary, EventSummary(event.photos))
        XCTAssertEqual(event.summary.reviewed, 3)
        XCTAssertEqual(event.summary.cover, "IMG_36.CR2", "a capa rejeitada dá lugar à próxima")
        // Desfazer.
        for photo in before { event.editPhotos([photo.id]) { $0 = photo } }
        XCTAssertEqual(event.photos, self.event(40).photos.enumerated().map { event.photos[$0.offset] })
        XCTAssertEqual(event.summary, EventSummary(event.photos))
        XCTAssertEqual(event.summary.reviewed, 0)
    }

    /// Sem contar tudo de novo a cada decisão, o resultado é o mesmo.
    func testCountsAndCoverMatchAFullRecountAfterAnyDecisions() {
        var event = event(60)
        for index in event.photos.indices {
            event.photos[index].decision?.score = Double(index % 7) / 10
            event.photos[index].decision?.isHighlight = index % 11 == 0
        }
        event.photos[4].analysis = nil
        event.refreshSummary()
        var random = SplitMix64(seed: 7)
        for _ in 0..<300 {
            let count = [1, 1, 1, 5, 30].randomElement(using: &random)!
            let ids = Set((0..<count).map { _ in "IMG_\(Int.random(in: 0..<60, using: &random)).CR2" })
            let verdict = [Verdict.keep, .reject, nil].randomElement(using: &random)!
            event.editPhotos(ids) { $0.override = verdict }
            XCTAssertEqual(event.summary, EventSummary(event.photos))
        }
        event.editPhotos(Set(event.photos.map(\.id))) { $0.override = .reject }
        XCTAssertEqual(event.summary, EventSummary(event.photos))
        event.editPhotos(["IMG_9.CR2"]) { $0.override = .keep }
        XCTAssertEqual(event.summary.cover, "IMG_9.CR2", "a única mantida")
    }

    func testDecisionsMadeDuringTheCalculationStay() {
        var live = event()
        var background = live
        for index in background.photos.indices { background.photos[index].decision = CullDecision(verdict: .reject, rejectReasons: [.duplicate]) }
        // Enquanto calculava, você manteve uma e escolheu outra versão em outra.
        live.editPhotos(["IMG_0.CR2"]) { $0.override = .keep }
        live.merge(decided: background.photos)
        XCTAssertEqual(live.photos[0].verdict, .keep)
        XCTAssertEqual(live.photos[2].verdict, .reject)
        XCTAssertEqual(live.photos[2].plan, background.photos[2].plan)
        XCTAssertEqual(live.summary, EventSummary(live.photos))
        // Fotos que chegaram depois não somem.
        live.addPhotos(["NOVA.CR2", "IMG_0.CR2"])
        live.merge(decided: background.photos)
        XCTAssertEqual(live.photos.count, 7)
    }

    func testRatingsFromLightroomOnlyEnterWhereYouDidNotDecide() {
        var live = event()
        let before = live.photos
        var after = before
        for index in 0..<3 {
            after[index].override = .reject
            after[index].recordWritten(WrittenSidecar(develop: [:], rating: -1, label: nil, keywords: [], hash: "h\(index)"))
        }
        live.editPhotos(["IMG_1.CR2"]) { $0.override = .keep }
        let found = live.merge(written: after, startedFrom: before)
        XCTAssertEqual(found.map(\.photoID), ["IMG_0.CR2", "IMG_2.CR2"])
        XCTAssertEqual(live.photos.prefix(3).map(\.verdict), [.reject, .keep, .reject])
        XCTAssertEqual(live.photos[1].written?.hash, "h1", "o que está no disco é registrado mesmo assim")
    }

    func testAnalyzingAgainKeepsWhatIsThereUntilTheNewOneArrives() {
        var event = event()
        event.requestAnalysis { _ in true }
        XCTAssertEqual(event.summary.waiting, 6)
        XCTAssertEqual(event.summary.analyzed, 6)
        XCTAssertNotNil(event.photos[0].decision)
        var new = event.photos[0].analysis!
        new.sharpness = 77
        event.merge(analyses: ["IMG_0.CR2": new], errors: ["IMG_1.CR2": "não leu"])
        XCTAssertEqual(event.photos[0].analysis?.sharpness, 77)
        XCTAssertNotNil(event.photos[1].analysis, "a análise antiga não se perde por causa de um erro")
        XCTAssertNil(event.photos[1].error)
        XCTAssertEqual(event.summary.waiting, 4)
    }

    func testMarkingAllAsReviewedDoesNotTeach() {
        var event = event()
        event.editPhotos(["IMG_0.CR2"]) { $0.override = .reject }
        let before = event.markRestReviewed()
        XCTAssertEqual(before.count, 5)
        XCTAssertEqual(event.summary.toReview, 0)
        XCTAssertEqual(event.photos.filter(\.isReviewedByHand).map(\.id), ["IMG_0.CR2"])
        XCTAssertEqual(event.photos[1].verdict, .reject)
        XCTAssertEqual(event.photos[2].verdict, .keep)
    }
}
