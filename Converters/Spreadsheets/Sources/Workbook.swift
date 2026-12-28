import ConverterCore
import Foundation

/// Writes the parts of an Excel workbook with one sheet. Row by row, so that long files don't fill the memory.
enum Workbook {
    /// Excel allows 31 characters, without some signs.
    static func sheetName(_ name: String) -> String {
        let clean = String(name.map { "[]:*?/\\".contains($0) ? "-" : $0 })
        var short = clean.trimmingCharacters(in: CharacterSet(charactersIn: "' "))
        while short.utf16.count > 31 { short.removeLast() }
        short = short.trimmingCharacters(in: CharacterSet(charactersIn: "' "))
        return short.isEmpty || short.lowercased() == "history" ? "Sheet1" : short
    }

    static func write(_ table: CSVTable, sheet: String, to folder: URL, job: Job) throws {
        let columns = (0..<table.columns).map { index in Column(table, index) }
        // Headings: words on top of columns with something else, or simply words all over the first line.
        let first = table.rows[0]
        let hasHeadings = table.rows.count > 1 && first.contains { !$0.isEmpty } && first.allSatisfy { $0.isEmpty || Cell($0, commaIsDecimal: table.commaIsDecimal) == .text }

        // Style 0 is plain, 1 is for headings, 2 and 3 for dates; the rest are the number formats in use.
        var formats: [String] = []
        let styles = columns.map { column -> Int in
            guard let format = column.format else { return 0 }
            if !formats.contains(format) { formats.append(format) }
            return 4 + formats.firstIndex(of: format)!
        }
        func percentStyle(_ decimals: Int) -> Int {
            let format = "0" + (decimals > 0 ? "." + String(repeating: "0", count: min(decimals, 10)) : "") + "%"
            if !formats.contains(format) { formats.append(format) }
            return 4 + formats.firstIndex(of: format)!
        }

        let sheets = folder.appendingPathComponent("xl/worksheets")
        for place in [sheets, folder.appendingPathComponent("_rels"), folder.appendingPathComponent("xl/_rels")] {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        }
        let target = sheets.appendingPathComponent("sheet1.xml")
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw ConversionError.cannotWrite("no temporary file") }
        let handle = try FileHandle(forWritingTo: target)
        defer { try? handle.close() }
        var text = head + "<worksheet \(main)>"
        if hasHeadings { text += "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>" }
        text += "<cols>" + columns.enumerated().map { "<col min=\"\($0 + 1)\" max=\"\($0 + 1)\" width=\"\(min(max($1.longest + 3, 9), 60))\" customWidth=\"1\"/>" }.joined() + "</cols><sheetData>"
        for (r, row) in table.rows.enumerated() where !row.isEmpty {
            text += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() where !value.isEmpty {
                let place = columns[c].name + String(r + 1), cell = columns[c].isCodes || (hasHeadings && r == 0) ? .text : Cell(value, commaIsDecimal: table.commaIsDecimal)
                switch cell {
                case .text:
                    // A cell holds 32,767 characters at most.
                    text += "<c r=\"\(place)\"\(hasHeadings && r == 0 ? " s=\"1\"" : "") t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(value.utf16.count > 32_000 ? String(value.prefix(16_000)) : value))</t></is></c>"
                case .number(let number, _): text += "<c r=\"\(place)\"\(styles[c] == 0 ? "" : " s=\"\(styles[c])\"")><v>\(number)</v></c>"
                case .percent(let number, let decimals): text += "<c r=\"\(place)\" s=\"\(percentStyle(decimals))\"><v>\(number)</v></c>"
                case .date(let number): text += "<c r=\"\(place)\" s=\"2\"><v>\(number)</v></c>"
                case .dateTime(let number): text += "<c r=\"\(place)\" s=\"3\"><v>\(number)</v></c>"
                }
            }
            text += "</row>"
            if text.utf8.count > 1 << 20 {
                if job.isCancelled { throw ConversionError.cancelled }
                job.report(Double(r) / Double(table.rows.count), "Writing the sheet")
                try handle.write(contentsOf: Data(text.utf8))
                text = ""
            }
        }
        try handle.write(contentsOf: Data((text + "</sheetData></worksheet>").utf8))

        func add(_ name: String, _ content: String) throws { try Data((head + content).utf8).write(to: folder.appendingPathComponent(name)) }
        try add("[Content_Types].xml", "<Types xmlns=\"\(package)/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
            + "<Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(kind).sheet.main+xml\"/>"
            + "<Override PartName=\"/xl/styles.xml\" ContentType=\"\(kind).styles+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"\(kind).worksheet+xml\"/></Types>")
        try add("_rels/.rels", "<Relationships xmlns=\"\(package)/relationships\"><Relationship Id=\"book\" Type=\"\(office)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        try add("xl/workbook.xml", "<workbook \(main) xmlns:r=\"\(office)\"><sheets><sheet name=\"\(escape(sheet))\" sheetId=\"1\" r:id=\"sheet1\"/></sheets></workbook>")
        try add("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"\(package)/relationships\"><Relationship Id=\"styles\" Type=\"\(office)/styles\" Target=\"styles.xml\"/>"
            + "<Relationship Id=\"sheet1\" Type=\"\(office)/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>")
        try add("xl/styles.xml", stylesheet(formats))
    }

    private struct Column {
        let name: String
        /// In a column with codes such as "007", "100" is a code too.
        let isCodes: Bool
        /// Prices such as 3.10 keep their zero if the whole column has two decimals.
        let format: String?
        let longest: Int

        init(_ table: CSVTable, _ index: Int) {
            var rest = index + 1, name = "", isCodes = false, longest = 0, decimals: Set<Int> = []
            while rest > 0 { name = String(UnicodeScalar(UInt8(65 + (rest - 1) % 26))) + name; rest = (rest - 1) / 26 }
            for row in table.rows where row.indices.contains(index) && !row[index].isEmpty {
                let value = row[index]
                longest = max(longest, min(value.utf8.count, 60))
                if value.utf8.first == 48, value.utf8.count > 1, value.utf8.allSatisfy({ (48...57).contains($0) }) { isCodes = true }
                if case .number(_, let count) = Cell(value, commaIsDecimal: table.commaIsDecimal) { decimals.insert(count) }
            }
            (self.name, self.isCodes, self.longest) = (name, isCodes, longest)
            format = decimals.count == 1 && (1...6).contains(decimals.first!) ? "0." + String(repeating: "0", count: decimals.first!) : nil
        }
    }

    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n", main = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", package = "http://schemas.openxmlformats.org/package/2006"
    private static let kind = "application/vnd.openxmlformats-officedocument.spreadsheetml"

    static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "\r": result += "&#13;"
            // XML has no way to write these.
            case _ where (scalar.value < 32 && scalar != "\t" && scalar != "\n") || scalar.value == 0xFFFE || scalar.value == 0xFFFF: break
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func stylesheet(_ formats: [String]) -> String {
        let all = ["yyyy\\-mm\\-dd", "yyyy\\-mm\\-dd\\ hh:mm:ss"] + formats
        let own = all.enumerated().map { "<numFmt numFmtId=\"\(164 + $0)\" formatCode=\"\(escape($1))\"/>" }.joined()
        let cells = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/>"
            + all.indices.map { "<xf numFmtId=\"\(164 + $0)\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>" }.joined()
        return "<styleSheet \(main)><numFmts count=\"\(all.count)\">\(own)</numFmts>"
            + "<fonts count=\"2\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>"
            + "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
            + "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"\(2 + all.count)\">\(cells)</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
    }
}
