import XCTest
@testable import ConverterCore

final class LogicTests: XCTestCase {
    func testWheelOpensOnlyForAFileDragWithShift() {
        var t = DragTracker(changeCount: 5)
        t.mouseDown(changeCount: 5)
        // Window drag: clipboard unchanged, even with old files still on it.
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 5, hasFiles: true, shift: true, escape: false), .none)
        // Text drag: changed, but no files.
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 6, hasFiles: false, shift: true, escape: false), .none)
        // File drag without, then with Shift.
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 7, hasFiles: true, shift: false, escape: false), .none)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 7, hasFiles: true, shift: true, escape: false), .open)
        // Letting go of Shift keeps it open; letting go of the mouse closes it.
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 7, hasFiles: true, shift: false, escape: false), .none)
        XCTAssertEqual(t.update(buttonDown: false, changeCount: 7, hasFiles: true, shift: false, escape: false), .close)
        // The next window drag must not reuse those files.
        t.mouseDown(changeCount: 7)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 7, hasFiles: true, shift: true, escape: false), .none)
    }

    func testEscapeClosesAndStaysClosedUntilNextDrag() {
        var t = DragTracker(changeCount: 0)
        t.mouseDown(changeCount: 0)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 1, hasFiles: true, shift: true, escape: false), .open)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 1, hasFiles: true, shift: true, escape: true), .close)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 1, hasFiles: true, shift: true, escape: false), .none)
        XCTAssertEqual(t.update(buttonDown: false, changeCount: 1, hasFiles: true, shift: false, escape: false), .none)
    }

    func testShiftFromTheShortcutDoesNotCount() {
        var t = DragTracker(changeCount: 0)
        t.mouseDown(changeCount: 0, shift: true)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 1, hasFiles: true, shift: true, escape: false), .none)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 1, hasFiles: true, shift: false, escape: false), .none)
        XCTAssertEqual(t.update(buttonDown: true, changeCount: 1, hasFiles: true, shift: true, escape: false), .open)
    }

    func testWheelHitTesting() {
        let one = WheelGeometry(segmentCount: 1, hubRadius: 30, outerRadius: 100)
        XCTAssertEqual(one.hit(.zero), .hub)
        for p in [CGPoint(x: 0, y: 60), CGPoint(x: 0, y: -60), CGPoint(x: -60, y: 1), CGPoint(x: 60, y: 0)] {
            XCTAssertEqual(one.hit(p), .segment(0))
        }
        XCTAssertEqual(one.hit(CGPoint(x: 90, y: 90)), .outside)

        let four = WheelGeometry(segmentCount: 4, hubRadius: 30, outerRadius: 100)
        XCTAssertEqual(four.hit(CGPoint(x: -5, y: 60)), .segment(0))
        XCTAssertEqual(four.hit(CGPoint(x: 60, y: 0)), .segment(1))
        XCTAssertEqual(four.hit(CGPoint(x: 0, y: -60)), .segment(2))
        XCTAssertEqual(four.hit(CGPoint(x: -60, y: 0)), .segment(3))
    }

    func testWheelStaysOnScreenIncludingDisplaysAtNegativeCoordinates() {
        let size = CGSize(width: 200, height: 200)
        let screen = CGRect(x: -1000, y: -500, width: 1000, height: 800)
        XCTAssertEqual(WheelGeometry.frame(size: size, near: CGPoint(x: -500, y: 0), inside: screen).origin, CGPoint(x: -600, y: -100))
        for corner in [CGPoint(x: -1000, y: -500), CGPoint(x: -1, y: 299), CGPoint(x: -1000, y: 299)] {
            XCTAssertTrue(screen.contains(WheelGeometry.frame(size: size, near: corner, inside: screen)))
        }
    }

    func testFeedbackWording() {
        let a = URL(fileURLWithPath: "/x/a.jpg")
        func ok(_ name: String, count: Int = 1, note: String? = nil) -> ConversionResult {
            ConversionResult(source: a, outcome: .success(Output(url: URL(fileURLWithPath: "/x/\(name)"), fileCount: count, note: note)))
        }
        let bad = ConversionResult(source: a, outcome: .failure(.unsupported))
        XCTAssertEqual(Feedback(.pdf, files: 1, results: [ok("a.pdf")]).title, "Saved a.pdf")
        XCTAssertEqual(Feedback(.pdf, files: 2, results: [ok("a.pdf"), ok("b.pdf")]).title, "Converted 2 files")
        XCTAssertEqual(Feedback(.pdf, files: 1, results: [bad]).title, "Couldn't convert this file")
        XCTAssertEqual(Feedback(.pdf, files: 1, results: [ok("a pages", count: 4)]).title, "Saved 4 files in the folder “a pages”")
        XCTAssertEqual(Feedback(.pdf, combines: true, files: 3, results: [ok("Merged.pdf"), bad]).title, "Merged 2 of 3 files into Merged.pdf")
        XCTAssertEqual(Feedback(.pdf, files: 1, results: [ok("s.pdf", note: "4 MB → 1 MB")]).details, ["4 MB → 1 MB"])
        let smaller = WheelOption(id: "s", title: "S", symbol: "s", order: 1, failureTitle: "Couldn't make {files} smaller")
        XCTAssertEqual(Feedback(smaller, files: 2, results: [bad, bad]).title, "Couldn't make these 2 files smaller")
        let many = Feedback(.pdf, files: 9, results: Array(repeating: bad, count: 9))
        XCTAssertEqual(many.details.count, 5)
        XCTAssertEqual(many.details.last, "…and 5 more")
    }
}
