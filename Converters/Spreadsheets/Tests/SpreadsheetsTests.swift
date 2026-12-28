import ConverterCore
import TestKit
import XCTest
@testable import SpreadsheetsConverter

final class SpreadsheetsTests: ConverterTestCase {
    override var converters: [any Converter] { SpreadsheetsConverter.converters }

    private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    /// A workbook in OpenDocument's plain form, which LibreOffice then turns into the type wanted.
    private func workbook(_ sheets: [(name: String, rows: String)], _ name: String) throws -> URL {
        let tables = sheets.map { "<table:table table:name=\"\($0.name)\">\($0.rows)</table:table>" }.joined()
        let source = """
            <?xml version="1.0" encoding="UTF-8"?><office:document xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:number="urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" office:version="1.3" office:mimetype="application/vnd.oasis.opendocument.spreadsheet"><office:automatic-styles><number:number-style style:name="N2"><number:number number:decimal-places="2" number:min-integer-digits="1"/></number:number-style><style:style style:name="two" style:family="table-cell" style:data-style-name="N2"/></office:automatic-styles><office:body><office:spreadsheet>\(tables)</office:spreadsheet></office:body></office:document>
            """
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("book-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let flat = temporary.appendingPathComponent("a.fods"), type = (name as NSString).pathExtension
        try Data(source.utf8).write(to: flat)
        try tool("/Applications/LibreOffice.app/Contents/MacOS/soffice", ["-env:UserInstallation=\(temporary.appendingPathComponent("p").absoluteString)", "--headless", "--convert-to", type, "--outdir", temporary.path, flat.path])
        return try save(Data(contentsOf: temporary.appendingPathComponent("a.\(type)")), name)
    }

    private func words(_ values: String...) -> String { "<table:table-row>" + values.map { "<table:table-cell office:value-type=\"string\"><text:p>\($0)</text:p></table:table-cell>" }.joined() + "</table:table-row>" }
    private let numbers = "<table:table-row><table:table-cell table:style-name=\"two\" office:value-type=\"float\" office:value=\"3.14159265\"/><table:table-cell office:value-type=\"float\" office:value=\"7\"/></table:table-row>"

    func testOneSheet() throws {
        let result = try output(workbook([("Data", words("Name, \"nick\"", "Zażółć") + numbers)], "one.xlsx"), option: "csv")
        XCTAssertEqual(result.url.lastPathComponent, "one.csv")
        XCTAssertEqual(try Data(contentsOf: result.url).prefix(3), Data([0xEF, 0xBB, 0xBF]), "accents need the mark for Excel")
        XCTAssertEqual(try read(result.url).replacingOccurrences(of: "\u{FEFF}", with: ""), "\"Name, \"\"nick\"\"\",Zażółć\n3.14159265,7\n")
    }

    func testSeveralSheets() throws {
        for name in ["many.xls", "many.ods"] {
            let result = try output(workbook([("First one", words("a", "b")), ("Second", numbers), ("Nothing", "<table:table-row><table:table-cell/></table:table-row>")], name), option: "csv")
            XCTAssertEqual(result.fileCount, 2)
            XCTAssertEqual(result.note, "2 sheets, each in its own file")
            XCTAssertEqual(try contents(result), ["First one.csv", "Second.csv"])
            XCTAssertEqual(try read(result.url.appendingPathComponent("First one.csv")), "a,b\n")
        }
        XCTAssertTrue(try names.contains("many 2"), "the second folder gets a new name")
    }

    private func sheet(_ url: URL) throws -> String {
        let unpacked = folder.appendingPathComponent("unpacked \(UUID().uuidString)")
        try tool("/usr/bin/unzip", ["-q", url.path, "-d", unpacked.path])
        for part in ["[Content_Types].xml", "_rels/.rels", "xl/workbook.xml", "xl/styles.xml", "xl/_rels/workbook.xml.rels", "xl/worksheets/sheet1.xml"] {
            XCTAssertNoThrow(try XMLDocument(contentsOf: unpacked.appendingPathComponent(part)), part)
        }
        return try read(unpacked.appendingPathComponent("xl/worksheets/sheet1.xml"))
    }

    func testCSVToExcel() throws {
        let file = try write("Code,Price,When,Share,Note\n007,3.10,2026-03-01,12.5%,\"two\nlines, <b> & \"\"q\"\"\"\n100,12.00,2026-03-01 06:00,5%,=1+1\n", "Sales: Q1.csv")
        let result = try convert(file, option: "excel"), xml = try sheet(result)
        if let target = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] { try Data(contentsOf: result).write(to: URL(fileURLWithPath: "\(target)/csv.xlsx")) }
        for part in ["s=\"1\" t=\"inlineStr\"><is><t xml:space=\"preserve\">Code<", ">007<", ">100<", "<v>3.10</v>", "<v>12.00</v>", "s=\"2\"><v>46082</v>", "s=\"3\"><v>46082.25</v>",
                     "<v>0.125</v>", "<v>0.05</v>", "two\nlines, &lt;b&gt; &amp; &quot;q&quot;", ">=1+1<", "state=\"frozen\""] {
            XCTAssertTrue(xml.contains(part), "\(part) in \(xml)")
        }
        // And back again, as LibreOffice understands it.
        let back = try read(convert(result, option: "csv"))
        XCTAssertEqual(back, "Code,Price,When,Share,Note\n007,3.1,2026-03-01,12.5%,\"two\nlines, <b> & \"\"q\"\"\"\n100,12,2026-03-01 06:00:00,5%,=1+1\n")
    }

