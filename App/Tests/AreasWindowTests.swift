import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import FileConverter

/// The windows are never put in front, and the clicks and keys go straight to them.
final class AreasWindowTests: ConverterTestCase {
    private var answers: [[PageArea]?] = []

    private func window(_ file: URL) -> AreasWindow {
        _ = NSApplication.shared
        answers = []
        let request = InputRequest.areas(of: file, title: "Black out")
        return AreasWindow(request, request.areas!) { [weak self] _, answer in
            if case .areas(let areas) = answer { self?.answers.append(areas) } else { self?.answers.append(nil) }
        }
    }

    private func opened(_ data: Data) throws -> AreasWindow {
        let window = window(try save(data, "a.pdf"))
        wait { window.isUsable }
        window.window.layoutIfNeeded()
        return window
    }

    private func wait(_ seconds: TimeInterval = 20, line: UInt = #line, until done: () -> Bool) {
        let limit = Date().addingTimeInterval(seconds)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), line: line)
    }

    private func display(_ window: AreasWindow) {
        let canvas = window.canvas, picture = canvas.bitmapImageRepForCachingDisplay(in: canvas.visibleRect)!
        canvas.cacheDisplay(in: canvas.visibleRect, to: picture)
    }

    private func mouse(_ window: AreasWindow, _ points: [CGPoint]) {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: window.canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        window.canvas.mouseDown(with: event(.leftMouseDown, points[0]))
        for point in points.dropFirst() { window.canvas.mouseDragged(with: event(.leftMouseDragged, point)) }
        window.canvas.mouseUp(with: event(.leftMouseUp, points.last!))
    }

    private func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], _ window: AreasWindow) {
        let text = String(UnicodeScalar(code)!)
        window.canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)!)
    }

    func testDrawingMovingAndRemoving() throws {
        let one = try opened(makePDF(pages: ["One", "Two"])), canvas = one.canvas, page = canvas.frames[0]
        XCTAssertFalse(one.action.isEnabled)
        let a = CGPoint(x: page.minX + page.width * 0.2, y: page.minY + page.height * 0.2), b = CGPoint(x: page.minX + page.width * 0.5, y: page.minY + page.height * 0.4)
        mouse(one, [a, a])
        XCTAssertTrue(canvas.list.marks.isEmpty, "a click isn't a box")
        mouse(one, [b, a])  // Backwards.
        let rect = try XCTUnwrap(canvas.list.areas.first?.rect)
        XCTAssertEqual(rect.minX, 0.2, accuracy: 0.01)
        XCTAssertEqual(rect.maxY, 0.4, accuracy: 0.01)
        mouse(one, [CGPoint(x: a.x + 20, y: a.y + 20), CGPoint(x: page.minX - 500, y: a.y + 20)])
        XCTAssertEqual(try XCTUnwrap(canvas.list.areas.first?.rect.minX), 0, accuracy: 0.001, "it stops at the edge")
        XCTAssertEqual(try XCTUnwrap(canvas.list.areas.first?.rect.width), 0.3, accuracy: 0.01)
        one.perform(.undo)
        XCTAssertEqual(canvas.list.areas.first?.rect, rect)
        let shown = canvas.frame(of: canvas.list.areas[0])
        mouse(one, [CGPoint(x: shown.maxX, y: shown.maxY), CGPoint(x: page.maxX + 900, y: page.maxY + 5)])
        XCTAssertEqual(try XCTUnwrap(canvas.list.areas.first?.rect.maxX), 1, accuracy: 0.001)
        display(one)
        let button = canvas.removeButton(canvas.frame(of: canvas.list.areas[0]))
        mouse(one, [CGPoint(x: button.midX, y: button.midY)])
        XCTAssertTrue(canvas.list.marks.isEmpty)
        one.perform(.undo)
        XCTAssertTrue(one.action.isEnabled)
        one.action.performClick(nil)
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(PageArea.problem(try XCTUnwrap(answers[0]), pageCount: 2))
    }

    func testKeysAndVoiceOver() throws {
        let one = try opened(makePDF(pages: ["One", "Two"])), canvas = one.canvas
        one.perform(.add)
        let start = canvas.list.areas[0].rect
        key(NSRightArrowFunctionKey, .shift, one)
        XCTAssertGreaterThan(canvas.list.areas[0].rect.minX, start.minX)
        key(NSDownArrowFunctionKey, .option, one)
        XCTAssertGreaterThan(canvas.list.areas[0].rect.height, start.height)
        one.perform(.add)
        let children = try XCTUnwrap(canvas.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.map { $0.accessibilityLabel() }, ["Black box 1 of 2, on page 1", "Black box 2 of 2, on page 1"])
        XCTAssertEqual(children[0].accessibilityCustomActions()?.last?.handler?(), true)
        XCTAssertEqual(canvas.list.marks.count, 1)
        key(9, one)
        XCTAssertNotNil(canvas.list.selected)
        key(127, one)
        XCTAssertTrue(canvas.list.marks.isEmpty)
        one.window.close()
        XCTAssertEqual(answers, [nil])
    }

    private func key(_ code: Int, _ window: AreasWindow) { key(code, [], window) }

    /// Lines of text at the top left, on a page that may be turned.
    private func lines(_ lines: [String], rotation: Int = 0) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        for (index, text) in lines.enumerated() {
            context.textPosition = CGPoint(x: 20, y: 260 - index * 24)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 18)])), context)
        }
        context.endPDFPage()
        context.closePDF()
        let document = PDFDocument(data: data as Data)!
        document.page(at: 0)!.rotation = rotation
        return document.dataRepresentation()!
    }

    func testSearch() throws {
        for rotation in [0, 90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: lines(["Write to José", "Smith or JOSE SMITH, or Mr Smi-", "th at once."], rotation: rotation))), page = document.page(at: 0)!
            let result = PageSearch.run("jose  smith", in: document) { false }
            XCTAssertEqual(result.matches, 2)
            XCTAssertEqual(result.areas.count, 3, "the first one covers two lines")
            XCTAssertNil(PageArea.problem(result.areas, pageCount: 1))
            // What lies under the boxes is what was looked for.
            let covered = result.areas.map { page.selection(for: $0.pageRect(box: page.bounds(for: .cropBox), rotation: rotation))?.string ?? "" }.joined(separator: " ")
            XCTAssertTrue(covered.contains("José") && covered.contains("Smith") && covered.contains("JOSE SMITH"), covered)
            XCTAssertFalse(covered.contains("Write") || covered.contains("once"), covered)
            XCTAssertEqual(PageSearch.run("Smith", in: document) { false }.matches, 3, "also the one with a hyphen")
        }
    }

    func testSearchInTheWindow() throws {
        let one = try opened(makePDF(pages: ["Ann and Bob", "Bob", "Nobody"]))
        one.search.stringValue = "bob"
        one.searchChosen()
        XCTAssertFalse(one.action.isEnabled)
        wait { !one.isSearching }
        XCTAssertEqual(one.canvas.list.areas.map(\.index), [0, 1])
        XCTAssertTrue(one.found.stringValue.hasPrefix("Covered 2 matches of “bob”."), one.found.stringValue)
        XCTAssertEqual(one.status.stringValue, "2 boxes on 2 pages")
        one.searchChosen()
        wait { !one.isSearching }
        XCTAssertEqual(one.canvas.list.marks.count, 2, "not twice")
        one.perform(.undo)
        XCTAssertTrue(one.canvas.list.marks.isEmpty, "a search is one step")
        one.search.stringValue = "Carl"
        one.searchChosen()
        wait { !one.isSearching }
        XCTAssertTrue(one.found.stringValue.hasPrefix("“Carl” wasn't found."))
        one.window.close()

        let scan = try opened(PagesWindowTests.pdf(pages: 1, sizes: [CGSize(width: 0.4, height: 0.4)]))
        scan.window.close()
        XCTAssertTrue(AreasWindow.explain(.init(unreadable: 3, pageCount: 3), "x").contains("no readable text"))
        XCTAssertTrue(AreasWindow.explain(.init(matches: 1, unreadable: 1, pageCount: 3), "x").contains("1 page has no readable text"))
    }

    func testManyAndHugePagesAndZoom() throws {
        let sizes = [CGSize(width: 420, height: 594), CGSize(width: 14_400, height: 14_400), CGSize(width: 14_400, height: 20), CGSize(width: 20, height: 14_400)]
        let one = try opened(PagesWindowTests.pdf(pages: 500, sizes: sizes)), canvas = one.canvas
        for page in [0, 1, 2, 3, 250, 499] {
            canvas.scroll(canvas.frames[page].origin)
            display(one)
            wait { self.display(one); return canvas.allVisibleAreDrawn }
        }
        XCTAssertLessThan(one.pictures.drawnPages, 80, "only what can be seen")
        for _ in 0..<12 { canvas.setZoom(canvas.zoom * 1.25) }
        XCTAssertEqual(canvas.zoom, 6)
        XCTAssertFalse(one.buttons[.larger]!.isEnabled)
        wait { self.display(one); return canvas.allVisibleAreDrawn }
        one.window.close()
    }

    func testFileThatGoesAndClosing() throws {
        let one = try opened(makePDF(pages: ["One"]))
        one.perform(.add)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("a.pdf"))
        one.action.performClick(nil)
        XCTAssertEqual(one.problem.stringValue, "The PDF isn't there any more.")
        XCTAssertTrue(answers.isEmpty)
        one.window.close()
        XCTAssertEqual(answers, [nil])

        weak var gone: AreasWindow?
        weak var pictures: PageThumbnails?
        try autoreleasepool {
            let two = try opened(PagesWindowTests.pdf(pages: 300))
            (gone, pictures) = (two, two.pictures)
            two.search.stringValue = "1"
            two.searchChosen()
            two.window.close()
        }
        wait(5) { gone == nil && pictures == nil }
    }
}
