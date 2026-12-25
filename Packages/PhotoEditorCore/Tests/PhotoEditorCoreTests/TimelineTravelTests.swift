import XCTest
@testable import PhotoEditorCore

final class TimelineTravelTests: XCTestCase {
    func testTheLensCoversWhatIsInView() {
        let lens = TimelineLens.frame(from: 0.25, to: 0.5, width: 1000, minimum: 22)
        XCTAssertEqual(lens.x, 250, accuracy: 0.001)
        XCTAssertEqual(lens.width, 250, accuracy: 0.001)
    }

    func testTheLensNeverGetsTooThinNorLeavesTheLine() {
        let middle = TimelineLens.frame(from: 0.5, to: 0.501, width: 1000, minimum: 22)
        XCTAssertEqual(middle.width, 22)
        XCTAssertEqual(middle.x + middle.width / 2, 500.5, accuracy: 0.001)
        let start = TimelineLens.frame(from: 0, to: 0.001, width: 1000, minimum: 22)
        XCTAssertEqual(start.x, 0)
        let end = TimelineLens.frame(from: 0.999, to: 1, width: 1000, minimum: 22)
        XCTAssertEqual(end.x + end.width, 1000, accuracy: 0.001)
        // Todas as fotos à vista: a lente é a linha inteira.
        let all = TimelineLens.frame(from: 0, to: 1, width: 300, minimum: 22)
        XCTAssertEqual(all.x, 0)
        XCTAssertEqual(all.width, 300)
        XCTAssertEqual(TimelineLens.frame(from: 0, to: 1, width: 0, minimum: 22).width, 0)
    }

    func testScrollingTravelsThroughTheDay() {
        var travel = TimelineTravel()
        // 3.000 fotos: a grade tem quase 100 mil pontos, e 200 pontos de rolagem passam um décimo do dia.
        let first = travel.scroll(100, from: 0.3, width: 1000, content: 96_000, at: 10)
        XCTAssertEqual(first, 0.35, accuracy: 0.0001)
        // Enquanto rola, conta de onde estava, e não de onde a grade diz que está.
        XCTAssertEqual(travel.scroll(100, from: 0.31, width: 1000, content: 96_000, at: 10.02), 0.4, accuracy: 0.0001)
        XCTAssertEqual(travel.scroll(-200, from: 0.36, width: 1000, content: 96_000, at: 10.04), 0.3, accuracy: 0.0001)
    }

    func testANewScrollStartsWhereTheGridIs() {
        var travel = TimelineTravel()
        _ = travel.scroll(100, from: 0.3, width: 1000, content: 96_000, at: 10)
        XCTAssertEqual(travel.scroll(0, from: 0.8, width: 1000, content: 96_000, at: 11), 0.8)
    }

    func testASmallEventScrollsLikeThePhotos() {
        var travel = TimelineTravel()
        // 2.000 pontos de grade em 1.000 de linha: rolar 200 pontos anda um décimo, como nas fotos.
        XCTAssertEqual(travel.scroll(200, from: 0, width: 1000, content: 2000, at: 1), 0.1, accuracy: 0.0001)
        XCTAssertEqual(travel.scroll(200, from: 0, width: 1000, content: 500, at: 5), 0.4, accuracy: 0.0001)
    }

    func testStopsAtTheEnds() {
        var travel = TimelineTravel()
        XCTAssertEqual(travel.scroll(-500, from: 0.1, width: 1000, content: 96_000, at: 1), 0)
        XCTAssertEqual(travel.scroll(100, from: 0.1, width: 1000, content: 96_000, at: 1.1), 0.05, accuracy: 0.0001)
        XCTAssertEqual(travel.scroll(9000, from: 0.1, width: 1000, content: 96_000, at: 1.2), 1)
    }

    func testAHugeBurstDoesNotFlattenTheDay() {
        let usual = (0..<99).map { TimelineBar(kept: 4 + $0 % 5) }
        XCTAssertEqual(EventTimeline.peak(usual), 8)
        XCTAssertEqual(EventTimeline.peak(usual + [TimelineBar(kept: 12)]), 8)
        // Uma rajada muito maior ainda se destaca.
        XCTAssertEqual(EventTimeline.peak(usual + [TimelineBar(kept: 60)]), 20)
        XCTAssertEqual(EventTimeline.peak([]), 0)
        XCTAssertEqual(EventTimeline.peak([TimelineBar(rejected: 1), TimelineBar()]), 1)
    }
}
