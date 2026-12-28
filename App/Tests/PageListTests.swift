import ConverterCore
import XCTest
@testable import FileConverter

final class PageListTests: XCTestCase {
    private func order(_ list: PageList) -> [Int] { list.pages.map(\.index) }

    func testMoving() {
        var list = PageList(count: 6)
        list.move(places: [4, 1], to: 0)
        XCTAssertEqual(order(list), [1, 4, 0, 2, 3, 5])
        XCTAssertEqual(list.places, [0, 1], "the moved pages stay selected")
        list.move(places: [0, 1], to: 6)
        XCTAssertEqual(order(list), [0, 2, 3, 5, 1, 4])
        list.move(places: [0, 3], to: 2)
        XCTAssertEqual(order(list), [2, 0, 5, 3, 1, 4], "dropped between the pages it was taken from")
        let before = list.pages
        list.move(places: [1, 2], to: 2)
        list.move(places: [9], to: 0)
        list.move(places: [0], to: 7)
        XCTAssertEqual(list.pages, before)
    }

    func testMovingWithTheKeyboardStopsAtTheEnds() {
        var list = PageList(count: 5)
        list.select(places: [1, 2])
        list.moveSelection(by: 1)
        XCTAssertEqual(order(list), [0, 3, 1, 2, 4])
        list.moveSelection(by: 10)
        XCTAssertEqual(order(list), [0, 3, 4, 1, 2])
        list.moveSelection(by: -10)
        XCTAssertEqual(order(list), [1, 2, 0, 3, 4])
        XCTAssertEqual(list.selection, [1, 2])
    }

    func testTurningDeletingAndKeeping() {
        var list = PageList(count: 4)
        list.select(places: [1, 2])
        list.turn(by: 270)
        list.turn(by: 270)
        XCTAssertEqual(list.pages.map(\.turn), [0, 180, 180, 0])
        list.turn(by: 90)
        list.turn(by: 90)
        XCTAssertFalse(list.isChanged, "turned all the way round is no change")
        XCTAssertFalse(list.canFinish)
        list.delete()
        XCTAssertEqual(order(list), [0, 3])
        XCTAssertEqual(list.selection, [3], "the page that took its place")
        list.keepOnlySelected()
        XCTAssertEqual(order(list), [3])
        XCTAssertTrue(list.canFinish)
        list.delete()
        XCTAssertTrue(list.pages.isEmpty)
        XCTAssertFalse(list.canFinish, "nothing left to save")
    }

    func testUndoAndRedo() {
        var list = PageList(count: 3)
        list.select(places: [0])
        list.delete()
        list.select(places: [1])
        list.turn(by: 90)
        let last = list.pages
        list.undo()
        list.undo()
        XCTAssertFalse(list.canUndo)
        XCTAssertFalse(list.isChanged)
        list.redo()
        list.redo()
        XCTAssertEqual(list.pages, last)
        XCTAssertFalse(list.canRedo)
        list.undo()
        list.select(places: [0])
        XCTAssertTrue(list.canRedo, "selecting keeps Redo")
        list.turn(by: 180)
        XCTAssertFalse(list.canRedo, "a new change ends it")
    }
}
