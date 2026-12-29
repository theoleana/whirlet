import ConverterCore
import Foundation

/// The values in an Excel workbook (.xlsx, .xlsm). Formulas give the results that Excel saved with them; nothing is calculated,
/// no macro runs, and nothing outside the file is read.
struct WorkbookReader {
    /// Far more than Excel itself writes for its largest sheets of ordinary data.
    static let limit = 1_500_000_000
    private var zip: ZipArchive
    private let job: Job, locale: Locale

    init(_ data: Data, job: Job, locale: Locale = .current, limit: Int = WorkbookReader.limit) throws {
        zip = try ZipArchive(data, limit: limit)
        (self.job, self.locale) = (job, locale)
    }

    /// Each sheet with something in it, hidden ones too, as CSV with commas.
    mutating func sheets() throws -> [(name: String, data: Data)] {
        let start = try links(of: "").first { $0.value.type == "officeDocument" }?.value.path ?? "xl/workbook.xml"
        guard let part = try zip.read(start) else { throw ConversionError.damaged }
        let book = BookParser(), links = try links(of: start)
        try book.read(part, job)
        guard !book.sheets.isEmpty else { throw ConversionError.damaged }
        func path(_ type: String) -> String? { links.values.first { $0.type == type }?.path }
        let styles = StyleParser(), strings = StringParser()
        if let path = path("styles"), let part = try zip.read(path) { try styles.read(part, job) }
        if let path = path("sharedStrings"), let part = try zip.read(path, isStopped: { [job] in job.isCancelled }) { try strings.read(part, job) }
        let format = ValueFormat(locale: locale, startsIn1904: book.startsIn1904), looks = styles.looks

        var result: [(String, Data)] = []
        for (index, sheet) in book.sheets.enumerated() {
            job.report(Double(index) / Double(book.sheets.count), "Reading “\(sheet.name)”")
            guard let link = links[sheet.link], link.type == "worksheet" else { continue }  // Charts have sheets of their own.
            guard let part = try zip.read(link.path, isStopped: { [job] in job.isCancelled }) else { throw ConversionError.damaged }
            let cells = SheetParser(strings: strings.strings, looks: looks, format: format)
            try cells.read(part, job)
            if let data = try cells.csv() { result.append((sheet.name, data)) }
        }
        return result
    }

    /// The parts that a part refers to, by id.
    private mutating func links(of path: String) throws -> [String: (type: String, path: String)] {
        let folder = (path as NSString).deletingLastPathComponent
        let list = [folder, "_rels", "\((path as NSString).lastPathComponent).rels"].filter { !$0.isEmpty }.joined(separator: "/")
        guard let part = try zip.read(list) else { return [:] }
        let parser = LinkParser()
        try parser.read(part, job)
        return parser.links.mapValues { type, target in
            var parts = target.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
            for step in target.split(separator: "/") where step != "." { if step == ".." { _ = parts.popLast() } else { parts.append(String(step)) } }
            return (type, parts.joined(separator: "/"))
        }
    }
}

/// Calls `start` and `end` with names without prefixes. Never follows a reference to anything outside the text.
private class PartParser: NSObject, XMLParserDelegate {
    private var job: Job?, seen = 0
    /// The text since it was last emptied.
    var text = ""
    var wantsText = false

    func read(_ data: Data, _ job: Job) throws {
        // Office never writes a DOCTYPE. In one, a few lines could stand for gigabytes, or for another file.
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: "<!DOCTYPE".data(using: .utf16LittleEndian)!) == nil,
              data.range(of: "<!DOCTYPE".data(using: .utf16BigEndian)!) == nil else { throw ConversionError.damaged }
        self.job = job
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        let isWhole = parser.parse()
        if job.isCancelled { throw ConversionError.cancelled }
        guard isWhole else { throw ConversionError.damaged }
    }

    func start(_ name: String, _ attributes: [String: String]) {}
    func end(_ name: String) {}

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        seen += 1
        if seen % 4096 == 0, job?.isCancelled == true { return parser.abortParsing() }
        start(name, attributes)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { end(name) }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if wantsText { text += string } }
}

private final class LinkParser: PartParser {
    var links: [String: (type: String, path: String)] = [:]

