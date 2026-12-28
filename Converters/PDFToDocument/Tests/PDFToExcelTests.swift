import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import PDFToDocumentConverter

final class PDFToExcelTests: ConverterTestCase {
    override var converters: [any Converter] { PDFToDocumentConverter.converters }

    /// Pages of A4 with tables drawn with lines, each at a height, and lines of text.
    private func draw(_ pages: [(tables: [(CGFloat, [[String]])], text: [(String, CGFloat)])]) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        func write(_ text: String, _ x: CGFloat, _ y: CGFloat) {
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 12)!])), context)
        }
        for page in pages {
            context.beginPDFPage(nil)
            for (text, y) in page.text { write(text, 60, y) }
            for (top, rows) in page.tables {
                let width = 450 / CGFloat(rows[0].count)
                for r in 0...rows.count { context.move(to: CGPoint(x: 60, y: top - CGFloat(r) * 25)); context.addLine(to: CGPoint(x: 510, y: top - CGFloat(r) * 25)) }
                for c in 0...rows[0].count { context.move(to: CGPoint(x: 60 + CGFloat(c) * width, y: top)); context.addLine(to: CGPoint(x: 60 + CGFloat(c) * width, y: top - CGFloat(rows.count) * 25)) }
                context.strokePath()
                for (r, row) in rows.enumerated() { for (c, text) in row.enumerated() where !text.isEmpty { write(text, 66 + CGFloat(c) * width, top - 17 - CGFloat(r) * 25) } }
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    func testTablesBecomeSheets() throws {
        let sales = [["Item", "Code", "Price", "Share"], ["Apples & pears", "007", "£1,234.50", "12.5%"], ["Plums", "031", "(£20.00)", "7%"]]
        let more = [["Item", "Code", "Price", "Share"], ["Cherries", "100", "£3.10", "80.5%"]]
        let other = [["Year", "People"], ["2024", "1,500"], ["2025", "1,750"]]
        let file = try save(draw([([(700, sales)], [("Some words come first in this report.", 760)]), ([(780, more), (500, other)], [("Something else entirely.", 560)])]), "a.pdf")
        let result = try output(file, option: "excel")
        XCTAssertEqual(result.url.lastPathComponent, "a.xlsx")
        XCTAssertTrue(result.note?.hasPrefix("2 tables") == true, result.note ?? "")
        if let target = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] { try? Data(contentsOf: result.url).write(to: URL(fileURLWithPath: "\(target)/excel.xlsx")) }

        let unpacked = folder.appendingPathComponent("unpacked")
        try tool("/usr/bin/unzip", ["-q", result.url.path, "-d", unpacked.path])
        for part in ["[Content_Types].xml", "_rels/.rels", "xl/workbook.xml", "xl/styles.xml", "xl/_rels/workbook.xml.rels", "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml"] {
            XCTAssertNoThrow(try XMLDocument(contentsOf: unpacked.appendingPathComponent(part)), part)
        }
        let one = try String(contentsOf: unpacked.appendingPathComponent("xl/worksheets/sheet1.xml"), encoding: .utf8)
        // The second page's part joins the first, without its headings.
        XCTAssertEqual(one.components(separatedBy: "<row ").count - 1, 4)
        for part in [">Apples &amp; pears<", ">007<", "<v>1234.5</v>", "<v>0.125</v>", "<v>-20.0</v>", ">Cherries<", ">100<", "<v>3.1</v>"] { XCTAssertTrue(one.contains(part), "\(part) not in \(one)") }
        let two = try String(contentsOf: unpacked.appendingPathComponent("xl/worksheets/sheet2.xml"), encoding: .utf8)
        for part in ["<v>2024.0</v>", "<v>1500.0</v>"] { XCTAssertTrue(two.contains(part), "\(part) not in \(two)") }
    }

    func testNumbers() {
        func check(_ text: String, _ value: Double?, _ format: String? = nil, commas: Bool = false, line: UInt = #line) {
            let number = NumberValue(text, commaIsDecimal: commas)
            XCTAssertEqual(number?.value, value, text, line: line)
            XCTAssertEqual(number?.format, format, text, line: line)
        }
        check("0", 0); check("42", 42); check("−5", -5); check("3.10", 3.1, "0.00"); check("1,234,567", 1_234_567, "#,##0")
        check("$ 9.99", 9.99, "\"$\"0.00"); check("-£5", -5, "\"£\"0"); check("(1,000)", -1000, "#,##0"); check("15 %", 0.15, "0%")
        check("1.234,50 €", 1234.5, "#,##0.00\" €\"", commas: true); check("1.234", 1234, "#,##0", commas: true)
        for text in ["", "007", "(1)", "12/03/2025", "020 7946 0000", "1.2.3", "12,34", "1e5", "5 kg", "A1", "12345678901234567", "½", "-", "٣"] { check(text, nil) }
        XCTAssertTrue(NumberValue.usesCommas([["a", "3,14"]])); XCTAssertTrue(NumberValue.usesCommas([["1.234,50 €"]]))
        XCTAssertFalse(NumberValue.usesCommas([["1,234", "1.5", "Paris, 12"]]))
        XCTAssertEqual([0, 25, 26, 701, 702].map(ExcelWriter.column), ["A", "Z", "AA", "ZZ", "AAA"])
    }

    func testWithoutTables() throws {
        let file = try save(draw([([], [("Only a line of words here.", 700)])]), "words.pdf")
        expectFailure(.noTables, file, option: "excel")
        // A box around some words.
        expectFailure(.noTables, try save(draw([([(700, [["Please note"], ["Mind the gap"]])], [("Words", 760)])]), "box.pdf"), option: "excel")
        expectFailure(.isScan, try save(makePDF(pages: [""], picture: grainyPicture(200)), "scan.pdf"), option: "excel")
        XCTAssertEqual(try names, ["box.pdf", "scan.pdf", "words.pdf"])
    }

    func testBadFiles() throws { try checkBadPDFsAreRejected(option: "excel") }
}
