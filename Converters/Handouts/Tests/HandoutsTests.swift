import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import HandoutsConverter

final class HandoutsTests: ConverterTestCase {
    override var converters: [any Converter] { HandoutsConverter.converters }

    private let slide = CGSize(width: 960, height: 540)

    /// The sheet and the quarter or half of it (x and y from 0 to 1, from the bottom left) where some text ended up.
    private func place(of text: String, in document: PDFDocument) throws -> (sheet: Int, x: CGFloat, y: CGFloat) {
        let found = try XCTUnwrap(document.findString(text, withOptions: []).first, text)
        let page = found.pages[0], paper = page.bounds(for: .mediaBox), box = found.bounds(for: page)
        return (document.index(for: page), box.midX / paper.width, box.midY / paper.height)
    }

    func testTwoSlidesStackedOnEachSheet() throws {
        let source = try save(makePDF(pages: (1...5).map { "Slide number \($0)" }, size: slide), "talk.pdf")
        let result = try output(source, option: "handout-2")
        keep(result.url, "two")
        XCTAssertEqual(result.url.lastPathComponent, "talk 2 per page.pdf")
        XCTAssertEqual(result.note, "5 pages on 3 sheets")
        let document = try XCTUnwrap(PDFDocument(url: result.url))
        XCTAssertEqual(document.pageCount, 3)
        let paper = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertLessThan(paper.width, paper.height)
        let first = try place(of: "number 1", in: document), second = try place(of: "number 2", in: document), last = try place(of: "number 5", in: document)
        XCTAssertEqual([first.sheet, second.sheet, last.sheet], [0, 0, 2])
        XCTAssertGreaterThan(first.y, 0.5); XCTAssertLessThan(second.y, 0.5); XCTAssertGreaterThan(last.y, 0.5)
        // Again: a new name, the first left alone.
        XCTAssertEqual(try convert(source, option: "handout-2").lastPathComponent, "talk 2 per page 2.pdf")
    }

    func testFourSlidesReadAcrossThenDown() throws {
        let source = try save(makePDF(pages: (1...4).map { "Slide number \($0)" }, size: slide), "talk.pdf")
        let result = try output(source, option: "handout-4")
        keep(result.url, "four")
        XCTAssertEqual(result.note, "4 pages on 1 sheet")
        let document = try XCTUnwrap(PDFDocument(url: result.url))
        let places = try (1...4).map { try place(of: "number \($0)", in: document) }
        XCTAssertEqual(places.map { $0.x < 0.5 }, [true, false, true, false])
        XCTAssertEqual(places.map { $0.y > 0.5 }, [true, true, false, false])
    }

    func testUprightPagesGoSideBySide() {
        let layout = Layout.best(for: [CGSize(width: 595, height: 842)], perSheet: 2)
        XCTAssertGreaterThan(layout.paper.width, layout.paper.height)
        XCTAssertEqual(layout.cells[0].minY, layout.cells[1].minY)
        for cells in [layout.cells, Layout.best(for: [slide], perSheet: 4).cells] {
            for (i, a) in cells.enumerated() { for b in cells[(i + 1)...] { XCTAssertFalse(a.intersects(b)) } }
        }
    }

    func testTurnedAndCroppedPagesAreShownAsAReaderWould() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["Turned page", "Cropped page"], size: CGSize(width: 600, height: 800))))
        document.page(at: 0)?.rotation = 90
        document.page(at: 1)?.setBounds(CGRect(x: 0, y: 500, width: 600, height: 300), for: .cropBox)
        let source = folder.appendingPathComponent("mixed.pdf")
        XCTAssertTrue(document.write(to: source))
        let url = try convert(source, option: "handout-2")
        keep(url, "mixed")
        let made = try XCTUnwrap(PDFDocument(url: url)), page = try XCTUnwrap(made.page(at: 0))
        let turned = try XCTUnwrap(made.findString("Turned page", withOptions: []).first).bounds(for: page)
        let cropped = try XCTUnwrap(made.findString("Cropped page", withOptions: []).first).bounds(for: page)
        XCTAssertGreaterThan(turned.height, turned.width)  // Reads downwards, as the turned page does.
        XCTAssertGreaterThan(cropped.width, cropped.height)
        let paper = page.bounds(for: .mediaBox)
        XCTAssertTrue(paper.contains(turned)); XCTAssertTrue(paper.contains(cropped))
    }

    func testPaperAndFrames() throws {
        let source = try save(makePDF(pages: ["", ""], size: slide), "talk.pdf")
        func dark(_ settings: [String: String]) throws -> (CGSize, Int) {
            let page = try XCTUnwrap(PDFDocument(url: output(source, option: "handout-2", settings: settings).url)?.page(at: 0)), size = page.bounds(for: .mediaBox).size
            let picture = page.thumbnail(of: CGSize(width: size.width * 2, height: size.height * 2), for: .mediaBox)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(picture.tiffRepresentation)))
            var count = 0
            for y in 0..<rep.pixelsHigh { if (rep.colorAt(x: rep.pixelsWide / 2, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 1) < 0.95 { count += 1 } }
            return (size, count)
        }
        let usual = try dark([:]), plain = try dark(["handout-2/paper": "letter", "handout-2/frames": "off"])
        XCTAssertEqual(usual.0.height, 841.89, accuracy: 0.1); XCTAssertGreaterThan(usual.1, 0)
        XCTAssertEqual(plain.0, CGSize(width: 612, height: 792)); XCTAssertEqual(plain.1, 0)
    }

    func testOnePageIsRefused() throws {
        expectFailure(.onlyOnePage, try save(makePDF(pages: ["one"]), "single.pdf"), option: "handout-2")
    }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected(option: "handout-4") }
}
