import ConverterCore
import Foundation

/// Edits XML in place: every byte that isn't edited stays as it was, which Office files are safest with.
struct Markup {
    struct Attribute {
        let name: String  // Without its prefix.
        let whole: Range<Int>  // With the space before it.
        let value: Range<Int>
    }

    struct Element {
        let name: String  // Without its prefix.
        let attributes: [Attribute]
        let parent: Int?
        let start: Int, contentStart: Int
        var contentEnd: Int, end: Int
    }

    private(set) var elements: [Element] = []
    private let bytes: [UInt8]
    private var edits: [(range: Range<Int>, text: String)] = []

    var isEdited: Bool { !edits.isEmpty }

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        guard !bytes.starts(with: [0xFF, 0xFE]), !bytes.starts(with: [0xFE, 0xFF]) else { throw ConversionError.damaged }
        let less = UInt8(ascii: "<"), greater = UInt8(ascii: ">"), slash = UInt8(ascii: "/"), colon = UInt8(ascii: ":")
        var open: [Int] = [], at = 0
        func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
        func skip(past text: String, from: Int) throws -> Int {
            let end = Array(text.utf8)
            var place = from
            while place + end.count <= bytes.count { if bytes[place] == end[0], bytes[place..<place + end.count].elementsEqual(end) { return place + end.count }; place += 1 }
            throw ConversionError.damaged
        }
        func name(_ range: Range<Int>) -> String {
            let begin = bytes[range].lastIndex(of: colon).map { $0 + 1 } ?? range.lowerBound
            return String(decoding: bytes[begin..<range.upperBound], as: UTF8.self)
        }
        while at < bytes.count {
            guard bytes[at] == less else { at += 1; continue }
            guard at + 1 < bytes.count else { throw ConversionError.damaged }
            if bytes[at + 1] == UInt8(ascii: "?") { at = try skip(past: "?>", from: at); continue }
            if bytes[at + 1] == UInt8(ascii: "!") {
                if bytes[at...].starts(with: "<!--".utf8) { at = try skip(past: "-->", from: at + 4) }
                else if bytes[at...].starts(with: "<![CDATA[".utf8) { at = try skip(past: "]]>", from: at) }
                else { throw ConversionError.damaged }  // Office files have no document types.
                continue
            }
            if bytes[at + 1] == slash {
                guard let index = open.popLast() else { throw ConversionError.damaged }
                let end = try skip(past: ">", from: at)
                elements[index].contentEnd = at
                elements[index].end = end
                at = end
                continue
            }
            let start = at
            at += 1
            while at < bytes.count, !isSpace(bytes[at]), bytes[at] != greater, bytes[at] != slash { at += 1 }
            let title = name(start + 1..<at)
            var attributes: [Attribute] = []
            while true {
                let before = at
                while at < bytes.count, isSpace(bytes[at]) { at += 1 }
                guard at < bytes.count else { throw ConversionError.damaged }
                if bytes[at] == greater || bytes[at] == slash { break }
                let begin = at
                while at < bytes.count, bytes[at] != UInt8(ascii: "="), !isSpace(bytes[at]) { at += 1 }
                let key = begin..<at
                while at < bytes.count, bytes[at] != 34, bytes[at] != 39 { at += 1 }
                guard at < bytes.count else { throw ConversionError.damaged }
                let quote = bytes[at], from = at + 1
                at = from
                while at < bytes.count, bytes[at] != quote { at += 1 }
                guard at < bytes.count else { throw ConversionError.damaged }
                attributes.append(Attribute(name: name(key), whole: before..<at + 1, value: from..<at))
                at += 1
            }
            let isEmpty = bytes[at] == slash
            at += isEmpty ? 2 : 1
            elements.append(Element(name: title, attributes: attributes, parent: open.last, start: start, contentStart: at, contentEnd: at, end: at))
            if !isEmpty { open.append(elements.count - 1) }
        }
        guard open.isEmpty, !elements.isEmpty else { throw ConversionError.damaged }
    }

    subscript(_ element: Element, _ attribute: String) -> String? { element.attributes.first { $0.name == attribute }.map { plain($0.value) } }

    /// The text inside, without that of other elements in it if there are any.
    func text(_ element: Element) -> String { plain(element.contentStart..<element.contentEnd) }

    func value(_ attribute: Attribute) -> String { plain(attribute.value) }

    private func plain(_ range: Range<Int>) -> String {
        let text = String(decoding: bytes[range], as: UTF8.self)
        return text.contains("&") ? (CFXMLCreateStringByUnescapingEntities(nil, text as CFString, nil) as String) : text
    }

    private func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }

    mutating func remove(_ element: Element) { edits.append((element.start..<element.end, "")) }
    mutating func remove(_ attribute: Attribute) { edits.append((attribute.whole, "")) }
    mutating func set(_ attribute: Attribute, _ text: String) { edits.append((attribute.value, escaped(text))) }
    mutating func setText(_ element: Element, _ text: String) { edits.append((element.contentStart..<element.contentEnd, escaped(text))) }
    /// `name` with the prefix it needs.
    mutating func add(_ name: String, _ text: String, to element: Element) {
        var place = element.start + 1
        while bytes[place] > 32, bytes[place] != UInt8(ascii: ">"), bytes[place] != UInt8(ascii: "/") { place += 1 }
        edits.append((place..<place, " \(name)=\"\(escaped(text))\""))
    }
    /// The prefix of an element, with its colon.
    func prefix(_ element: Element) -> String {
        let name = bytes[(element.start + 1)...].prefix { $0 > 32 && $0 != UInt8(ascii: ">") && $0 != UInt8(ascii: "/") }
        return name.lastIndex(of: UInt8(ascii: ":")).map { String(decoding: bytes[element.start + 1...$0], as: UTF8.self) } ?? ""
    }

    func data() -> Data {
        var out = Data(), at = 0
        out.reserveCapacity(bytes.count)
        // At the same place, additions go first, and then the widest removal, which makes those inside it unnecessary.
        func rank(_ range: Range<Int>) -> (Int, Int) { (range.lowerBound, range.isEmpty ? Int.min : -range.upperBound) }
        for edit in edits.sorted(by: { rank($0.range) < rank($1.range) }) where edit.range.lowerBound >= at {
            out += bytes[at..<edit.range.lowerBound]
            out += edit.text.utf8
            at = edit.range.upperBound
        }
        out += bytes[at...]
        return out
    }
}
