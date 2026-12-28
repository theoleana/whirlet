import XCTest
@testable import ConverterCore

final class PageAreaTests: XCTestCase {
    func testTurnedPages() {
        let box = CGRect(x: 10, y: 20, width: 200, height: 100), low = CGRect(x: 10, y: 20, width: 50, height: 10)  // Bottom left.
        let expected = [0: CGRect(x: 0, y: 0.9, width: 0.25, height: 0.1), 90: CGRect(x: 0, y: 0, width: 0.1, height: 0.25),
                        180: CGRect(x: 0.75, y: 0, width: 0.25, height: 0.1), 270: CGRect(x: 0.9, y: 0.75, width: 0.1, height: 0.25)]
        for (rotation, rect) in expected {
            let area = PageArea(index: 0, pageRect: low, box: box, rotation: rotation), back = area.pageRect(box: box, rotation: rotation)
            for (a, b) in [(area.rect, rect), (back, low)] {
                for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: 0.0001, "\(rotation)") }
            }
        }
    }

    func testAnswers() throws {
        let good = PageArea(index: 1, rect: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(try Job(answer: .areas([good])).areas(), [good])
        XCTAssertNotNil(PageArea.problem([good], pageCount: 1))
        for wrong in [[], [PageArea(index: -1, rect: good.rect)], [PageArea(index: 0, rect: .zero)], [PageArea(index: 0, rect: CGRect(x: 0.5, y: 0, width: 0.6, height: 1))]] {
            XCTAssertThrowsError(try Job(areas: wrong).areas()) { XCTAssertEqual($0 as? ConversionError, .noAreas) }
        }
        XCTAssertEqual(PageArea(index: 0, rect: CGRect(x: 0.5, y: -1, width: 1, height: 2)).onPage?.rect, CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        XCTAssertNil(PageArea(index: 0, rect: CGRect(x: 2, y: 0, width: 1, height: 1)).onPage)
    }
}
