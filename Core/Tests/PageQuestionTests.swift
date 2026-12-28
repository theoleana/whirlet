import XCTest
@testable import ConverterCore

final class PageQuestionTests: XCTestCase {
    func testAnswer() throws {
        let request = InputRequest.pages(of: URL(fileURLWithPath: "/a.pdf"), title: "Edit pages")
        XCTAssertEqual(request.pages?.file.path, "/a.pdf")
        XCTAssertEqual(request.button, "Save a Copy")
        let pages = [PageChoice(index: 2), PageChoice(index: 0, turn: 270)]
        XCTAssertEqual(try Job(answer: .pages(pages)).pages(), pages)
        for wrong in [nil, [], [PageChoice(index: -1)], [PageChoice(index: 0, turn: 45)], [PageChoice(index: 1), PageChoice(index: 1)]] {
            XCTAssertThrowsError(try Job(pages: wrong).pages()) { XCTAssertEqual($0 as? ConversionError, .noPages) }
        }
    }

    func testWrongLists() {
        XCTAssertNil(PageQuestion.problem([PageChoice(index: 2, turn: 90)], pageCount: 3))
        XCTAssertNotNil(PageQuestion.problem([PageChoice(index: 3)], pageCount: 3))
        for turn in [-90, 1, 360] { XCTAssertNotNil(PageQuestion.problem([PageChoice(index: 0, turn: turn)])) }
    }

    func testTypedPages() {
        XCTAssertEqual(PageQuestion.pages(from: "3, 1r, 2L 4u"), [PageChoice(index: 2), PageChoice(index: 0, turn: 90), PageChoice(index: 1, turn: 270), PageChoice(index: 3, turn: 180)])
        for typed in ["", "0", "x", "1x", "1, 1", "r", "-2"] { XCTAssertNil(PageQuestion.pages(from: typed), typed) }
    }
}
