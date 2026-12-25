import XCTest
@testable import PhotoEditorCore

final class EventTimelineTests: XCTestCase {
    private let start = EventClocksTests.start
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: -3 * 3600)!
        return calendar
    }

    private func dates(_ seconds: [Double]) -> [Date] { seconds.map { start.addingTimeInterval($0) } }

    // MARK: - Eixo

    func testOnePhotoPerMinuteFillsTheAxisEvenly() throws {
        let axis = try XCTUnwrap(TimelineAxis(dates((0...60).map { Double($0) * 60 })))
        XCTAssertEqual(axis.position(of: start), 0)
        XCTAssertEqual(axis.position(of: start.addingTimeInterval(1800)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(axis.position(of: start.addingTimeInterval(3600)), 1, accuracy: 1e-9)
        XCTAssertTrue(axis.pauses.isEmpty)
        XCTAssertEqual(axis.position(of: start.addingTimeInterval(-500)), 0)
        XCTAssertEqual(axis.position(of: start.addingTimeInterval(99_999)), 1)
    }

    func testALongPauseDoesNotTakeOverTheAxis() throws {
        // Duas horas de culto, quatro horas de intervalo, mais duas horas.
        let morning = (0..<240).map { Double($0) * 30 }, evening = morning.map { $0 + 6 * 3600 }
        let axis = try XCTUnwrap(TimelineAxis(dates(morning + evening)))
        XCTAssertEqual(axis.pauses.count, 1)
        XCTAssertEqual(axis.pauses[0], 0.5, accuracy: 0.01)
        let gap = axis.position(of: start.addingTimeInterval(evening[0])) - axis.position(of: start.addingTimeInterval(morning[239]))
        XCTAssertLessThan(gap, 0.06)
        XCTAssertGreaterThan(gap, 0.01, "a pausa continua visível")
    }

    func testPositionAndDateAreInverse() throws {
        let axis = try XCTUnwrap(TimelineAxis(dates([0, 4, 9, 60, 61, 4000, 4010, 4300, 90_000, 90_050])))
        var last = -1.0
        for step in 0...200 {
            let position = Double(step) / 200
            let date = axis.date(at: position)
            XCTAssertEqual(axis.position(of: date), position, accuracy: 1e-6)
            XCTAssertGreaterThan(date.timeIntervalSinceReferenceDate, last)
            last = date.timeIntervalSinceReferenceDate
        }
    }

    func testTheSameInstantHasNoTimeline() {
        XCTAssertNil(TimelineAxis([]))
        XCTAssertNil(TimelineAxis(dates([5])))
        XCTAssertNil(TimelineAxis(dates([5, 5, 5])))
    }

    func testHoursAreRoundAndNeverTouch() throws {
        let evening = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 22, minute: 7))!
        // Passa da meia-noite, com uma pausa no meio.
        let photos = (0..<400).map { evening.addingTimeInterval(Double($0) * 20 + ($0 > 200 ? 5400 : 0)) }
        let axis = try XCTUnwrap(TimelineAxis(photos))
        for spacing in [0.03, 0.06, 0.12] {
            let marks = axis.marks(spacing: spacing, calendar: calendar)
            XCTAssertGreaterThan(marks.count, 1)
            for (mark, next) in zip(marks, marks.dropFirst()) { XCTAssertGreaterThanOrEqual(next.position - mark.position, spacing) }
            for mark in marks { XCTAssertEqual(calendar.component(.second, from: mark.date), 0) }
            XCTAssertEqual(marks.filter(\.startsDay).count, 1, "meia-noite aparece uma vez")
        }
    }

    // MARK: - Barras

    private func timeline(_ photos: [SessionPhoto], isShown: (SessionPhoto) -> Bool = { _ in true }) throws -> EventTimeline {
        var session = EventClocksTests.event(photos)
        session.applyClocks()
        return try XCTUnwrap(EventTimeline(session.photos, isShown: isShown))
    }

    private func day(_ count: Int) -> [SessionPhoto] {
        (0..<count).map { index in
            var photo = EventClocksTests.photo("P\(index)", Double(index) * 30, camera: index % 3 == 0 ? "Canon EOS R6 Mark II" : "Canon EOS 5D Mark III", verdict: index % 4 == 0 ? .reject : .keep)
            if index < count / 2 { photo.override = photo.verdict }
            return photo
        }
    }

    func testBarsCountEveryPhotoOnce() throws {
        let line = try timeline(day(120)) { $0.verdict == .keep }
        for count in [1, 7, 40, 300] {
            let bars = line.bars(count)
            XCTAssertEqual(bars.count, count)
            XCTAssertEqual(bars.reduce(0) { $0 + $1.total }, 120)
            XCTAssertEqual(bars.reduce(0) { $0 + $1.rejected }, 30)
            XCTAssertEqual(bars.reduce(0) { $0 + $1.reviewed }, 60)
            XCTAssertEqual(bars.reduce(0) { $0 + $1.shown }, 90)
        }
        XCTAssertEqual(line.bars(4).map(\.reviewedPart), [1, 1, 0, 0])
    }

    func testEachCameraHasItsOwnLane() throws {
        let line = try timeline(day(120))
        XCTAssertEqual(line.cameras.count, 2)
        XCTAssertEqual(line.cameras[0], CameraIdentity(model: "Canon EOS 5D Mark III").primaryKey, "a que tem mais fotos vem antes")
        XCTAssertEqual(line.bars(10, camera: 0).reduce(0) { $0 + $1.total }, 80)
        XCTAssertEqual(line.bars(10, camera: 1).reduce(0) { $0 + $1.total }, 40)
    }

    func testSmallMomentsStillShow() {
        XCTAssertEqual(EventTimeline.height(0, peak: 50), 0)
        XCTAssertEqual(EventTimeline.height(50, peak: 50), 1)
        XCTAssertEqual(EventTimeline.height(80, peak: 50), 1)
        XCTAssertGreaterThanOrEqual(EventTimeline.height(1, peak: 500), 0.1)
        XCTAssertGreaterThan(EventTimeline.height(25, peak: 50), 0.5)
    }

    // MARK: - Grade

    func testTheTimelineAndTheGridPointToTheSamePhoto() throws {
        let line = try timeline(day(120)) { $0.verdict == .keep }
        XCTAssertEqual(line.shownCount, 90)
        var last = -1.0
        for step in 0...178 {
            let index = Double(step) / 2
            let position = line.position(ofShown: index)
            XCTAssertGreaterThan(position, last)
            XCTAssertEqual(line.shownIndex(at: position), index, accuracy: 1e-6)
            last = position
        }
        XCTAssertEqual(line.shownIndex(at: 0), 0)
        XCTAssertEqual(line.shownIndex(at: 1), 89)
        XCTAssertEqual(line.position(ofShown: 500), line.position(ofShown: 89))
    }

    func testTheNearestPhotoIsOneThatTheGridShows() throws {
        let line = try timeline(day(120)) { $0.verdict == .keep }
        // A P40 foi rejeitada: a mais perto dela, na grade, é uma vizinha.
        let near = try XCTUnwrap(line.photo(at: line.axis.position(of: start.addingTimeInterval(40 * 30 + 4))))
        XCTAssertEqual(near.id, "P41")
        XCTAssertNil(line.shownIndex(of: "P40"))
        XCTAssertEqual(line.shownIndex(of: "P41").map { line.position(ofShown: Double($0)) }, near.position)
    }

    func testAFilterThatHidesEverythingKeepsTheTimeline() throws {
        let line = try timeline(day(120)) { _ in false }
        XCTAssertEqual(line.shownCount, 0)
        XCTAssertNil(line.photo(at: 0.5))
        XCTAssertEqual(line.position(ofShown: 3), 0)
        XCTAssertEqual(line.shownIndex(at: 0.5), 0)
        XCTAssertEqual(line.bars(10).reduce(0) { $0 + $1.total }, 120)
    }

    func testPhotosWithoutTimeStayOutOfTheTimeline() throws {
        let line = try timeline(day(20) + [EventClocksTests.photo("SEM", nil, camera: "Canon EOS 6D")])
        XCTAssertEqual(line.photos.count, 20)
    }

    // MARK: - Rolagem

    func testScrollingAndTheTimelineAgree() {
        let grid = GridScale(top: 60, row: 150, columns: 6, count: 1000)
        XCTAssertEqual(grid.visible(from: 0, height: 600), 0...21.6)
        XCTAssertEqual(grid.visible(from: 360, height: 300), 12...24)
        // Rolar para uma foto deixa ela no meio da janela.
        let content = 60 + 167 * 150.0
        let offset = grid.offset(centering: 300, height: 600, content: content)
        let visible = grid.visible(from: offset, height: 600)
        XCTAssertEqual((visible.lowerBound + visible.upperBound) / 2, 300, accuracy: 1e-6)
        XCTAssertEqual(grid.offset(centering: 0, height: 600, content: content), 0)
        XCTAssertEqual(grid.offset(centering: 1000, height: 600, content: content), content - 600)
        XCTAssertEqual(grid.offset(centering: 5, height: 6000, content: 900), 0, "tudo cabe na tela")
        // Um pulo grande que parou fora do lugar é pedido de novo; meia dúzia de pontos, não.
        XCTAssertTrue(grid.isClose(offset + 6, to: offset))
        XCTAssertFalse(grid.isClose(offset + 75, to: offset))
    }

    /// Abrir o painel tira colunas da grade: a foto escolhida fica na mesma altura da janela.
    func testAPhotoStaysPutWhenTheColumnsChange() throws {
        let wide = GridScale(top: 60, row: 150, columns: 6, count: 1000), narrow = GridScale(top: 80, row: 190, columns: 4, count: 1000)
        let content = 80 + 250 * 190.0
        for (photo, offset) in [(300, 7400.0), (317, 7400), (2, 0), (20, 0), (999, 24_500)] {
            let part = try XCTUnwrap(wide.part(of: photo, from: offset, height: 700))
            let moved = narrow.offset(placing: photo, at: part, height: 700, content: content)
            let after = try XCTUnwrap(narrow.part(of: photo, from: moved, height: 700))
            // No começo e no fim, a grade não rola além das fotos.
            if moved > 0, moved < content - 700 { XCTAssertEqual(after, part, accuracy: 1e-9) }
        }
        XCTAssertNil(wide.part(of: 400, from: 7400, height: 700), "não está à vista")
    }
}