    override func start(_ name: String, _ attributes: [String: String]) {
        guard name == "Relationship", attributes["TargetMode"] != "External", let id = attributes["Id"], let type = attributes["Type"], let target = attributes["Target"] else { return }
        links[id] = (type.components(separatedBy: "/").last ?? "", target.removingPercentEncoding ?? target)
    }
}

private final class BookParser: PartParser {
    var sheets: [(name: String, link: String)] = []
    var startsIn1904 = false

    override func start(_ name: String, _ attributes: [String: String]) {
        if name == "workbookPr" { startsIn1904 = ["1", "true"].contains(attributes["date1904"] ?? "") }
        // The prefix is usually "r", but a file may choose another.
        if name == "sheet", let link = attributes.first(where: { $0.key.hasSuffix(":id") })?.value { sheets.append((attributes["name"] ?? "", link)) }
    }
}

private final class StyleParser: PartParser {
    private var codes: [Int: String] = [:], used: [Int] = [], isInside = false
    var looks: [ValueFormat.Look] {
        var known: [Int: ValueFormat.Look] = [:]
        return used.map { id in
            if let look = known[id] { return look }
            let look = codes[id].map(ValueFormat.Look.init) ?? ValueFormat.Look(builtIn: id)
            known[id] = look
            return look
        }
    }

    override func start(_ name: String, _ attributes: [String: String]) {
        if name == "numFmt", let id = attributes["numFmtId"].flatMap({ Int($0) }) { codes[id] = attributes["formatCode"] ?? "" }
        if name == "cellXfs" { isInside = true }
        if name == "xf", isInside { used.append(attributes["numFmtId"].flatMap { Int($0) } ?? 0) }
    }

    override func end(_ name: String) { if name == "cellXfs" { isInside = false } }
}

/// Texts used by the cells, put together from their differently formatted pieces.
private final class StringParser: PartParser {
    var strings: [String] = []
    private var isPhonetic = false

    override func start(_ name: String, _ attributes: [String: String]) {
        if name == "si" { text = "" }
        if name == "rPh" { isPhonetic = true }
        wantsText = name == "t" && !isPhonetic
    }

    override func end(_ name: String) {
        if name == "t" { wantsText = false }
        if name == "rPh" { isPhonetic = false }
        if name == "si" { strings.append(SheetParser.plain(text)) }
    }
}

private final class SheetParser: PartParser {
    private let strings: [String], looks: [ValueFormat.Look], format: ValueFormat
    private var rows: [Int: [(column: Int, value: String)]] = [:]
    private var row = 0, column = 0, kind = "", look = ValueFormat.Look.plain, isPhonetic = false
    private var lastRow = 0, lastColumn = 0

    init(strings: [String], looks: [ValueFormat.Look], format: ValueFormat) { (self.strings, self.looks, self.format) = (strings, looks, format) }

    override func start(_ name: String, _ attributes: [String: String]) {
        switch name {
        case "row":
            row = attributes["r"].flatMap { Int($0) } ?? row + 1
            column = 0
        case "c":
            // Without an address it follows the cell before.
            column += 1
            if let place = attributes["r"].flatMap(Self.place) { (column, row) = place }
            kind = attributes["t"] ?? "n"
            look = attributes["s"].flatMap { Int($0) }.flatMap { looks.indices.contains($0) ? looks[$0] : nil } ?? .plain
            text = ""
        case "rPh": isPhonetic = true
        case "v": wantsText = true
        case "t": wantsText = !isPhonetic && kind == "inlineStr"
        default: break
        }
    }

    override func end(_ name: String) {
        switch name {
        case "v", "t": wantsText = false
        case "rPh": isPhonetic = false
        case "c":
            guard !text.isEmpty, row > 0, let value = value, !value.isEmpty else { return }
            rows[row, default: []].append((column, value))
            (lastRow, lastColumn) = (max(lastRow, row), max(lastColumn, column))
        default: break
        }
    }

    private var value: String? {
        switch kind {
        case "s": return Int(text.trimmingCharacters(in: .whitespaces)).flatMap { strings.indices.contains($0) ? strings[$0] : nil }
        case "str", "inlineStr": return Self.plain(text)
        case "b": return text == "1" || text == "true" ? "TRUE" : "FALSE"
        case "e", "d": return text
        default: return Double(text.trimmingCharacters(in: .whitespacesAndNewlines)).map { format.words($0, look) } ?? text
        }
    }

