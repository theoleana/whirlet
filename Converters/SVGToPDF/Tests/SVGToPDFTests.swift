import ConverterCore
import PDFKit
import TestKit
import WebPDF
import XCTest
@testable import SVGToPDFConverter

final class SVGToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { SVGToPDFConverter.converters }

    /// Red left half, blue right half, a green corner at the bottom right, and a word.
    private func drawing(_ size: String, viewBox: String? = "0 0 200 100", extra: String = "") -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" \(size) \(viewBox.map { "viewBox=\"\($0)\"" } ?? "")>
        <rect width="100" height="100" fill="#f00"/><rect x="100" width="100" height="100" fill="#00f"/>
        <rect x="180" y="80" width="20" height="20" fill="#0f0"/><text x="20" y="50" font-size="16" font-family="Helvetica">Whirl</text>\(extra)</svg>
        """
    }

    /// The colour at a place on the page, 0 to 1 from the top left.
    private func colour(_ url: URL, _ x: CGFloat, _ y: CGFloat) throws -> [Int] {
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)), box = page.bounds(for: .mediaBox)
        let picture = page.thumbnail(of: CGSize(width: 400, height: 400 * box.height / box.width), for: .mediaBox)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(picture.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        let found = try XCTUnwrap(bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide - 1)), y: Int(y * CGFloat(bitmap.pixelsHigh - 1)))?.usingColorSpace(.sRGB))
        return [found.redComponent, found.greenComponent, found.blueComponent].map { Int(($0 * 2).rounded()) }
    }

    private func check(_ url: URL, _ width: CGFloat, _ height: CGFloat, line: UInt = #line) throws {
        keep(url, "drawing-\(line)")
        let document = try XCTUnwrap(PDFDocument(url: url)), box = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(document.pageCount, 1, line: line)
        XCTAssertEqual(box.width, width, accuracy: 0.6, line: line)
        XCTAssertEqual(box.height, height, accuracy: 0.6, line: line)
        // The whole drawing, up to its edges.
        XCTAssertEqual(try colour(url, 0.01, 0.02), [2, 0, 0], line: line)
        XCTAssertEqual(try colour(url, 0.01, 0.98), [2, 0, 0], line: line)
        XCTAssertEqual(try colour(url, 0.48, 0.2), [2, 0, 0], line: line)
        XCTAssertEqual(try colour(url, 0.52, 0.2), [0, 0, 2], line: line)
        XCTAssertEqual(try colour(url, 0.99, 0.02), [0, 0, 2], line: line)
        XCTAssertEqual(try colour(url, 0.99, 0.98), [0, 2, 0], line: line)
        XCTAssertEqual(try colour(url, 0.91, 0.82), [0, 2, 0], line: line)
    }

    func testPageHasTheShapeOfTheDrawing() throws {
        let small = try convert(write(drawing(#"width="20" height="10""#), "icon.svg"))
        XCTAssertEqual(small.lastPathComponent, "icon.pdf")
        try check(small, 842, 421)
        XCTAssertTrue(try text(small).contains("Whirl"))  // Letters, not a picture of them.
        try check(try convert(write(drawing(""), "none.svg")), 842, 421)
        try check(try convert(write(drawing(#"width="100mm" height="50mm""#), "card.svg")), 283.5, 141.7)
        try check(try convert(write(drawing(#"width="200" height="100""#, viewBox: nil), "plain.svg")), 842, 421)
    }

    func testTallDrawing() throws {
        let tall = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 100"><rect width="10" height="100" fill="#f00"/></svg>"##
        let result = try convert(write(tall, "tall.svg"))
        XCTAssertEqual(try XCTUnwrap(PDFDocument(url: result)?.page(at: 0)).bounds(for: .mediaBox).height, 842, accuracy: 0.6)
        XCTAssertEqual(try colour(result, 0.5, 0.99), [2, 0, 0])
        expectFailure(.oddShape, try write(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 9000"/>"#, "line.svg"))
    }

    func testLinkedPictures() throws {
        let yellow = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for x in 0..<8 { for y in 0..<8 { yellow.setColor(NSColor(deviceRed: 1, green: 1, blue: 0, alpha: 1), atX: x, y: y) } }
        _ = try save(try XCTUnwrap(yellow.representation(using: .png, properties: [:])), "dot.png")
        let links = #"<image xlink:href="dot.png" x="140" y="20" width="20" height="20"/><image href="https://example.com/x.png" width="9" height="9"/>"#
        let result = try output(write(drawing("", extra: links), "linked.svg"))
        XCTAssertEqual(try colour(result.url, 0.75, 0.3), [2, 2, 0])
        XCTAssertEqual(result.note, "1 linked picture was left out")
    }

    func testNeverOverwritesAndBadFilesFail() throws {
        let existing = try write("mine", "a.pdf")
        XCTAssertEqual(try convert(write(drawing(""), "a.svg")).lastPathComponent, "a 2.pdf")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
        expectFailure(.empty, try save(Data(), "empty.svg"))
        expectFailure(.notADrawing, try write(String(drawing("").prefix(200)), "cut.svg"))
        expectFailure(.notADrawing, try write("<html/>", "page.svg"))
    }
}
