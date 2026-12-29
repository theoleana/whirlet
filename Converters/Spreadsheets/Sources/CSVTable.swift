import ConverterCore
import Foundation

struct CSVTable {
    private(set) var rows: [[String]] = []
    private(set) var columns = 0
    /// Files with semicolons mostly come from countries that write 3,14.
    let commaIsDecimal: Bool

    init(_ data: Data, isTabbed: Bool = false) throws {
        let bytes = Array(try Self.text(data).utf8)
        var start = 0, separator: UInt8
        // Excel itself sometimes starts a file with the line "sep=;".
        if bytes.count > 5, bytes.starts(with: Array("sep=".utf8)), [10, 13].contains(bytes[5]) {
            separator = bytes[4]
            start = bytes.count > 6 && bytes[5] == 13 && bytes[6] == 10 ? 7 : 6
        } else { separator = isTabbed ? 9 : Self.separator(bytes) }
        commaIsDecimal = separator == UInt8(ascii: ";")

        read(bytes, from: start, separator)
        while rows.last?.isEmpty == true { rows.removeLast() }
        guard !rows.isEmpty else { throw ConversionError.empty }
    }

    /// For a file that surely uses commas and UTF-8.
    init(lines data: Data) {
        commaIsDecimal = false
        read(Array(data), from: 0, 44)
    }

    /// With quotes only where they are needed. LibreOffice also puts them around numbers.
    var csv: Data {
        var result = Data()
        for row in rows {
            result += Data(row.map(Self.quoted).joined(separator: ",").utf8)
            result.append(10)
        }
        return result
    }

    static func quoted(_ value: String) -> String {
        value.utf8.contains { $0 == 44 || $0 == 34 || $0 == 10 || $0 == 13 } ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" : value
    }

    private mutating func read(_ bytes: [UInt8], from start: Int, _ separator: UInt8) {
        var row: [String] = [], value: [UInt8] = [], quoted = false, i = start
        var all: [[String]] = [], widest = 0
        func endValue() { row.append(String(decoding: value, as: UTF8.self)); value.removeAll(keepingCapacity: true) }
        func endRow() {
            endValue()
            all.append(row == [""] ? [] : row)
            widest = max(widest, row.count)
            row = []
        }
        while i < bytes.count {
            let byte = bytes[i]
            if quoted {
                if byte == 34 {
                    if i + 1 < bytes.count, bytes[i + 1] == 34 { value.append(34); i += 1 } else { quoted = false }
                } else { value.append(byte) }
            } else if byte == 34, value.isEmpty { quoted = true
            } else if byte == separator { endValue()
            } else if byte == 10 || byte == 13 {
                if byte == 13, i + 1 < bytes.count, bytes[i + 1] == 10 { i += 1 }
                endRow()
            } else { value.append(byte) }
            i += 1
        }
        if !value.isEmpty || !row.isEmpty { endRow() }
        (rows, columns) = (all, widest)
    }

    /// Whichever of comma, semicolon and tab the first line uses most.
    private static func separator(_ bytes: [UInt8]) -> UInt8 {
        var counts: [UInt8: Int] = [:], quoted = false
        for byte in bytes {
            if byte == 34 { quoted.toggle() }
            if quoted { continue }
            if byte == 10 || byte == 13, !counts.isEmpty { break }
            if [44, 59, 9].contains(byte) { counts[byte, default: 0] += 1 }
        }
        return [44, 59, 9].max { counts[$0, default: 0] < counts[$1, default: 0] }!
    }

    private static func text(_ data: Data) throws -> String {
        guard !data.isEmpty else { throw ConversionError.empty }
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { text = String(data: data, encoding: .utf16) }
        else if data.contains(0) { text = nil }
        else { text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) }
        guard let text else { throw ConversionError.damaged }
        // Control characters that text never has: this is something else with the wrong name.
        guard text.unicodeScalars.lazy.filter({ $0.value < 32 && ![9, 10, 11, 12, 13].contains($0.value) }).prefix(2).count < 2 else { throw ConversionError.damaged }
        let clean = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        guard clean.contains(where: { !$0.isWhitespace }) else { throw ConversionError.empty }
        return clean
    }
}

/// What a value becomes in Excel.
enum Cell: Equatable {
    case text
    /// As Excel wants it, such as "3.14", with the number of decimals written.
    case number(String, decimals: Int)
    case percent(String, decimals: Int)
    /// Days since 1900.
    case date(String), dateTime(String)

    init(_ text: String, commaIsDecimal: Bool) {
        self = .text
        guard let first = text.utf8.first, text.utf8.count <= 40, first == 45 || first == 43 || first == 46 || (48...57).contains(first) else { return }
        var number = Substring(text), isPercent = false
        if number.hasSuffix("%") { isPercent = true; number = number.dropLast() }
        if number.hasPrefix("+") { return }  // Phone numbers.
        let digits = number.hasPrefix("-") ? number.dropFirst() : number
        var plain = String(digits)
        // 1,500 could be one and a half or fifteen hundred, so that stays text.
        if commaIsDecimal, plain.contains(",") {
            guard !plain.contains("."), let comma = plain.firstIndex(of: ","), plain[comma...].dropFirst().count != 3 else { return }
            plain = plain.replacingOccurrences(of: ",", with: ".")
        }
        var whole = 0, decimals = 0, hasPoint = false, exponent = false, previous: UInt8 = 0, leadingZero = false
        for (index, byte) in plain.utf8.enumerated() {
            switch byte {
            case 48...57:
                if exponent { break }
                if hasPoint { decimals += 1 } else {
                    if index == 1, previous == 48 { leadingZero = true }
                    whole += 1
                }
            case 46: if hasPoint || exponent { return }; hasPoint = true
            case 101, 69: if exponent || whole + decimals == 0 { return }; exponent = true
            case 43, 45: if previous != 101 && previous != 69 { self = Self.day(text); return }
            default: self = Self.day(text); return
            }
            previous = byte
        }
        if previous == 45 || previous == 43 || previous == 101 || previous == 69 || whole + decimals == 0 { return }
        // "007" is a code, and Excel only keeps 15 digits.
        if leadingZero || whole > 15 || (exponent && !hasPoint && whole > 1 && !plain.contains("-") && !plain.contains("+")) { return }
        guard let value = Double(plain), value.isFinite else { return }
        let sign = number.hasPrefix("-") ? "-" : ""
        if isPercent { self = .percent("\(sign)\(value / 100)", decimals: decimals) }
        else { self = .number(sign + (plain.hasPrefix(".") ? "0" : "") + (plain.hasSuffix(".") ? String(plain.dropLast()) : plain), decimals: exponent ? 0 : decimals) }
    }

    /// Only year-month-day, because nobody can tell whether 3/4/2026 is in March or April.
    private static func day(_ text: String) -> Cell {
        guard let match = text.wholeMatch(of: #/(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::(\d\d)(?:\.\d+)?)?)?/#),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3), year >= 1901, (1...12).contains(month), day >= 1 else { return .text }
        let lengths = [31, year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= lengths[month - 1] else { return .text }
        let before = year - 1
        let days = before * 365 + before / 4 - before / 100 + before / 400 + lengths.prefix(month - 1).reduce(0, +) + day - 693_594
        guard let hour = match.4.flatMap({ Int($0) }), let minute = match.5.flatMap({ Int($0) }) else { return .date("\(days)") }
        let second = match.6.flatMap { Int($0) } ?? 0
        guard hour < 24, minute < 60, second < 60 else { return .text }
        return .dateTime("\(Double(days) + Double(hour * 3600 + minute * 60 + second) / 86400)")
    }
}