    /// Characters that XML can't hold are written as _x000D_.
    static func plain(_ text: String) -> String {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard text.contains("_x") else { return text }
        return text.replacing(#/_x([0-9A-Fa-f]{4})_/#) { match in
            UInt32(match.1, radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.0)
        }
    }

    /// "BC12" is column 55, row 12.
    private static func place(_ address: String) -> (Int, Int)? {
        var column = 0, row = 0
        for byte in address.utf8 {
            switch byte {
            case 65...90 where row == 0: column = column * 26 + Int(byte) - 64
            case 48...57: row = row * 10 + Int(byte) - 48
            default: return nil
            }
            guard column <= 16_384, row <= 1_048_576 else { return nil }
        }
        return column > 0 && row > 0 ? (column, row) : nil
    }

    /// From the first cell to the last one with something in it, or nil if there is none.
    func csv() throws -> Data? {
        guard lastRow > 0 else { return nil }
        // One forgotten cell in the far corner would otherwise give gigabytes of commas.
        guard lastRow * lastColumn <= 300_000_000 else { throw ConversionError.tooMuchInside }
        var result = Data()
        for number in 1...lastRow {
            var column = 1
            for cell in (rows[number] ?? []).sorted(by: { $0.column < $1.column }) where cell.column >= column {
                result.append(Data(repeating: 44, count: cell.column - column))
                column = cell.column
                result.append(contentsOf: CSVTable.quoted(cell.value).utf8)
            }
            result.append(Data(repeating: 44, count: lastColumn - column))
            result.append(10)
        }
        return result
    }
}

/// Numbers as Excel's own editing line has them: all their digits, and dates and times in one fixed form for this Mac's region.
/// Follows LibreOffice, which did this before, so that results stay the same.
struct ValueFormat {
    enum Look: Equatable {
        case plain, percent, time
        /// `isISO`: year-month-day. `region`: from a format that names one.
        case date(hasTime: Bool, isISO: Bool, region: String?)

        init(builtIn id: Int) {
            switch id {
            case 9, 10: self = .percent
            case 14...17, 27...31, 34...36, 50...58: self = .date(hasTime: false, isISO: false, region: nil)
            case 22: self = .date(hasTime: true, isISO: false, region: nil)
            case 18...21, 32, 33, 45...47: self = .time
            default: self = .plain
            }
        }

