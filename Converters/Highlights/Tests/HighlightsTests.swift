import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import HighlightsConverter

final class HighlightsTests: ConverterTestCase {
    override var converters: [any Converter] { HighlightsConverter.converters }

    /// A page of tightly set lines, 14 apart, with the first at the top.
    private func document(_ pages: [[String]]) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        for lines in pages {
            context.beginPDFPage(nil)
            for (index, line) in lines.enumerated() {
                context.textPosition = CGPoint(x: 30, y: 250 - 14 * CGFloat(index))
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: NSFont(name: "Helvetica", size: 12)!])), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    /// Marks words as Preview does: one box for each line.
    private func mark(_ words: String, on page: PDFPage, _ type: PDFAnnotationSubtype = .highlight, comment: String? = nil) throws {
        let range = (try XCTUnwrap(page.string) as NSString).range(of: words)
        let lines = try XCTUnwrap(page.selection(for: range)).selectionsByLine().map { $0.bounds(for: page) }
        let all = lines.dropFirst().reduce(lines[0]) { $0.union($1) }
        let annotation = PDFAnnotation(bounds: all, forType: type, withProperties: nil)
        annotation.quadrilateralPoints = lines.flatMap { line in
            [CGPoint(x: line.minX, y: line.maxY), CGPoint(x: line.maxX, y: line.maxY), CGPoint(x: line.minX, y: line.minY), CGPoint(x: line.maxX, y: line.minY)]
                .map { NSValue(point: CGPoint(x: $0.x - all.minX, y: $0.y - all.minY)) }
        }
        annotation.contents = comment
        page.addAnnotation(annotation)
    }

    private func save(_ document: PDFDocument, _ name: String) throws -> URL { try save(XCTUnwrap(document.dataRepresentation()), name) }

    func testHighlightsAndComments() throws {
        let made = try document([["The first line stays plain here.", "Only these words matter, and the con-", "version goes on for a while.", "The last line has a_name in it."],
                                 ["Nothing is marked on this page."], ["Old words and new words."]])
        let first = try XCTUnwrap(made.page(at: 0)), last = try XCTUnwrap(made.page(at: 2))
        // Marked in another order than they are read.
        try mark("a_name", on: first, .underline)
        try mark("these words matter, and the con-\nversion goes", on: first, comment: "Ask about this\nin the seminar")
        try mark("Old words", on: last, .strikeOut, comment: "Old words")
        let sticky = PDFAnnotation(bounds: CGRect(x: 350, y: 20, width: 20, height: 20), forType: .text, withProperties: nil)
        sticky.contents = "Read this again"
        last.addAnnotation(sticky)
        let source = try save(made, "Notes.pdf"), result = try output(source)
        XCTAssertEqual(result.url.lastPathComponent, "Notes highlights.md")
        XCTAssertEqual(result.note, "3 highlights, 2 comments")
        XCTAssertEqual(try String(contentsOf: result.url, encoding: .utf8), """
            # Highlights from Notes

            ## Page 1

            - these words matter, and the conversion goes
              - **Comment:** Ask about this
                in the seminar
            - a\\_name

            ## Page 3

            - **Crossed out:** Old words
            - **Comment:** Read this again

            """)
        XCTAssertEqual(try convert(source).lastPathComponent, "Notes highlights 2.md")
    }

    func testHighlightWithoutWords() throws {
        let scan = try XCTUnwrap(PDFDocument(data: makePDF(pages: [""], picture: grainyPicture(50))))
        scan.page(at: 0)?.addAnnotation(PDFAnnotation(bounds: CGRect(x: 50, y: 50, width: 80, height: 12), forType: .highlight, withProperties: nil))
        let result = try output(save(scan, "scan.pdf"))
        XCTAssertEqual(result.note, "1 highlight. 1 had no words that can be read (it may be a scan)")
        XCTAssertTrue(try String(contentsOf: result.url, encoding: .utf8).contains("- *(no words that can be read)*"))
    }

    func testNothingMarked() throws { expectFailure(.noHighlights, try save(makePDF(pages: ["Plain"]), "plain.pdf")) }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected() }
}