    func testValues() {
        func check(_ text: String, _ cell: Cell, commas: Bool = false, line: UInt = #line) { XCTAssertEqual(Cell(text, commaIsDecimal: commas), cell, text, line: line) }
        check("0", .number("0", decimals: 0)); check("-42", .number("-42", decimals: 0)); check("0.50", .number("0.50", decimals: 2)); check(".5", .number("0.5", decimals: 1))
        check("1e-05", .number("1e-05", decimals: 0)); check("1.5E+3", .number("1.5E+3", decimals: 0)); check("0.30000000000000004", .number("0.30000000000000004", decimals: 17))
        check("3,14", .number("3.14", decimals: 2), commas: true); check("1,500", .text, commas: true); check("3,14", .text)
        check("2024-02-29", .date("45351")); check("2023-02-29", .text); check("1901-01-01", .date("367"))
        for text in ["", "007", "+447700900123", "1234567890123456", "12e5", "1-2", "3/4/2026", "1.2.3", "5 kg", "-", "1e", "٣", "NaN", "0x1F", "12:30", "--5"] { check(text, .text) }
    }

    func testSeparatorsAndEncodings() throws {
        XCTAssertEqual(try CSVTable(Data("a;b\n1,5;2\n".utf8)).rows, [["a", "b"], ["1,5", "2"]])
        XCTAssertEqual(try CSVTable(Data("sep=|\r\na|b,c\r\n".utf8)).rows, [["a", "b,c"]])
        XCTAssertEqual(try CSVTable(Data("a, b\tc\n".utf8), isTabbed: true).rows, [["a, b", "c"]])
        XCTAssertEqual(try CSVTable(XCTUnwrap("é,ł\n".data(using: .utf16))).rows, [["é", "ł"]])
        XCTAssertEqual(try CSVTable(Data([0xE9, 44, 98])).rows, [["é", "b"]])
        XCTAssertEqual(try CSVTable(Data("a,b\n\n\"\",c\n\n".utf8)).rows, [["a", "b"], [], ["", "c"]], "empty lines in the middle keep their place")
        XCTAssertEqual(Workbook.sheetName("a/b [c]: a very long name that never ends"), "a-b -c-- a very long name that")
    }

    func testLongFile() throws {
        let file = try write((1...60_000).map { "\($0),word \($0),\(Double($0) / 7)" }.joined(separator: "\n"), "long.csv")
        let xml = try sheet(convert(file, option: "excel"))
        XCTAssertEqual(xml.components(separatedBy: "<row ").count - 1, 60_000)
        XCTAssertTrue((progress.compactMap(\.fraction).max() ?? 0) > 0)
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.xlsx")
        XCTAssertEqual(try convert(write("x,1", "a.csv"), option: "excel").lastPathComponent, "a 2.xlsx")
        XCTAssertEqual(try read(existing), "mine")
    }

    func testBadFilesFailCleanly() throws {
        expectFailure(.empty, try save(Data(), "e.csv"), option: "excel")
        expectFailure(.empty, try write(" \n\n", "blank.csv"), option: "excel")
        expectFailure(.damaged, try save(Data([1, 0, 2, 0]), "b.csv"), option: "excel")
        expectFailure(.empty, try save(Data(), "e.xlsx"), option: "csv")
        expectFailure(.damaged, try write("not a workbook", "junk.xlsx"), option: "csv")
        let whole = try workbook([("Data", numbers)], "whole.xlsx")
        expectFailure(.damaged, try save(Data(contentsOf: whole).prefix(2000), "cut.xlsx"), option: "csv")
        expectFailure(.emptyWorkbook, try workbook([("Data", "<table:table-row><table:table-cell/></table:table-row>")], "none.xlsx"), option: "csv")
        expectFailure(.passwordProtected, try save(Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 600) + "EncryptedPackage".data(using: .utf16LittleEndian)!, "locked.xlsx"), option: "csv")
        XCTAssertFalse(try names.contains { $0.hasSuffix(".pdf") || $0 == "e 2.csv" || $0 == "junk.csv" || $0 == "cut.csv" })
    }
}
