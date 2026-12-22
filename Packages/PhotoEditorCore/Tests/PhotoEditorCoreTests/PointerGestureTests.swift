import XCTest
@testable import PhotoEditorCore

/// Os caminhos do ponteiro que decidiam foto sem querer, e os gestos que
/// precisam continuar valendo.
final class PointerGestureTests: XCTestCase {
    private struct Point { var t, x, y: Double }
    private let width = 1440.0, height = 760.0
    private let center = (x: 720.0, y: 380.0)

    /// Um caminho de 120 pontos por segundo, acelerando e freando como a mão.
    private func path(from a: (x: Double, y: Double), to b: (x: Double, y: Double), in duration: Double, at start: Double = 0, rate: Double = 120) -> [Point] {
        let count = max(2, Int(duration * rate))
        return (0...count).map { index in
            let u = Double(index) / Double(count), eased = u * u * (3 - 2 * u)
            return Point(t: start + duration * u, x: a.x + (b.x - a.x) * eased, y: a.y + (b.y - a.y) * eased)
        }
    }

    /// O ponteiro estava parado antes de começar.
    private func rested(_ points: [Point]) -> [Point] {
        guard let first = points.first else { return points }
        return [Point(t: first.t - 0.3, x: first.x, y: first.y)] + points
    }

    /// Faz o caminho como o app faz: cada movimento e, com o ponteiro parado, o aviso.
    private func run(_ points: [Point], after gesture: PointerGesture = PointerGesture()) -> [PointerGesture.Direction] {
        var gesture = gesture, decisions: [PointerGesture.Direction] = [], settlesAt: Double?
        for point in points {
            if let due = settlesAt, due <= point.t {
                if let decision = gesture.settle().decision { decisions.append(decision) }
                settlesAt = nil
            }
            guard point.x >= 0, point.x <= width, point.y >= 0, point.y <= height else {
                gesture.cancel()
                settlesAt = nil
                continue
            }
            let update = gesture.move(x: point.x, y: point.y, at: point.t, width: width, height: height)
            if let decision = update.decision { decisions.append(decision) }
            settlesAt = update.settlesAt
        }
        if settlesAt != nil, let decision = gesture.settle().decision { decisions.append(decision) }
        return decisions
    }

    func testGoingSomewhereElseNeverDecides() {
        XCTAssertEqual(run(rested(path(from: center, to: (1390, 5), in: 0.5))), [], "até Concluir")
        XCTAssertEqual(run(rested(path(from: center, to: (1000, 5), in: 0.5))), [], "até um botão da barra")
        XCTAssertEqual(run(rested(path(from: center, to: (300, 755), in: 0.6))), [], "até a tira de miniaturas")
        XCTAssertEqual(run(rested(path(from: center, to: (1500, 400), in: 0.4))), [], "para o outro monitor")
    }

    func testEnteringTheWindowNeverDecides() {
        XCTAssertEqual(run(path(from: (0, 380), to: center, in: 0.5)), [])
        XCTAssertEqual(run(path(from: (1440, 300), to: (900, 380), in: 0.4)), [])
    }

    func testMovingTheMouseOutOfTheWaySlowlyNeverDecides() {
        XCTAssertEqual(run(rested(path(from: center, to: (920, 420), in: 0.8))), [])
        XCTAssertEqual(run(rested(path(from: center, to: (1020, 390), in: 2))), [])
        XCTAssertEqual(run(rested(path(from: center, to: (780, 385), in: 0.2))), [], "a mão só encostou")
    }

    func testAShortFastStrokeDecides() {
        XCTAssertEqual(run(rested(path(from: center, to: (920, 380), in: 0.25))), [.right])
        XCTAssertEqual(run(rested(path(from: center, to: (560, 395), in: 0.2))), [.left])
        XCTAssertEqual(run(rested(path(from: center, to: (560, 395), in: 0.2, rate: 60))), [.left], "mouse de 60 Hz")
    }

    func testTheWayBackNeverCounts() {
        let stroke = rested(path(from: center, to: (920, 380), in: 0.25))
        let end = stroke.last?.t ?? 0
        XCTAssertEqual(run(stroke + path(from: (920, 380), to: center, in: 0.4, at: end + 0.02)), [.right], "volta sem parar")
        XCTAssertEqual(run(stroke + path(from: (920, 380), to: center, in: 0.6, at: end + 0.3)), [.right], "para e volta devagar")
        XCTAssertEqual(run(stroke + path(from: (920, 380), to: center, in: 0.4, at: end + 1)), [.right], "olha a próxima foto e volta com calma")
    }

