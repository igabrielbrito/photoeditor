import Foundation
import XCTest
@testable import PhotoEditorCore
@testable import PhotoEditorModel

/// A bancada de "Acertar Relógios", sem a tela.
final class ClockBenchTests: XCTestCase {
    private static let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private static let main = "model:Canon EOS 5D Mark III", second = "model:Canon EOS 6D", third = "model:Canon EOS R6"

    private func photo(_ id: String, _ seconds: Double?, model: String) -> SessionPhoto {
        var analysis = PhotoAnalysis(id: id, captureDate: seconds.map { Self.start.addingTimeInterval($0) }, cameraModel: model, sharpness: 300, exposure: ExposureStats(meanLuma: 0.3, highlightClip: 0, shadowClip: 0))
        analysis.cameraSerial = nil
        return SessionPhoto(id: id, analysis: analysis)
    }

    /// Duas câmeras no mesmo culto. A segunda está 90 segundos adiantada.
    private func event(third: Bool = false) -> ImportSession {
        var photos = (0..<20).map { photo("A\($0)", Double($0) * 60, model: "Canon EOS 5D Mark III") }
        photos += (0..<15).map { photo("B\($0)", Double($0) * 60 + 90, model: "Canon EOS 6D") }
        if third { photos += (0..<5).map { photo("C\($0)", Double($0) * 60 - 3600, model: "Canon EOS R6") } }
        photos.append(photo("sem hora", nil, model: "Canon EOS 6D"))
        return ImportSession(eventName: "Culto", folderPath: "/tmp/x", profileID: UUID(), eventDate: Self.start, status: .ready, photos: photos)
    }

    func testTheCameraWithMorePhotosHasTheRightClock() throws {
        let bench = try XCTUnwrap(ClockBench(event(third: true)))
        XCTAssertEqual(bench.cameras.map(\.id), [Self.main, Self.second, Self.third])
        XCTAssertEqual(bench.cameras.map(\.shots.count), [20, 15, 5], "sem hora não ajuda")
        XCTAssertEqual(bench.reference, Self.main)
        XCTAssertEqual(bench.other, Self.second)
        XCTAssertEqual(bench.referenceShot.id, "A10")
        XCTAssertEqual(bench.otherShot.id, "B8", "a mais perto daquela hora (570 e 600)")
        var one = event()
        one.photos.removeAll { $0.id.hasPrefix("B") }
        XCTAssertNil(ClockBench(one))
    }

    func testMatchingTheSameMoment() throws {
        var bench = try XCTUnwrap(ClockBench(event()))
        bench.selectReference(4)
        XCTAssertEqual(bench.otherShot.id, "B2")
        // A pessoa acha o mesmo momento na outra câmera.
        bench.selectOther(4)
        XCTAssertEqual(bench.referenceShot.id, "A4", "a referência não sai do lugar")
        XCTAssertFalse(bench.isSameMoment)
        bench.match()
        XCTAssertTrue(bench.isSameMoment)
        XCTAssertEqual(bench.difference, -90)
        XCTAssertEqual(bench.clocks, [Self.second: -90])
        XCTAssertEqual(Format.clock(bench.difference), "1 min 30 s adiantado")
        // Agora as duas andam juntas.
        bench.selectReference(12)
        XCTAssertEqual(bench.otherShot.id, "B12")
        XCTAssertTrue(bench.isSameMoment)
        bench.selectReference(900)
        XCTAssertEqual(bench.referenceShot.id, "A19")
        XCTAssertEqual(bench.otherShot.id, "B14", "a última dela")
        bench.reset()
        XCTAssertEqual(bench.clocks, [:])
        XCTAssertEqual(Format.clock(bench.difference), "certo")
    }

    func testFineTuning() throws {
        var bench = try XCTUnwrap(ClockBench(event()))
        bench.selectReference(5)
        bench.set(difference: -88)
        bench.nudge(by: -1)
        XCTAssertEqual(bench.difference, -89)
        bench.nudge(by: -1)
        XCTAssertEqual(bench.difference, -90)
        XCTAssertEqual(bench.otherShot.id, "B5")
        XCTAssertTrue(bench.isSameMoment)
        bench.nudge(by: 90)
        XCTAssertEqual(bench.clocks, [:], "zero não é um acerto")
    }

