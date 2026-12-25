import XCTest
@testable import PhotoEditorCore

/// Os caminhos do ponteiro que decidiam foto sem querer, e os gestos que
/// precisam continuar valendo. As distâncias são as do nível mais leve, que é
/// o gesto da 0.11.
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
    private func run(_ points: [Point], after gesture: PointerGesture = PointerGesture(.veryLight)) -> [PointerGesture.Direction] {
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

    /// Com o cursor rápido nos Ajustes do Sistema, o mesmo dedo anda mais na
    /// tela: o gesto pede mais caminho, e o que era um toque não vira decisão.
    func testAFastPointerNeedsAWiderStroke() {
        XCTAssertEqual(GestureSensitivity.reach(pointerSpeed: nil), 1)
        XCTAssertEqual(GestureSensitivity.reach(pointerSpeed: 0.6875), 1, accuracy: 0.001)
        XCTAssertEqual(GestureSensitivity.reach(pointerSpeed: 3), 1.6, accuracy: 0.01)
        XCTAssertEqual(GestureSensitivity.reach(pointerSpeed: 0), 0.82, accuracy: 0.01)
        XCTAssertEqual(GestureSensitivity.reach(pointerSpeed: -1), 1, "mouse sem aceleração")

        var fast = PointerGesture(.balanced)
        fast.reach = GestureSensitivity.reach(pointerSpeed: 3)
        let usual = GestureSensitivity.balanced.pointerDistance(width: width)
        let stroke = rested(path(from: (500, 380), to: (500 + usual + 20, 380), in: 0.25))
        XCTAssertEqual(run(stroke, after: PointerGesture(.balanced)), [.right])
        XCTAssertEqual(run(stroke, after: fast), [])
        XCTAssertEqual(run(rested(path(from: (400, 380), to: (400 + usual * 1.6 + 20, 380), in: 0.3)), after: fast), [.right])
        // Numa janela estreita, o gesto ainda cabe a partir do meio.
        XCTAssertLessThanOrEqual(GestureSensitivity.veryFirm.pointerDistance(width: 900, reach: 1.6), 324)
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
        var dragged = PointerGesture(.veryLight)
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

    /// Arrastar pede menos que o gesto do ponteiro: a volta também é mais curta.
    func testTheGestureAfterDraggingWorksInEveryLevel() {
        for level in GestureSensitivity.allCases {
            var dragged = PointerGesture(level)
            dragged.release(toward: .right)
            let spot = (x: center.x + level.dragDistance(width: width) + 5, y: 380.0)
            let back = path(from: spot, to: center, in: 0.35, at: 0.5)
            let far = level.pointerDistance(width: width) + 20
            let left = path(from: center, to: (center.x - far, 380), in: far / 900, at: 1.3)
            XCTAssertEqual(run([Point(t: 0, x: spot.x, y: spot.y)] + back + left, after: dragged), [.left], "\(level)")
        }
    }

    func testProgressFollowsThePointer() {
        var gesture = PointerGesture(.veryLight)
        _ = gesture.move(x: 720, y: 380, at: 0, width: width, height: height)
        XCTAssertEqual(gesture.move(x: 730, y: 380, at: 0.3, width: width, height: height).progress, 10 / 115.2, accuracy: 0.001)
        XCTAssertEqual(gesture.move(x: 777.6, y: 380, at: 0.35, width: width, height: height).progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(gesture.move(x: 780, y: 440, at: 0.4, width: width, height: height).progress, 0, "desviou")
    }

    // MARK: - Sensibilidade

    /// "Só de eu tocar o meu dedo ela já vai como aprovada ou reprovada."
    func testATouchDoesNotDecideByDefault() {
        for distance in [20.0, 60, 100, 121, 150] {
            for duration in [0.06, 0.12, 0.2] {
                let end = (x: center.x + distance, y: center.y + distance * 0.05)
                XCTAssertEqual(run(rested(path(from: center, to: end, in: duration)), after: PointerGesture()), [], "\(distance) pontos em \(duration) s")
            }
        }
    }

    func testTheDefaultSitsBetweenTheTwoVersionsCloserToTheLightOne() {
        // Numa janela de 1.512 pontos: 605 na primeira versão, 121 na 0.11.
        let distance = GestureSensitivity.balanced.pointerDistance(width: 1512)
        XCTAssertGreaterThan(distance, 1.8 * 121)
        XCTAssertLessThan(distance, 605 / 2)
        XCTAssertEqual(GestureSensitivity.veryLight.pointerDistance(width: 1512), 120.96, accuracy: 0.01)
    }

    func testEachLevelAsksForMoreThanTheLighterOne() {
        for width in [700.0, 1100, 1512, 2560] {
            for (firmer, lighter) in zip(GestureSensitivity.allCases, GestureSensitivity.allCases.dropFirst()) {
                XCTAssertGreaterThanOrEqual(firmer.pointerDistance(width: width), lighter.pointerDistance(width: width))
                XCTAssertGreaterThan(firmer.swipeDistance, lighter.swipeDistance)
                XCTAssertGreaterThan(firmer.dragDistance(width: width), lighter.dragDistance(width: width))
                XCTAssertGreaterThan(firmer.flingDistance(width: width), lighter.flingDistance(width: width))
            }
        }
    }

    func testEveryLevelHasAStrokeThatDecidesAndOneThatDoesNot() {
        for level in GestureSensitivity.allCases {
            let distance = level.pointerDistance(width: width), start = (x: center.x - distance / 2, y: center.y)
            func stroke(_ part: Double) -> [PointerGesture.Direction] {
                run(rested(path(from: start, to: (start.x + distance * part, start.y), in: distance * part / 900)), after: PointerGesture(level))
            }
            XCTAssertEqual(stroke(1.15), [.right], "\(level)")
            XCTAssertEqual(stroke(0.85), [], "\(level)")
            // Voltar com calma não decide, em nenhum nível.
            let go = rested(path(from: start, to: (start.x + distance * 1.15, start.y), in: distance / 900))
            let back = path(from: (start.x + distance * 1.15, start.y), to: start, in: distance / 400, at: (go.last?.t ?? 0) + 0.5)
            XCTAssertEqual(run(go + back, after: PointerGesture(level)), [.right], "\(level)")
        }
    }

    func testGoingSomewhereElseNeverDecidesInAnyLevel() {
        for level in GestureSensitivity.allCases {
            for end in [(1390.0, 5.0), (1000, 5), (300, 755), (1500, 400)] {
                XCTAssertEqual(run(rested(path(from: center, to: end, in: 0.5)), after: PointerGesture(level)), [], "\(level) até \(end)")
            }
        }
    }

    func testThePhotoBarelyMovesAtTheStart() {
        XCTAssertEqual(GestureSensitivity.follow(0), 0)
        XCTAssertEqual(GestureSensitivity.follow(1), 1, accuracy: 1e-9)
        XCTAssertEqual(GestureSensitivity.follow(-3), -1, accuracy: 1e-9)
        XCTAssertLessThan(GestureSensitivity.follow(0.25), 0.15)
        XCTAssertEqual(GestureSensitivity.follow(-0.5), -GestureSensitivity.follow(0.5))
        for step in 0..<20 { XCTAssertLessThan(GestureSensitivity.follow(Double(step) / 20), GestureSensitivity.follow(Double(step + 1) / 20)) }
    }

    // MARK: - Trackpad

    /// Os dedos andam por passos iguais e soltam.
    private func swipe(_ dx: Double, _ dy: Double = 0, steps: Int, every interval: Double = 1.0 / 120, pause: Double = 0, inverted: Bool = false, _ level: GestureSensitivity = .balanced) -> PointerGesture.Direction? {
        var gesture = SwipeGesture(level), time = 0.0
        for _ in 0..<steps { time += interval; _ = gesture.scroll(dx: dx, dy: dy, inverted: inverted, at: time) }
        return gesture.release(at: time + pause)
    }

    func testASwipeDecidesWhenTheFingersLeave() {
        XCTAssertEqual(swipe(12, 1, steps: 40), .right)
        XCTAssertEqual(swipe(-12, 1, steps: 40), .left)
        XCTAssertEqual(swipe(-12, 0, steps: 40, inverted: true), .right, "com a rolagem natural desligada, a foto segue os dedos do mesmo jeito")
    }

    func testChangingYourMindBeforeLettingGoCancels() {
        var gesture = SwipeGesture()
        for step in 0..<30 { XCTAssertEqual(gesture.scroll(dx: 10, dy: 0, inverted: false, at: Double(step) * 0.01), 0) }
        XCTAssertEqual(gesture.progress, 1)
        for step in 30..<58 { _ = gesture.scroll(dx: -10, dy: 0, inverted: false, at: Double(step) * 0.01) }
        XCTAssertNil(gesture.release(at: 0.6))
    }

    func testAQuickThrowCountsAndATouchDoesNot() {
        // 70 pontos em 60 ms, soltando em movimento.
        XCTAssertEqual(swipe(10, steps: 7), .right)
        // Os mesmos 70 pontos, parando antes de soltar.
        XCTAssertNil(swipe(10, steps: 7, pause: 0.2))
        // A mão encostou: rápido, mas andou só 30 pontos.
        XCTAssertNil(swipe(10, steps: 3))
        for level in GestureSensitivity.allCases {
            let distance = level.swipeDistance
            XCTAssertEqual(swipe(distance * 1.05 / 30, steps: 30, pause: 0.2, level), .right, "\(level)")
            XCTAssertNil(swipe(distance * 0.9 / 30, steps: 30, pause: 0.2, level), "\(level)")
        }
    }

    func testScrollingUpAndDownOnlyWalks() {
        var gesture = SwipeGesture()
        XCTAssertEqual(gesture.scroll(dx: 2, dy: -20, inverted: false, at: 0), 0)
        XCTAssertEqual(gesture.scroll(dx: 60, dy: -30, inverted: false, at: 0.01), 1)
        XCTAssertEqual(gesture.scroll(dx: 200, dy: 0, inverted: false, at: 0.02), 0, "começou para baixo: não decide mais")
        XCTAssertEqual(gesture.progress, 0)
        XCTAssertEqual(gesture.scroll(dx: 0, dy: 100, inverted: false, at: 0.03), -2)
        XCTAssertNil(gesture.release(at: 0.04))
    }
}
