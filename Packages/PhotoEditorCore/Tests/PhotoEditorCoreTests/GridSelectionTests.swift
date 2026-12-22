@testable import PhotoEditorCore
import XCTest

final class GridSelectionTests: XCTestCase {
    private let order = ["a", "b", "c", "d", "e", "f"]

    func testOneClickChoosesOnePhoto() {
        var selection = GridSelection()
        selection.select("b")
        selection.select("d")
        XCTAssertEqual(selection.ids, ["d"])
        XCTAssertEqual(selection.current, "d")
    }

    func testCommandAddsAndRemoves() {
        var selection = GridSelection()
        selection.select("b")
        selection.select("d", .toggle, in: order)
        selection.select("e", .toggle, in: order)
        XCTAssertEqual(selection.ordered(in: order), ["b", "d", "e"])
        XCTAssertEqual(selection.current, "e")
        selection.select("e", .toggle, in: order)
        XCTAssertEqual(selection.ordered(in: order), ["b", "d"])
        XCTAssertEqual(selection.current, "d", "o painel mostra uma das que continuam escolhidas")
        selection.select("b", .toggle, in: order)
        selection.select("d", .toggle, in: order)
        XCTAssertTrue(selection.isEmpty)
        XCTAssertNil(selection.current)
    }

    func testShiftGoesFromTheFirstClickBothWays() {
        var selection = GridSelection()
        selection.select("c")
        selection.select("e", .extend, in: order)
        XCTAssertEqual(selection.ordered(in: order), ["c", "d", "e"])
        // Outro ⇧ conta do mesmo começo, como no Finder.
        selection.select("a", .extend, in: order)
        XCTAssertEqual(selection.ordered(in: order), ["a", "b", "c"])
        XCTAssertEqual(selection.current, "a")
    }

    func testArrowsMoveAndExtend() {
        var selection = GridSelection()
        selection.move(by: 1, in: order)
        XCTAssertEqual(selection.current, "a", "sem nenhuma escolhida, começa na primeira")
        selection.move(by: 2, in: order)
        XCTAssertEqual(selection.ids, ["c"])
        selection.move(by: 1, extending: true, in: order)
        selection.move(by: 1, extending: true, in: order)
        XCTAssertEqual(selection.ordered(in: order), ["c", "d", "e"])
        selection.move(by: -1, extending: true, in: order)
        XCTAssertEqual(selection.ordered(in: order), ["c", "d"])
        selection.move(by: 99, in: order)
        XCTAssertEqual(selection.ids, ["f"], "para na última")
    }

    func testSelectAllKeepsThePhotoInThePanel() {
        var selection = GridSelection()
        selection.select("d")
        selection.selectAll(in: order)
        XCTAssertEqual(selection.count, 6)
        XCTAssertEqual(selection.current, "d")
    }

    func testRightClickOutsideTheSelectionIsJustThatPhoto() {
        var selection = GridSelection()
        selection.select("a")
        selection.select("c", .extend, in: order)
        XCTAssertEqual(selection.including("b", in: order), ["a", "b", "c"])
        XCTAssertEqual(selection.including("f", in: order), ["f"])
    }

    /// O painel mostra as escolhidas na ordem do evento, e não na dos cliques.
    func testThePanelShowsTheChosenPhotosInOrder() {
        let photos = order.map { SessionPhoto(id: $0) }
        var selection = GridSelection()
        XCTAssertEqual(selection.photos(in: photos), [])
        selection.select("d")
        XCTAssertEqual(selection.photos(in: photos).map(\.id), ["d"])
        selection.select("b", .toggle, in: order)
        XCTAssertEqual(selection.photos(in: photos).map(\.id), ["b", "d"])
        XCTAssertEqual(selection.photos(in: []), [], "o evento ainda não foi aberto")
    }

    /// Com uma foto só (o caso de cada passo), a lista inteira não é montada.
    func testOnePhotoDoesNotNeedTheWholeList() {
        var asked = 0
        var list: [String] {
            asked += 1
            return order
        }
        var selection = GridSelection()
        selection.select("c")
        XCTAssertEqual(selection.ordered(in: list), ["c"])
        XCTAssertEqual(selection.including("c", in: list), ["c"])
        XCTAssertEqual(selection.including("a", in: list), ["a"])
        XCTAssertEqual(asked, 0)
        selection.select("d", .toggle, in: order)
        XCTAssertEqual(selection.including("d", in: list), ["c", "d"])
        XCTAssertEqual(asked, 1)
    }

    func testDecidedPhotosLeaveAndTheNextOneIsChosen() {
        var selection = GridSelection()
        selection.select("c")
        selection.refresh(from: order, to: ["a", "b", "d", "e", "f"])
        XCTAssertEqual(selection.ids, ["d"])
        // Várias de uma vez: a seguinte à última.
        selection.select("e", .extend, in: ["a", "b", "d", "e", "f"])
        selection.refresh(from: ["a", "b", "d", "e", "f"], to: ["a", "b", "f"])
        XCTAssertEqual(selection.ids, ["f"])
        // Era a última: volta uma.
        selection.refresh(from: ["a", "b", "f"], to: ["a", "b"])
        XCTAssertEqual(selection.ids, ["b"])
        selection.refresh(from: ["a", "b"], to: [])
        XCTAssertTrue(selection.isEmpty)
    }

    func testFilterKeepsWhatIsStillVisible() {
        var selection = GridSelection()
        selection.select("b")
        selection.select("e", .extend, in: order)
        selection.refresh(from: order, to: ["a", "c", "d"])
        XCTAssertEqual(selection.ordered(in: ["a", "c", "d"]), ["c", "d"])
        XCTAssertEqual(selection.current, "d")
    }
}