    func testAfterReturningTheOtherSideIsANormalGestureAgain() {
        let stroke = rested(path(from: center, to: (920, 380), in: 0.25))
        let back = path(from: (920, 380), to: center, in: 0.5, at: (stroke.last?.t ?? 0) + 0.3)
        let left = path(from: center, to: (520, 380), in: 0.3, at: (back.last?.t ?? 0) + 0.3)
        XCTAssertEqual(run(stroke + back + left), [.right, .left])
    }

    func testAHandThatTremblesIsStillAtRest() {
        // A mão em cima do mouse manda movimentos de 1 ou 2 pontos o tempo todo.
        let trembling = (0..<60).map { Point(t: Double($0) / 120, x: 720 + Double($0 % 3), y: 380 + Double($0 % 2)) }
        XCTAssertEqual(run(trembling + path(from: (721, 380), to: (921, 380), in: 0.25, at: 0.51)), [.right])
    }

    func testTwoStrokesInARowDecideTwice() {
        let first = rested(path(from: (500, 380), to: (690, 380), in: 0.25))
        let end = first.last?.t ?? 0
        XCTAssertEqual(run(first + path(from: (690, 380), to: (880, 385), in: 0.25, at: end + 0.4)), [.right, .right])
        XCTAssertEqual(run(first + path(from: (690, 380), to: (500, 385), in: 0.22, at: end + 0.4)), [.right, .left], "rápido, para o outro lado, é outro gesto")
    }

    /// Quem arrasta a foto com o botão apertado volta depressa para pegar a próxima.
    func testComingBackToGrabTheNextPhotoNeverDecides() {
        var dragged = PointerGesture()
        dragged.release(toward: .right)
        let spot = (x: 950.0, y: 390.0), trembling = [Point(t: 0, x: 951, y: 390), Point(t: 0.02, x: 952, y: 391)]
        let back = path(from: spot, to: center, in: 0.25, at: 0.8)
        XCTAssertEqual(run(trembling + back, after: dragged), [], "olha a próxima foto e volta depressa")
        let nudged = trembling + path(from: spot, to: (962, 390), in: 0.05, at: 0.3)
        XCTAssertEqual(run(nudged + path(from: (962, 390), to: center, in: 0.25, at: 0.8), after: dragged), [], "a mão se ajeita antes de voltar")
        let left = path(from: center, to: (520, 380), in: 0.3, at: 1.4)
        XCTAssertEqual(run(trembling + back + left, after: dragged), [.left], "depois de parar, é um gesto como os outros")
        XCTAssertEqual(run(trembling + path(from: spot, to: (1150, 390), in: 0.25, at: 0.8), after: dragged), [.right], "para o mesmo lado não é volta")
    }

    func testProgressFollowsThePointer() {
        var gesture = PointerGesture()
        _ = gesture.move(x: 720, y: 380, at: 0, width: width, height: height)
        XCTAssertEqual(gesture.move(x: 730, y: 380, at: 0.3, width: width, height: height).progress, 10 / 115.2, accuracy: 0.001)
        XCTAssertEqual(gesture.move(x: 777.6, y: 380, at: 0.35, width: width, height: height).progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(gesture.move(x: 780, y: 440, at: 0.4, width: width, height: height).progress, 0, "desviou")
    }

    // MARK: - Trackpad

    func testASwipeDecidesOnePhotoOnly() {
        var swipe = SwipeGesture(), actions: [SwipeGesture.Action] = []
        for _ in 0..<40 { if let action = swipe.scroll(dx: 12, dy: 1, inverted: false) { actions.append(action) } }
        XCTAssertEqual(actions, [.decide(.right)])
        XCTAssertEqual(swipe.progress, 0, "a foto já saiu")
    }

    func testSwipeFollowsTheFingersWithNaturalScrollingOff() {
        var natural = SwipeGesture(), classic = SwipeGesture()
        XCTAssertEqual(natural.scroll(dx: 90, dy: 0, inverted: false), .decide(.right))
        XCTAssertEqual(classic.scroll(dx: -90, dy: 0, inverted: true), .decide(.right))
    }

    func testScrollingUpAndDownOnlyWalks() {
        var swipe = SwipeGesture()
        XCTAssertNil(swipe.scroll(dx: 2, dy: -20, inverted: false))
        XCTAssertEqual(swipe.scroll(dx: 60, dy: -30, inverted: false), .step(1), "começou para baixo: não decide mais")
        XCTAssertNil(swipe.scroll(dx: 200, dy: 0, inverted: false))
        XCTAssertEqual(swipe.scroll(dx: 0, dy: 100, inverted: false), .step(-2))
    }
}
