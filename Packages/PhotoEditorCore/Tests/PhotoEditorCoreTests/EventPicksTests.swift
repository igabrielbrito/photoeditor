import XCTest
@testable import PhotoEditorCore

final class EventPicksTests: XCTestCase {
    /// Cinco momentos de dez fotos parecidas entre si, a cada dez minutos.
    private func event() -> [SessionPhoto] {
        (0..<50).map { index in
            let moment = index / 10, inMoment = index % 10
            var print = [Float](repeating: 0, count: 6)
            print[moment] = 1
            print[5] = Float(inMoment) * 0.02
            var photo = EventClocksTests.photo("P\(index)", Double(moment) * 600 + Double(inMoment) * 3, camera: "Canon EOS 5D Mark III", verdict: inMoment == 0 ? .reject : .keep, print: print)
            // Dentro do momento, a última é a melhor; o primeiro momento é o mais forte.
            photo.decision?.score = 0.5 + Double(inMoment) * 0.03 - Double(moment) * 0.02
            return photo
        }
    }

    func testOnePhotoOfEachMomentComesFirst() {
        let picks = EventPicks.choose(5, from: event())
        XCTAssertEqual(picks.ids, ["P9", "P19", "P29", "P39", "P49"])
        XCTAssertEqual(picks.moments, 5)
    }

    func testMorePhotosSpreadOverTheMoments() {
        let photos = event(), picks = EventPicks.choose(15, from: photos)
        XCTAssertEqual(picks.ids.count, 15)
        XCTAssertEqual(picks.moments, 5)
        let perMoment = Dictionary(grouping: picks.ids, by: { Int($0.dropFirst())! / 10 }).mapValues(\.count)
        XCTAssertEqual(perMoment.count, 5)
        XCTAssertLessThanOrEqual(perMoment.values.max()! - perMoment.values.min()!, 2)
        // Na ordem do evento, e nunca uma rejeitada.
        XCTAssertEqual(picks.ids, picks.ids.sorted { Int($0.dropFirst())! < Int($1.dropFirst())! })
        XCTAssertTrue(picks.ids.allSatisfy { id in photos.contains { $0.id == id && $0.verdict == .keep } })
    }

    func testYourChoicesStayAndTheRemovedOnesDoNotReturn() {
        let picks = EventPicks.choose(5, from: event(), keeping: ["P2"], without: ["P19"])
        XCTAssertTrue(picks.ids.contains("P2"))
        XCTAssertFalse(picks.ids.contains("P19"))
        XCTAssertFalse(picks.ids.contains("P9"), "o momento da P2 já tem foto")
        XCTAssertEqual(picks.ids.count, 5)
    }

    func testAskingForMoreThanThereIsGivesEverythingThatStayed() {
        XCTAssertEqual(EventPicks.choose(500, from: event()).ids.count, 45)
        XCTAssertEqual(EventPicks.choose(0, from: event()).ids, [])
        XCTAssertEqual(EventPicks.choose(5, from: []).ids, [])
    }

    func testTheSwapsComeFromTheSameMoment() {
        let others = EventPicks.alternatives(to: "P19", from: event(), without: ["P19", "P18"])
        XCTAssertEqual(others.prefix(2), ["P17", "P16"])
        XCTAssertTrue(others.allSatisfy { Int($0.dropFirst())! / 10 == 1 })
        XCTAssertFalse(others.contains("P10"), "rejeitada")
    }

    func testABigEventIsQuick() {
        let photos = (0..<3000).map { index -> SessionPhoto in
            var print = [Float](repeating: 0, count: 768)
            for i in 0..<8 { print[(index / 12 * 31 + i * 97) % 768] = 0.35 }
            return EventClocksTests.photo("P\(index)", Double(index) * 4, camera: "Canon EOS 5D Mark III", print: print)
        }
        let start = Date()
        XCTAssertEqual(EventPicks.choose(30, from: photos).ids.count, 30)
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }
}
