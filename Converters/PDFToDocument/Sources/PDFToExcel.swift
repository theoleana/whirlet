import ConverterCore
import Foundation

/// The tables of a PDF, each on a sheet of its own.
struct PDFToExcel: FileConverter {
    let info = ConverterInfo(id: "pdf-to-excel", option: .excel, accepts: ["pdf"], produces: ["xlsx"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let tables = Self.tables(in: try DocumentReader.read(file, job: job))
        guard !tables.isEmpty else { throw ConversionError.noTables }
        let url = try job.save(try ExcelWriter.data(tables), beside: file, type: "xlsx")
        return Output(url: url, note: tables.count == 1 ? "1 table. Check it against the PDF" : "\(tables.count) tables, one on each sheet. Check them against the PDF")
    }

    /// A table that runs on over the next page comes back in one piece.
    static func tables(in document: Document) -> [[[String]]] {
        var result: [[[String]]] = [], isRunning = false
        for block in document.blocks {
            switch block {
            case .table(let cells):
                var rows = cells.map { $0.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) } }.filter { !$0.allSatisfy(\.isEmpty) }
                // Empty columns come from double lines. A single column is a box around text, not a table.
                let used = (rows.first?.indices).map { $0.filter { column in rows.contains { $0.indices.contains(column) && !$0[column].isEmpty } } } ?? []
                guard used.count > 1 else { isRunning = false; continue }
                rows = rows.map { row in used.map { row.indices.contains($0) ? row[$0] : "" } }
                if isRunning, let last = result.last, last[0].count == rows[0].count {
                    if rows[0] == last[0] { rows.removeFirst() }  // The headings again.
                    result[result.count - 1] += rows
                } else { result.append(rows) }
                isRunning = true
            case .pageBreak: break
            default: isRunning = false
            }
        }
        return result
    }
}

/// A number as Excel wants it: the value, and how to show it.
struct NumberValue: Equatable {
    let value: Double
    /// Nil for a plain whole number.
    let format: String?

    /// Nil for anything that isn't surely a number. "007", dates and phone numbers stay text, so nothing gets lost.
    init?(_ text: String, commaIsDecimal: Bool = false) {
        var rest = text.replacingOccurrences(of: "\u{A0}", with: " ").trimmingCharacters(in: .whitespaces)
        var isNegative = false, isPercent = false, before = "", after = ""
        // Accountants write -5.00 as (5.00). A plain "(1)" is more likely a footnote.
        if rest.hasPrefix("("), rest.hasSuffix(")"), rest.contains(where: { ".,£$€¥".contains($0) }) { isNegative = true; rest = String(rest.dropFirst().dropLast()) }
        func takeSign() {
            if let first = rest.first, "-−–+".contains(first), !isNegative { isNegative = first != "+"; rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces) }
        }
        takeSign()
        if let first = rest.first, "£$€¥".contains(first) {
            before = "\"\(first)\""; rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
            takeSign()
        } else if let last = rest.last, "£$€¥".contains(last) { after = "\" \(last)\""; rest = String(rest.dropLast()).trimmingCharacters(in: .whitespaces) }
        if rest.hasSuffix("%") { isPercent = true; rest = String(rest.dropLast()).trimmingCharacters(in: .whitespaces) }