    func testChangingWhichClockIsRight() throws {
        var event = event(third: true)
        event.setClocks([Self.second: -90, Self.third: 3600])
        var bench = try XCTUnwrap(ClockBench(event))
        XCTAssertEqual(bench.reference, Self.main)
        bench.choose(other: Self.third)
        XCTAssertEqual(bench.difference, 3600)
        XCTAssertEqual(Format.clock(bench.difference), "1 h atrasado")
        bench.choose(other: Self.main)
        XCTAssertEqual(bench.other, Self.third, "a referência não se compara com ela mesma")
        // A hora certa é a da segunda: as três continuam acertadas entre si.
        bench.choose(reference: Self.second)
        XCTAssertEqual(bench.clocks, [Self.main: 90, Self.third: 3690])
        XCTAssertEqual(bench.other, Self.third)
        bench.choose(reference: Self.third)
        XCTAssertEqual(bench.other, Self.second, "troca as duas de lugar")
        XCTAssertEqual(bench.clocks, [Self.main: -3600, Self.second: -3690])
    }

    func testReopeningShowsWhatWasSet() throws {
        var event = event()
        event.setClocks([Self.second: -90])
        let bench = try XCTUnwrap(ClockBench(event))
        XCTAssertEqual(bench.difference, -90)
        XCTAssertTrue(bench.isSameMoment)
        XCTAssertEqual(bench.referenceShot.id, "A10")
        XCTAssertEqual(bench.otherShot.id, "B10")
    }

    func testASuggestedPair() throws {
        var bench = try XCTUnwrap(ClockBench(event()))
        bench.select(ClockMatcher.Pair(reference: "A3", other: "B3", distance: 0.1))
        XCTAssertEqual([bench.referenceShot.id, bench.otherShot.id], ["A3", "B3"])
        bench.select(ClockMatcher.Pair(reference: "A9", other: "não existe", distance: 0.1))
        XCTAssertEqual([bench.referenceShot.id, bench.otherShot.id], ["A3", "B3"])
        bench.set(difference: -90)
        XCTAssertTrue(bench.isSameMoment)
    }

    func testTheWordsForADifference() {
        XCTAssertEqual(Format.clock(0.3), "certo")
        XCTAssertEqual(Format.clock(45), "45 s atrasado")
        XCTAssertEqual(Format.clock(-3 * 3600), "3 h adiantado")
        XCTAssertEqual(Format.clock(-(3600 + 62)), "1 h 1 min 2 s adiantado")
        XCTAssertEqual(Format.span(86_400), "1 dia")
        XCTAssertEqual(Format.span(3 * 86_400 + 4 * 3600), "3 dias 4 h")
    }

    // MARK: - Próximo passo

    func testTheNextStep() {
        var event = event()
        XCTAssertNil(event.nextStep, "nada foi escolhido ainda")
        for index in event.photos.indices { event.photos[index].decision = CullDecision(verdict: .keep) }
        event.refreshSummary()
        XCTAssertEqual(event.nextStep, .review(36))
        for index in event.photos.indices { event.photos[index].override = .keep }
        event.refreshSummary()
        XCTAssertEqual(event.nextStep, .lightroom)
        event.sidecarsUpdatedAt = Date()
        event.openedInLightroomAt = Date().addingTimeInterval(-60)
        XCTAssertEqual(event.nextStep, .lightroom, "você decidiu mais coisas depois de abrir")
        event.openedInLightroomAt = Date().addingTimeInterval(60)
        XCTAssertEqual(event.nextStep, .conclude)
        event.status = .analyzing
        XCTAssertNil(event.nextStep)
        event.status = .ready
        event.conclusion = EventConclusion(versions: [.init(of: event.summary)])
        XCTAssertEqual(event.nextStep, .done)
        event.conclusion?.reopen()
        XCTAssertEqual(event.nextStep, .conclude)
    }
}
