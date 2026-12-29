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

    // MARK: Workbooks read without LibreOffice

    /// A workbook made by hand, zipped as Excel would.
    private func book(_ sheets: [(name: String, rows: String)], _ name: String, formats: [String] = [], strings: String = "", properties: String = "", prefix: String = "") throws -> URL {
        let parts = folder.appendingPathComponent("parts \(UUID().uuidString)"), main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        defer { try? FileManager.default.removeItem(at: parts) }
        func part(_ path: String, _ text: String) throws {
            let url = parts.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((prefix + text).utf8).write(to: url)
        }
        let kind = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        func link(_ id: String, _ type: String, _ target: String) -> String { "<Relationship Id=\"\(id)\" Type=\"\(kind)/\(type)\" Target=\"\(target)\"/>" }
        func links(_ all: String) -> String { "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(all)</Relationships>" }
        try part("_rels/.rels", links(link("a", "officeDocument", "xl/workbook.xml")))
        try part("xl/_rels/workbook.xml.rels", links(sheets.indices.map { link("s\($0)", "worksheet", "worksheets/s\($0).xml") }.joined() + link("t", "styles", "/xl/styles.xml") + link("u", "sharedStrings", "sharedStrings.xml")))
        try part("xl/workbook.xml", "<x:workbook xmlns:x=\"\(main)\" xmlns:q=\"\(kind)\"><x:workbookPr \(properties)/><x:sheets>" + sheets.enumerated().map { "<x:sheet name=\"\($1.name)\" sheetId=\"\($0 + 1)\" q:id=\"s\($0)\"/>" }.joined() + "</x:sheets></x:workbook>")
        let codes = formats.enumerated().map { "<numFmt numFmtId=\"\(200 + $0)\" formatCode=\"\($1.replacingOccurrences(of: "\"", with: "&quot;"))\"/>" }.joined()
        try part("xl/styles.xml", "<styleSheet xmlns=\"\(main)\"><numFmts>\(codes)</numFmts><cellStyleXfs><xf numFmtId=\"14\"/></cellStyleXfs><cellXfs><xf numFmtId=\"0\"/>\(formats.indices.map { "<xf numFmtId=\"\(200 + $0)\"/>" }.joined())<xf numFmtId=\"14\"/></cellXfs></styleSheet>")
        try part("xl/sharedStrings.xml", "<sst xmlns=\"\(main)\">\(strings)</sst>")
        for (index, sheet) in sheets.enumerated() { try part("xl/worksheets/s\(index).xml", "<worksheet xmlns=\"\(main)\"><sheetData>\(sheet.rows)</sheetData></worksheet>") }
        let file = folder.appendingPathComponent(name)
        try tool("/bin/sh", ["-c", "cd \"$1\" && zip -qr \"$2\" .", "sh", parts.path, file.path])
        return file
    }

    private func csv(_ file: URL, region: String = "en_GB") throws -> String {
        ExcelToCSV.locale = Locale(identifier: region)
        defer { ExcelToCSV.locale = .current }
        return try read(convert(file, option: "csv")).replacingOccurrences(of: "\u{FEFF}", with: "")
    }

    func testCells() throws {
        let strings = "<si><t>a, \"b\"</t></si><si><r><t xml:space=\"preserve\">rich </t></r><r><t>£</t></r><rPh><t>no</t></rPh></si><si><t>one\ntwo</t></si>"
        let rows = """
            <row r="2"><c r="B2" t="s"><v>0</v></c><c r="C2" t="s"><v>1</v></c><c r="D2" t="s"><v>2</v></c></row>
            <row r="3"><c t="inlineStr"><is><t>x_x0041_</t></is></c><c t="b"><v>1</v></c><c t="e"><v>#N/A</v></c><c r="E3" s="1"/></row>
            <row r="5"><c r="A5"><f>1+1</f><v>77.5</v></c><c r="B5" t="str"><f>A1</f><v>saved</v></c><c r="C5"><f>2+2</f></c><c r="D5" t="s"><v>99</v></c></row>
            """
        XCTAssertEqual(try csv(book([("Data", rows), ("Empty", "")], "cells.xlsx", formats: ["0.00"], strings: strings)), ",,,\n,\"a, \"\"b\"\"\",rich £,\"one\ntwo\"\nxA,TRUE,#N/A,\n,,,\n77.5,saved,,\n")
    }

    /// What LibreOffice 26.8 gave for the same cells, with an English (UK) region.
    func testNumbersAndDatesAsLibreOfficeWroteThem() throws {
        let cases: [(String, String, String)] = [
            ("General", "0.30000000000000004", "0.3"), ("General", "12345678901234567890", "1.23456789012346E+019"), ("General", "0.0000012345", "0.0000012345"), ("General", "1E-15", "1E-015"),
            ("General", "1234567890123456", "1234567890123456"), ("General", "33333333333333.332", "33333333333333.3"), ("General", "-1e-7", "-0.0000001"), ("General", "1.5E300", "1.5E+300"),
            ("0.00;[Red](0.00)", "-3", "-3"), ("\"£\"#,##0.00", "1234.5", "1234.5"), ("[$£-809]#,##0.00", "1234.5", "1234.5"), ("0\" days\"", "5", "5"), ("# ?/?", "0.75", "0.75"), ("0.00E+00", "123456789", "123456789"),
            ("0%", "0.125", "12.5%"), ("0%", "0.07", "7%"), ("0.0%;-0.0%", "-0.5", "-50%"),
            ("yyyy-mm-dd", "46037", "2026-01-15"), ("yyyy\\-mm\\-dd;@", "46037", "2026-01-15"), ("d mmmm yyyy", "46037", "15/01/2026"), ("mmm-yy", "46037", "15/01/2026"), ("ddd", "46037", "15/01/2026"),
            ("dd/mm/yyyy hh:mm", "46037", "15/01/2026 00:00:00"), ("yyyy-mm-dd hh:mm", "46037.99999999", "2026-01-15 23:59:59"), ("dd.mm.yyyy", "46037.573263888889", "15/01/2026 13:45:30"),
            ("[$-409]d-mmm-yy;@", "46037", "01/15/2026"), ("[$-407]dd.mm.yyyy", "46037", "15.01.2026"), ("dd/mm/yyyy", "0", "30/12/1899"), ("dd/mm/yyyy", "60", "28/02/1900"), ("dd/mm/yyyy", "-46037", "13/12/1773"), ("dd/mm/yyyy", "2958465", "31/12/9999"),
            ("hh:mm:ss", "0.573263888888889", "13:45:30"), ("h:mm AM/PM", "0.5", "12:00:00"), ("[h]:mm:ss", "1.75", "42:00:00"), ("mm:ss.0", "0.0106", "15:15.84"), ("mm:ss", "0.0104166666666667", "00:15:00"),
            ("hh:mm:ss.000", "0.51234567", "12:17:46.665888"), ("h:mm", "-0.25", "-06:00:00"), ("h:mm", "46037.573263888889", "15/01/2026 13:45:30"),
        ]
        let rows = cases.enumerated().map { "<row><c s=\"\($0 + 1)\"><v>\($1.1)</v></c></row>" }.joined()
        let lines = try csv(book([("D", rows)], "n.xlsx", formats: cases.map(\.0))).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, cases.count)
        for (line, one) in zip(lines, cases) { XCTAssertEqual(line, one.2, "\(one.0) \(one.1)") }
        let date = "<row><c s=\"1\"><v>44575</v></c></row>"
        XCTAssertEqual(try csv(book([("D", date)], "mac.xlsx", properties: "date1904=\"1\"")), "15/01/2026\n")
        XCTAssertEqual(try csv(book([("D", date)], "us.xlsx"), region: "en_US"), "01/14/2022\n")
    }

    /// The same workbook through both, if LibreOffice is here.
    func testSameAsLibreOffice() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/Applications/LibreOffice.app"), "LibreOffice is not installed")
        let all = try convert(workbook([("Data", words("Name, \"nick\"", "Zażółć £") + numbers)], "same.xlsx"), option: "csv")
        let old = try convert(workbook([("Data", words("Name, \"nick\"", "Zażółć £") + numbers)], "same.ods"), option: "csv")
        XCTAssertEqual(try Data(contentsOf: all), try Data(contentsOf: old))
    }

    func testHostileWorkbooks() throws {
        let row = "<row><c><v>1</v></c></row>"
        let entity = try book([("D", row)], "entity.xlsx", prefix: "<!DOCTYPE x [<!ENTITY a SYSTEM \"file:///etc/passwd\">]>")
        expectFailure(.damaged, entity, option: "csv")
        // A few kilobytes that unpack to far more.
        let bomb = try Data(contentsOf: book([("D", "<!--" + String(repeating: "a", count: 3_000_000) + "-->" + row)], "bomb.xlsx"))
        XCTAssertLessThan(bomb.count, 20_000)
        XCTAssertThrowsError(try { var reader = try WorkbookReader(bomb, job: Job(), limit: 1_000_000); return try reader.sheets() }()) { XCTAssertEqual($0 as? ConversionError, .tooMuchInside) }
        // One cell in the far corner.
        expectFailure(.tooMuchInside, try book([("D", "<row r=\"1048576\"><c r=\"XFD1048576\"><v>1</v></c></row>")], "corner.xlsx"), option: "csv")
        // Damage anywhere gives a message, never a crash.
        let whole = try Data(contentsOf: book([("D", row)], "whole.xlsx"))
        for place in stride(from: 0, to: whole.count, by: 7) {
            var broken = whole
            broken[place] ^= 0xFF
            _ = try? { var reader = try WorkbookReader(broken, job: Job()); return try reader.sheets() }()
            _ = try? { var reader = try WorkbookReader(whole.prefix(place), job: Job()); return try reader.sheets() }()
        }
    }

    func testStoppingALargeWorkbook() throws {
        let rows = (1...150_000).map { "<row r=\"\($0)\"><c><v>\($0)</v></c><c><v>0.5</v></c><c><v>3</v></c><c><v>4</v></c></row>" }.joined()
        try checkStoppingLeavesNothing([book([("D", rows)], "large.xlsx")], option: "csv", after: 0.15)
    }
}
