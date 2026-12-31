import ConverterCore
import TestKit
import PDFKit
import XCTest
@testable import CropPDFConverter

final class CropPDFTests: ConverterTestCase {
    override var converters: [any Converter] { CropPDFConverter.converters }

    /// Pages of 600 x 800 with a black box each, as shown before any turning.
    private func sample(_ boxes: [CGRect], paper: CGFloat = 1, turned: Int = 0) throws -> Data {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 600, height: 800)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &page, nil)!
        for box in boxes {
            context.beginPDFPage(nil)
            if paper < 1 { context.setFillColor(gray: paper, alpha: 1); context.fill(page) }
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
        guard turned != 0 else { return data as Data }
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        for index in 0..<document.pageCount { document.page(at: index)!.rotation = turned }
        return try XCTUnwrap(document.dataRepresentation())
    }

    private func crops(_ url: URL) throws -> [CGRect] {
        let document = try XCTUnwrap(PDFDocument(url: url))
        return (0..<document.pageCount).map { document.page(at: $0)!.bounds(for: .cropBox) }
    }

    private func check(_ box: CGRect, _ expected: CGRect, line: UInt = #line) {
        for (a, b) in [(box.minX, expected.minX), (box.minY, expected.minY), (box.maxX, expected.maxX), (box.maxY, expected.maxY)] {
            XCTAssertEqual(a, b, accuracy: 2, "\(box) \(expected)", line: line)
        }
    }

    func testAllPagesGetTheSameCropAndNothingIsCutOff() throws {
        let boxes = [CGRect(x: 100, y: 150, width: 380, height: 500), CGRect(x: 120, y: 100, width: 380, height: 300), .zero]
        let result = try output(save(sample(boxes), "book.pdf"))
        XCTAssertEqual(result.url.lastPathComponent, "book cropped.pdf")
        for crop in try crops(result.url) { check(crop, CGRect(x: 91, y: 91, width: 418, height: 568)) }
        XCTAssertNotNil(result.note)
    }

    func testSpaceAroundTheWords() throws {
        let file = try save(sample([CGRect(x: 100, y: 150, width: 380, height: 500)]), "book.pdf")
        for (choice, edge) in [("narrow", CGFloat(9)), ("medium", 17), ("wide", 28)] {
            check(try crops(output(file, option: "crop-margins", settings: ["crop-pdf/space": choice]).url)[0], CGRect(x: 100, y: 150, width: 380, height: 500).insetBy(dx: -edge, dy: -edge))
        }
    }

    func testAFullCoverStaysWhole() throws {
        let boxes = [CGRect(x: 0, y: 0, width: 600, height: 800), CGRect(x: 100, y: 100, width: 400, height: 600), CGRect(x: 100, y: 100, width: 400, height: 600)]
        // The cover is one colour all over, so give it some variety.
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 600, height: 800)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &page, nil)!
        for (index, box) in boxes.enumerated() {
            context.beginPDFPage(nil)
            if index == 0 { context.draw(grainyPicture(400), in: box) } else { context.fill(box) }
            context.endPDFPage()
        }
        context.closePDF()
        let result = try crops(convert(save(data as Data, "cover.pdf")))
        check(result[0], page)
        check(result[1], CGRect(x: 91, y: 91, width: 418, height: 618))
    }

    func testTurnedPagesAndGreyPaper() throws {
        let box = CGRect(x: 60, y: 200, width: 300, height: 450)
        for turned in [0, 90, 180, 270] {
            let result = try crops(convert(save(sample([box], paper: 0.85, turned: turned), "turned \(turned).pdf")))
            check(result[0], box.insetBy(dx: -9, dy: -9))
        }
    }

    func testTextStaysText() throws {
        let result = try convert(save(makePDF(pages: ["Hello there", "Second page"]), "a.pdf"))
        XCTAssertTrue(try text(result).contains("Hello there"))
        XCTAssertEqual(try convert(folder.appendingPathComponent("a.pdf")).lastPathComponent, "a cropped 2.pdf")
        // What is cropped already has nothing left to crop.
        expectFailure(.noMargins, result)
    }

    func testEmptyPages() throws { expectFailure(.blank, try save(sample([.zero, .zero]), "blank.pdf")) }

    func testStoppingLeavesNothing() throws {
        try checkStoppingLeavesNothing([save(sample([CGRect](repeating: CGRect(x: 100, y: 100, width: 300, height: 300), count: 120)), "long.pdf")])
    }

    func testBadFiles() throws { try checkBadPDFsAreRejected() }
}