        init(_ code: String) {
            var region: String?
            if let match = code.firstMatch(of: #/\[\$[^\]\-]*-([^\]]+)\]/#) {
                let name = String(match.1)
                if let number = UInt32(name, radix: 16) { region = number < 0xF000 ? Locale.identifier(fromWindowsLocaleCode: Int(number & 0xFFFF)) : nil } else { region = name }
            }
            let bare = code.replacing(#/"[^"]*"/#, with: "").replacing(#/\\-/#, with: "-").replacing(#/\\./#, with: "").replacing(#/[_*]./#, with: "")
                .lowercased().replacing(#/\[(h+|m+|s+)\]/#) { String($0.1) }.replacing(#/\[[^\]]*\]/#, with: "").replacing(#/am/pm|a/p/#, with: "")
            let first = bare.split(separator: ";", omittingEmptySubsequences: false).first ?? ""
            if first.contains("general") { self = .plain; return }
            let hasTime = first.contains { "hs".contains($0) }
            if first.contains(where: { "yd".contains($0) }) || (first.contains("m") && !hasTime && !code.contains("[m")) {
                self = .date(hasTime: hasTime, isISO: first.contains(#/^\s*y+-m+-d/#), region: region)
            } else if hasTime || first.contains("m") { self = .time
            } else { self = first.contains("%") ? .percent : .plain }
        }
    }

    private let pattern: String, epoch: Double

    init(locale: Locale, startsIn1904: Bool) {
        pattern = Self.pattern(locale)
        epoch = startsIn1904 ? 1462 : 0
    }

    /// Such as "dd/MM/yyyy".
    private static func pattern(_ locale: Locale) -> String {
        let pattern = (DateFormatter.dateFormat(fromTemplate: "ddMMyyyy", options: 0, locale: locale) ?? "").filter { "dMy./-".contains($0) }
        return ["dd", "MM", "yyyy"].allSatisfy(pattern.contains) ? pattern : "yyyy-MM-dd"
    }

    func words(_ value: Double, _ look: Look) -> String {
        guard value.isFinite else { return "" }
        switch look {
        case .plain: return Self.number(value)
        case .percent: return Self.number(value * 100) + "%"
        case .time:
            // Beyond some four years it must be a moment, not a length.
            if abs(value) * 24 > 32_767 { return day(value, hasTime: true, pattern) }
            let ticks = (abs(value) * 86400 * 1e7).rounded(), whole = Int(ticks / 1e7), rest = Int(ticks) - whole * 10_000_000
            let sign = value < 0 && ticks > 0 ? "-" : "", hours = whole / 3600, clock = Self.two(whole / 60 % 60) + ":" + Self.two(whole % 60)
            // Less than a microsecond comes from the arithmetic.
            guard rest > 9, rest < 9_999_991 else { return sign + Self.two(hours) + ":" + clock }
            var digits = String(format: "%07d", rest)
            while digits.hasSuffix("0") { digits.removeLast() }
            return sign + (hours > 0 ? Self.two(hours) + ":" : "") + clock + "." + digits
        case .date(let hasTime, let isISO, let region):
            return day(value, hasTime: hasTime, isISO ? "yyyy-MM-dd" : region.map { Self.pattern(Locale(identifier: $0)) } ?? pattern)
        }
    }

    private static func two(_ number: Int) -> String { number < 10 ? "0\(number)" : String(number) }

    private func day(_ value: Double, hasTime: Bool, _ pattern: String) -> String {
        guard abs(value) < 1e8 else { return Self.number(value) }
        let moment = value + epoch
        var days = Int(moment.rounded(.down)), seconds = Int((((moment - moment.rounded(.down)) * 86400 * 1000).rounded() / 1000).rounded(.down))
        if seconds == 86400 { (days, seconds) = (days + 1, 0) }
        // Days since 1 March of the year 0, so that leap days come last. 1899-12-30 is day 0 in the sheet.
        let shifted = days + 693_899, era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097, inEra = shifted - era * 146_097
        let yearOfEra = (inEra - inEra / 1460 + inEra / 36_524 - inEra / 146_096) / 365, inYear = inEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let count = (5 * inYear + 2) / 153, month = count < 10 ? count + 3 : count - 9, year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        let text = pattern.replacingOccurrences(of: "yyyy", with: String(format: "%04d", year)).replacingOccurrences(of: "MM", with: Self.two(month))
            .replacingOccurrences(of: "dd", with: Self.two(inYear - (153 * count + 2) / 5 + 1))
        return hasTime || seconds > 0 ? "\(text) \(Self.two(seconds / 3600)):\(Self.two(seconds / 60 % 60)):\(Self.two(seconds % 60))" : text
    }

    /// At most 15 digits, as Excel has them, which also hides that 0.1 + 0.2 isn't quite 0.3.
    static func number(_ value: Double) -> String {
        if value == 0 { return "0" }
        if abs(value) < 9_007_199_254_740_992, value == value.rounded() { return String(Int(value)) }
        let parts = String(format: "%.14e", abs(value)).split(separator: "e"), power = Int(parts[1]) ?? 0
        var digits = parts[0].filter { $0 != "." }
        while digits.count > 1, digits.hasSuffix("0") { digits.removeLast() }
        let sign = value < 0 ? "-" : ""
        if power >= 15 || power < -14 {
            return sign + digits.prefix(1) + (digits.count > 1 ? "." + digits.dropFirst() : "") + "E" + (power < 0 ? "-" : "+") + String(format: "%03d", abs(power))
        }
        if power < 0 { return sign + "0." + String(repeating: "0", count: -power - 1) + digits }
        if digits.count <= power + 1 { return sign + digits + String(repeating: "0", count: power + 1 - digits.count) }
        return sign + digits.prefix(power + 1) + "." + digits.dropFirst(power + 1)
    }
}