        let (group, point) = commaIsDecimal ? ("\\.", ",") : (",", "\\.")
        func matches(_ pattern: String) -> Bool { rest.range(of: "^\(pattern)$", options: .regularExpression) != nil }
        let isGrouped = matches("[1-9]\\d{0,2}(\(group)\\d{3})+(\(point)\\d+)?")
        guard isGrouped || matches("(0|[1-9]\\d*)(\(point)\\d+)?") || matches("\(point)\\d+"), rest.filter(\.isNumber).count <= 15,
              rest.allSatisfy(\.isASCII) else { return nil }
        let plain = commaIsDecimal ? rest.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") : rest.replacingOccurrences(of: ",", with: "")
        guard let number = Double(plain) else { return nil }
        let decimals = plain.firstIndex(of: ".").map { plain.distance(from: $0, to: plain.endIndex) - 1 } ?? 0
        value = (isNegative ? -number : number) / (isPercent ? 100 : 1)
        let hasMark = isPercent || !(before + after).isEmpty
        format = !isGrouped && decimals == 0 && !hasMark ? nil
            : before + (isGrouped ? "#,##0" : "0") + (decimals > 0 ? "." + String(repeating: "0", count: decimals) : "") + (isPercent ? "%" : "") + after
    }

    /// Much of Europe writes 1.234,50. Only a table that surely does so is read that way.
    static func usesCommas(_ rows: [[String]]) -> Bool {
        rows.joined().contains { $0.range(of: #"^\D{0,3}(\d{1,3}(\.\d{3})+,\d+|\d+,(\d{1,2}|\d{4,}))\D{0,3}$"#, options: .regularExpression) != nil }
    }
}

enum ExcelWriter {
    static func data(_ tables: [[[String]]]) throws -> Data {
        // Style 0 is plain, 1 wraps long text, 2 is for headings; the rest are the number formats in use.
        var formats: [String] = [], sheets: [String] = []
        for rows in tables {
            let commas = NumberValue.usesCommas(rows)
            let hasHeadings = rows.count > 1 && rows[0].contains { !$0.isEmpty } && rows[0].allSatisfy { NumberValue($0, commaIsDecimal: commas) == nil }
            let columns = rows.map(\.count).max() ?? 1
            // In a column of codes such as "007", "100" is a code too.
            let codes = Set((0..<columns).filter { c in rows.contains { $0.indices.contains(c) && $0[c].range(of: "^0[0-9]+$", options: .regularExpression) != nil } })
            var body = ""
            for (r, row) in rows.enumerated() {
                body += "<row r=\"\(r + 1)\">"
                for (c, text) in row.enumerated() where !text.isEmpty {
                    let place = "\(column(c))\(r + 1)", isHeading = hasHeadings && r == 0
                    if !isHeading, !codes.contains(c), let number = NumberValue(text, commaIsDecimal: commas) {
                        var style = 0
                        if let format = number.format {
                            if !formats.contains(format) { formats.append(format) }
                            style = 3 + formats.firstIndex(of: format)!
                        }
                        body += "<c r=\"\(place)\" s=\"\(style)\"><v>\(number.value)</v></c>"
                    } else {
                        // A cell holds 32,767 characters at most.
                        body += "<c r=\"\(place)\" s=\"\(isHeading ? 2 : 1)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(WordWriter.xml(String(text.prefix(32_000))))</t></is></c>"
                    }
                }
                body += "</row>"
            }
            let widths = (0..<columns).map { c -> String in
                let longest = rows.compactMap { $0.indices.contains(c) ? $0[c].count : nil }.max() ?? 0
                return "<col min=\"\(c + 1)\" max=\"\(c + 1)\" width=\"\(min(max(longest + 3, 9), 60))\" customWidth=\"1\"/>"
            }.joined()
            let view = hasHeadings ? "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>" : ""
            sheets.append("\(view)<cols>\(widths)</cols><sheetData>\(body)</sheetData>")
        }

        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n", main = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
        let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", package = "http://schemas.openxmlformats.org/package/2006"
        let kind = "application/vnd.openxmlformats-officedocument.spreadsheetml"
        let numbers = sheets.indices.map { $0 + 1 }
        var zip = ZipFile()
        func add(_ name: String, _ content: String) throws { try zip.add(name, Data((head + content).utf8)) }
        try add("[Content_Types].xml", "<Types xmlns=\"\(package)/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
            + "<Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(kind).sheet.main+xml\"/>"
            + "<Override PartName=\"/xl/styles.xml\" ContentType=\"\(kind).styles+xml\"/>"
            + numbers.map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"\(kind).worksheet+xml\"/>" }.joined() + "</Types>")
        try add("_rels/.rels", "<Relationships xmlns=\"\(package)/relationships\"><Relationship Id=\"book\" Type=\"\(office)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        try add("xl/workbook.xml", "<workbook \(main) xmlns:r=\"\(office)\"><sheets>"
            + numbers.map { "<sheet name=\"Table \($0)\" sheetId=\"\($0)\" r:id=\"sheet\($0)\"/>" }.joined() + "</sheets></workbook>")
        try add("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"\(package)/relationships\"><Relationship Id=\"styles\" Type=\"\(office)/styles\" Target=\"styles.xml\"/>"
            + numbers.map { "<Relationship Id=\"sheet\($0)\" Type=\"\(office)/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined() + "</Relationships>")
        try add("xl/styles.xml", styles(formats, main))
        for (number, sheet) in Swift.zip(numbers, sheets) { try add("xl/worksheets/sheet\(number).xml", "<worksheet \(main)>\(sheet)</worksheet>") }
        return zip.finish()
    }

    /// A, B … Z, AA, AB …
    static func column(_ index: Int) -> String {
        var rest = index + 1, name = ""
        while rest > 0 { name = String(UnicodeScalar(UInt8(65 + (rest - 1) % 26))) + name; rest = (rest - 1) / 26 }
        return name
    }

    private static func styles(_ formats: [String], _ main: String) -> String {
        let own = formats.enumerated().map { "<numFmt numFmtId=\"\(164 + $0.offset)\" formatCode=\"\(WordWriter.xml($0.element))\"/>" }.joined()
        let cells = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
            + "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyAlignment=\"1\"><alignment vertical=\"top\" wrapText=\"1\"/></xf>"
            + "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment vertical=\"top\" wrapText=\"1\"/></xf>"
            + formats.indices.map { "<xf numFmtId=\"\(164 + $0)\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>" }.joined()
        return "<styleSheet \(main)>" + (formats.isEmpty ? "" : "<numFmts count=\"\(formats.count)\">\(own)</numFmts>")
            + "<fonts count=\"2\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>"
            + "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
            + "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"\(3 + formats.count)\">\(cells)</cellXfs>"
            + "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
    }
}

extension ConversionError {
    static let noTables = ConversionError("I couldn't find a table in it")
}
