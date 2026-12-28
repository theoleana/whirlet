import AppKit
import ConverterCore
import PDFKit
import TestKit
import WebPDF
import XCTest
@testable import PDFToDocumentConverter

final class PDFToDocumentTests: ConverterTestCase {
    override var converters: [any Converter] { PDFToDocumentConverter.converters }

    private let a4 = CGSize(width: 595, height: 842)

    /// Draws pages; `text` puts a line with its baseline at a point.
    private func draw(_ size: CGSize? = nil, pages: [(CGContext, (String, CGFloat, CGFloat, String, CGFloat) -> Void) -> Void]) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size ?? a4)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for page in pages {
            context.beginPDFPage(nil)
            page(context) { string, x, y, font, size in
                context.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: NSFont(name: font, size: size)!])), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func markdown(_ data: Data, _ name: String = "a.pdf") throws -> String {
        let url = try convert(save(data, name), option: "markdown")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private let body = "Helvetica", bold = "Helvetica-Bold", italic = "Helvetica-Oblique", code = "Courier"

    private var report: Data {
        draw(pages: [{ context, text in
            text("Yearly Report", 60, 760, self.bold, 24)
            text("This paragraph runs over two lines because there is more to say than", 60, 720, self.body, 12)
            text("fits on one, and it has", 60, 705, self.body, 12)
            text("bold", 188, 705, self.bold, 12)
            text("and", 217, 705, self.body, 12)
            text("slanted", 242, 705, self.italic, 12)
            text("words.", 286, 705, self.body, 12)
            text("What we did", 60, 670, self.bold, 16)
            text("•", 60, 645, self.body, 12); text("First point", 75, 645, self.body, 12)
            text("•", 85, 630, self.body, 12); text("Inner point", 100, 630, self.body, 12)
            text("•", 60, 615, self.body, 12); text("Second point", 75, 615, self.body, 12)
            text("1.", 60, 590, self.body, 12); text("Open it", 75, 590, self.body, 12)
            text("2.", 60, 575, self.body, 12); text("Close it", 75, 575, self.body, 12)
            text("for x in y:", 60, 540, self.code, 11)
            text("    print(x)", 60, 527, self.code, 11)
            for y in [400, 430, 460, 490] { context.move(to: CGPoint(x: 60, y: y)); context.addLine(to: CGPoint(x: 360, y: y)) }
            for x in [60, 160, 260, 360] { context.move(to: CGPoint(x: x, y: 400)); context.addLine(to: CGPoint(x: x, y: 490)) }
            context.strokePath()
            for (row, cells) in [["Fruit", "Count", "Price"], ["Apples", "3", "£1|kg"], ["Pears", "", "£2"]].enumerated() {
                for (column, cell) in cells.enumerated() where !cell.isEmpty { text(cell, 66 + CGFloat(column) * 100, 470 - CGFloat(row) * 30, self.body, 12) }
            }
            text("The last words.", 60, 370, self.body, 12)
        }])
    }

    func testMarkdownKeepsTheStructure() throws {
        XCTAssertEqual(try markdown(report), """
            # Yearly Report

            This paragraph runs over two lines because there is more to say than fits on one, and it has **bold** and *slanted* words.

            ## What we did

            - First point
                - Inner point
            - Second point

            1. Open it
            2. Close it

            ```
            for x in y:
                print(x)
            ```

            | Fruit | Count | Price |
            | --- | --- | --- |
            | Apples | 3 | £1\\|kg |
            | Pears |  | £2 |

            The last words.

            """)
        // Again: a new name.
        XCTAssertEqual(try convert(folder.appendingPathComponent("a.pdf"), option: "markdown").lastPathComponent, "a 2.md")
    }

    func testWordKeepsTheStructure() throws {
        let result = try convert(save(report, "a.pdf"), option: "word")
        XCTAssertEqual(result.lastPathComponent, "a.docx")
        if let target = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] { try? Data(contentsOf: result).write(to: URL(fileURLWithPath: "\(target)/word.docx")) }
        // macOS's own reader understands it.
        let read = try NSAttributedString(url: result, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil).string
        for words in ["Yearly Report", "more to say than fits on one", "Inner point", "print(x)", "Pears", "The last words."] { XCTAssertTrue(read.contains(words), "\(words) not in \(read)") }

        try tool("/usr/bin/unzip", ["-t", result.path])
        let unpacked = folder.appendingPathComponent("unpacked")
        try tool("/usr/bin/unzip", ["-q", result.path, "-d", unpacked.path])
        for part in ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "word/styles.xml", "word/numbering.xml", "word/_rels/document.xml.rels"] {
            XCTAssertNoThrow(try XMLDocument(contentsOf: unpacked.appendingPathComponent(part)), part)
        }
        let xml = try String(contentsOf: unpacked.appendingPathComponent("word/document.xml"), encoding: .utf8)
        func count(_ part: String) -> Int { xml.components(separatedBy: part).count - 1 }
        XCTAssertEqual(count("\"Heading1\""), 1); XCTAssertEqual(count("\"Heading2\""), 1)
        XCTAssertEqual(count("<w:numPr>"), 5); XCTAssertEqual(count("<w:ilvl w:val=\"1\"/>"), 1)
        XCTAssertEqual(count("<w:tbl>"), 1); XCTAssertEqual(count("<w:tr>"), 3); XCTAssertEqual(count("<w:tc>"), 9)
        XCTAssertTrue(xml.contains("<w:b/></w:rPr><w:t xml:space=\"preserve\">bold</w:t>"))
        XCTAssertTrue(xml.contains("<w:i/></w:rPr><w:t xml:space=\"preserve\">slanted</w:t>"))
    }

    func testPagesFlowTogether() throws {
        let words = "Enough ordinary words to fill this line of the page right to the end"
        let pages = (1...4).map { number in { (_: CGContext, text: (String, CGFloat, CGFloat, String, CGFloat) -> Void) in
            text("Running title", 60, 800, self.italic, 10)
            for line in 0..<6 { text(line == 0 && number > 1 ? "and " + words.lowercased().dropFirst(4) : words, 60, 700 - CGFloat(line) * 15, self.body, 12) }
            text("Page \(number) of 4", 270, 40, self.body, 10)
        } }
        let result = try markdown(draw(pages: pages))
        XCTAssertFalse(result.contains("Running title")); XCTAssertFalse(result.contains("Page 1")); XCTAssertFalse(result.contains(" of 4"))
        XCTAssertEqual(result.components(separatedBy: "\n\n").count, 1, result)
        // Two pages are too few to spot a running title, but a page number is still one.
        XCTAssertFalse(try markdown(draw(pages: Array(pages.prefix(2))), "two.pdf").contains("Page 1"))
    }

    func testColumnsAreReadOneAfterTheOther() throws {
        let result = try markdown(draw(pages: [{ _, text in
            for line in 0..<10 {
                text("left column text number \(line) here", 60, 700 - CGFloat(line) * 14, self.body, 11)
                text("right column text number \(line) here", 320, 700 - CGFloat(line) * 14, self.body, 11)
            }
        }]))
        let last = try XCTUnwrap(result.range(of: "left column text number 9")), first = try XCTUnwrap(result.range(of: "right column text number 0"))
        XCTAssertLessThan(last.lowerBound, first.lowerBound)
        XCTAssertFalse(result.contains("|"))
    }

    func testContentsKeepTheirPageNumbers() throws {
        let result = try markdown(draw(pages: [{ _, text in
            for (row, title) in ["First part", "Second part", "Third"].enumerated() {
                text(title, 60, 700 - CGFloat(row) * 16, self.body, 12)
                text(String(repeating: ". ", count: 40), 140, 700 - CGFloat(row) * 16, self.body, 12)
                text("\(row + 7)", 480, 700 - CGFloat(row) * 16, self.body, 12)
            }
        }]))
        XCTAssertEqual(result, "First part … 7\n\nSecond part … 8\n\nThird … 9\n")
    }

    /// Web pages draw their bullets as discs, rings and squares instead of writing them.
    func testBulletsOfAWebPage() throws {
        let html = """
            <h1>Shopping</h1><p>Some words before the list.</p><ul><li>Apples</li><li>\(String(repeating: "Pears take many words. ", count: 8))<ul><li>Conference
            <ul><li>Small ones</li></ul></li></ul></li><li><b>Plums</b> too</li></ul><p>Words after.</p><ol><li>Wash</li><li>Eat</li></ol>
            """
        var made: Result<Data, Error>?
        let done = expectation(description: "printed")
        DispatchQueue.global().async { made = Result { try WebRenderer.pdf(html, folder: nil, job: Job()) }; done.fulfill() }
        wait(for: [done], timeout: 100)
        let data = try XCTUnwrap(made).get()
        XCTAssertFalse(try XCTUnwrap(PDFDocument(data: data)?.string).contains("•"), "the bullets are text, so this tests nothing")
        XCTAssertEqual(try markdown(data), """
            # Shopping

            Some words before the list.

            - Apples
            - \(String(repeating: "Pears take many words. ", count: 8).trimmingCharacters(in: .whitespaces))
                - Conference
                    - Small ones
            - **Plums** too

            Words after.

            1. Wash
            2. Eat

            """)
        let word = try convert(folder.appendingPathComponent("a.pdf"), option: "word"), unpacked = folder.appendingPathComponent("unpacked")
        try tool("/usr/bin/unzip", ["-q", word.path, "-d", unpacked.path])
        let xml = try String(contentsOf: unpacked.appendingPathComponent("word/document.xml"), encoding: .utf8)
        XCTAssertEqual(xml.components(separatedBy: "<w:numPr>").count - 1, 7)
    }

    /// Dots in a drawing aren't bullets unless they stand right before a line.
    func testOtherDotsAreNotBullets() throws {
        let result = try markdown(draw(pages: [{ context, text in
            text("Plain words here", 100, 700, self.body, 12)
            for box in [CGRect(x: 40, y: 702, width: 4, height: 4), CGRect(x: 90, y: 690, width: 4, height: 4), CGRect(x: 84, y: 698, width: 12, height: 12), CGRect(x: 210, y: 702, width: 4, height: 4)] {
                context.fillEllipse(in: box)
            }
        }]))
        XCTAssertEqual(result, "Plain words here\n")
    }

    func testTableWithoutLines() throws {
        let result = try markdown(draw(pages: [{ _, text in
            text("Some words before the table begins, as is usual in a report.", 60, 700, self.body, 12)
            for (row, cells) in [["Method", "Steps", "Error"], ["Bisection", "30", "0.001"], ["Newton", "5", "0.1"], ["Secant", "7", "0.2"]].enumerated() {
                for (cell, x) in zip(cells, [60, 160, 240]) { text(cell, CGFloat(x), 660 - CGFloat(row) * 16, self.body, 12) }
            }
        }]))
        XCTAssertTrue(result.contains("| Method | Steps | Error |\n| --- | --- | --- |\n| Bisection | 30 | 0.001 |"), result)
        XCTAssertTrue(result.contains("| Secant | 7 | 0.2 |"))
    }

    func testPicturesAreSavedInPlace() throws {
        let data = draw(pages: [{ context, text in
            text("Before the picture.", 60, 700, self.body, 12)
            context.draw(self.grainyPicture(300), in: CGRect(x: 60, y: 450, width: 200, height: 200))
            text("After the picture.", 60, 400, self.body, 12)
        }])
        let source = try save(data, "my trip.pdf")
        let result = try output(source, option: "markdown")
        XCTAssertEqual(result.url.lastPathComponent, "my trip markdown")
        XCTAssertEqual(result.note, "The text and 1 picture")
        let files = try contents(result).sorted { $0.count < $1.count }  // The text first.
        XCTAssertEqual(files.count, 2); XCTAssertEqual(files[0], "my trip.md")
        let text = try String(contentsOf: result.url.appendingPathComponent("my trip.md"), encoding: .utf8)
        XCTAssertEqual(text, "Before the picture.\n\n![](\(files[1].replacingOccurrences(of: " ", with: "%20")))\n\nAfter the picture.\n")
        let picture = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: result.url.appendingPathComponent(files[1]))))
        XCTAssertEqual(picture.pixelsWide, 556); XCTAssertEqual(picture.pixelsHigh, 556)
        // The gradient gets redder to the right and greener downwards.
        let corner = try XCTUnwrap(picture.colorAt(x: 540, y: 15)), other = try XCTUnwrap(picture.colorAt(x: 15, y: 540))
        XCTAssertGreaterThan(corner.redComponent, 0.8); XCTAssertLessThan(corner.greenComponent, 0.2); XCTAssertGreaterThan(other.greenComponent, 0.8)

        let word = try convert(source, option: "word"), unpacked = folder.appendingPathComponent("unpacked")
        try tool("/usr/bin/unzip", ["-q", word.path, "-d", unpacked.path])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: unpacked.appendingPathComponent("word/media").path).count, 1)
    }

    func testSlidesStaySeparate() throws {
        let slides = (1...3).map { number in { (_: CGContext, text: (String, CGFloat, CGFloat, String, CGFloat) -> Void) in
            text("Slide \(number)", 60, 440, self.bold, 36)
            text("A short point", 60, 350, self.body, 20)
            text("Another short point", 60, 320, self.body, 20)
        } }
        let result = try markdown(draw(CGSize(width: 960, height: 540), pages: slides))
        XCTAssertTrue(result.hasPrefix("# Slide 1\n\nA short point\n\nAnother short point\n\n---\n\n# Slide 2"), result)
    }

    func testLinksAndTurnedPages() throws {
        let document = try XCTUnwrap(PDFDocument(data: draw(pages: [{ _, text in text("Read the manual. Then go on", 60, 700, self.body, 12) }])))
        let page = try XCTUnwrap(document.page(at: 0))
        let note = PDFAnnotation(bounds: try XCTUnwrap(document.findString("manual", withOptions: []).first).bounds(for: page), forType: .link, withProperties: nil)
        note.url = URL(string: "https://example.com/a_(b)")
        page.addAnnotation(note)
        page.rotation = 180
        let source = folder.appendingPathComponent("link.pdf")
        XCTAssertTrue(document.write(to: source))
        XCTAssertEqual(try String(contentsOf: convert(source, option: "markdown"), encoding: .utf8), "Read the [manual](https://example.com/a_%28b%29). Then go on\n")
    }

    func testSignsThatMeanSomethingInMarkdownAreEscaped() throws {
        XCTAssertEqual(try markdown(draw(pages: [{ _, text in text("Pay *5* [x] a_b `c` <d> & more", 60, 700, self.body, 12) }])), "Pay \\*5\\* \\[x\\] a\\_b \\`c\\` \\<d> & more\n")
        XCTAssertEqual(WordWriter.xml("a<b & \"c\"\u{1}"), "a&lt;b &amp; &quot;c&quot;")
        XCTAssertEqual(ZipFile.checksum(Data("123456789".utf8)), 0xCBF4_3926)
    }

    func testScansAreExplained() throws {
        for option in ["word", "markdown"] { expectFailure(.isScan, try save(makePDF(pages: [""], picture: grainyPicture(50)), "scan.pdf"), option: option) }
    }

    func testLockedAndDamagedPDFsFail() throws {
        for option in ["word", "markdown"] { try checkBadPDFsAreRejected(option: option) }
    }
}
