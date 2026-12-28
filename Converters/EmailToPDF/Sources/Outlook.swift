import ConverterCore
import Foundation

/// Reads Outlook's .msg files: a small file system (the "compound file" of old Office) with one stream for each property.
enum Outlook {
    static func message(_ data: Data) throws -> Message {
        let file = try CompoundFile(data), root = file.root
        guard root.children.keys.contains(where: { $0.hasPrefix("__substg1.0_") || $0.hasPrefix("__properties") }) else { throw ConversionError.damaged }
        let rtf = root.children["__substg1.0_10090102"].flatMap { RichText.unpack(file.contents($0)) }
        let properties = Properties(file, root, header: 32, fallback: rtf.flatMap(RichText.encoding))
        var message = Message()
        let headers = MIME.Part(Data((properties.text("007D") ?? "").utf8)).headers
        message.subject = properties.text("0037") ?? ""
        let name = properties.text("0C1A") ?? properties.text("0042") ?? "", address = [properties.text("5D01"), properties.text("0C1F")].compactMap { $0 }.first { $0.contains("@") } ?? ""
        message.from = name.isEmpty || name == address ? address : address.isEmpty ? name : "\(name) <\(address)>"
        message.to = properties.text("0E04") ?? ""
        message.cc = properties.text("0E03") ?? ""
        message.dateText = MIME.words(headers["date"])
        message.date = properties.date(0x0039) ?? MIME.date(message.dateText) ?? properties.date(0x0E06)

        if let html = properties.data("1013") {
            message.bodies = [Message.decode(html, charset: Self.declaredCharset(html), or: properties.webEncoding)]
        } else if let html = properties.text("1013") {
            message.bodies = [html]
        } else if let rtf, let html = RichText.html(in: rtf, RichText.encoding(rtf) ?? properties.encoding) {
            message.bodies = [html]
        } else if let text = properties.text("1000"), text.contains(where: { !$0.isWhitespace }) {
            message.bodies = [Message.html(fromPlain: text)]
        }

        for name in root.children.keys.sorted() where name.hasPrefix("__attach_version1.0") {
            let attachment = Properties(file, root.children[name]!, header: 8, encoding: properties.encoding)
            let title = [attachment.text("3707"), attachment.text("3704"), attachment.text("3001")].compactMap { $0 }.first { !$0.isEmpty } ?? "Unnamed"
            var type = attachment.text("370E")?.lowercased() ?? ""
            if type.isEmpty {
                type = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif"][(title as NSString).pathExtension.lowercased()] ?? ""
            }
            message.files.append(.init(name: title, type: type, data: attachment.data("3701") ?? Data(), contentID: attachment.text("3712")))
        }
        return message
    }

    private static func declaredCharset(_ html: Data) -> String? {
        let head = String(decoding: html.prefix(4096), as: UTF8.self)
        guard let match = head.range(of: #"charset\s*=\s*["']?[A-Za-z0-9_-]+"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return head[match].split(whereSeparator: { "=\"' ".contains($0) }).last.map(String.init)
    }

    private struct Properties {
        let file: CompoundFile, folder: CompoundFile.Entry
        /// Properties of a fixed size, by their number and type.
        private var fixed: [UInt32: UInt64] = [:]
        private(set) var encoding: String.Encoding = .windowsCP1252
        private(set) var webEncoding: String.Encoding?

        init(_ file: CompoundFile, _ folder: CompoundFile.Entry, header: Int, encoding: String.Encoding? = nil, fallback: String.Encoding? = nil) {
            self.file = file
            self.folder = folder
            let table = folder.children["__properties_version1.0"].map(file.contents) ?? Data()
            for start in stride(from: header, to: max(header, table.count - 15), by: 16) {
                fixed[UInt32(table.number(start, 4))] = UInt64(table.number(start + 8, 4)) | UInt64(table.number(start + 12, 4)) << 32
            }
            if let encoding { self.encoding = encoding }
            else if let page = fixed[0x3FFD_0003], let known = Message.encoding(codepage: Int(page & 0xFFFF_FFFF)) { self.encoding = known }
            else if let fallback { self.encoding = fallback }
            if let page = fixed[0x3FDE_0003] { webEncoding = Message.encoding(codepage: Int(page & 0xFFFF_FFFF)) }
        }

        func text(_ id: String) -> String? {
            let text: String?
            if let wide = folder.children["__substg1.0_\(id)001F"] { text = String(data: file.contents(wide), encoding: .utf16LittleEndian) }
            else if let narrow = folder.children["__substg1.0_\(id)001E"] {
                let data = file.contents(narrow)
                text = String(data: data, encoding: encoding) ?? Message.decode(data, charset: nil)
            } else { text = nil }
            return text?.replacingOccurrences(of: "\0", with: "")
        }

        func data(_ id: String) -> Data? { folder.children["__substg1.0_\(id)0102"].map(file.contents) }

        /// Windows counts in ten-millionths of a second from 1601.
        func date(_ id: UInt32) -> Date? {
            guard let value = fixed[id << 16 | 0x0040], value > 0 else { return nil }
            return Date(timeIntervalSince1970: Double(value) / 10_000_000 - 11_644_473_600)
        }
    }
}

extension Message {
    static func decode(_ data: Data, charset: String?, or other: String.Encoding?) -> String {
        if let charset, let encoding = encoding(charset), let text = String(data: data, encoding: encoding) { return text }
        if let other, let text = String(data: data, encoding: other) { return text }
        return decode(data, charset: nil)
    }
}

extension Data {
    /// A little-endian number, or 0 beyond the end.
    func number(_ offset: Int, _ size: Int) -> Int {
        guard offset >= 0, offset + size <= count else { return 0 }
        return (0..<size).reduce(0) { $0 | Int(self[startIndex + offset + $1]) << (8 * $1) }
    }
}

/// Every chain is limited by the size of the file, so a damaged one can't loop forever.
struct CompoundFile {
    final class Entry {
        var children: [String: Entry] = [:]
        let start: Int, size: Int
        init(start: Int, size: Int) { self.start = start; self.size = size }
    }

    private let data: Data
    private let sector: Int
    private var table: [Int] = [], smallTable: [Int] = [], smallData = Data()
    private let smallLimit: Int
    let root: Entry

    init(_ data: Data) throws {
        guard data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]), data.count >= 1024 else { throw ConversionError.damaged }
        let shift = data.number(30, 2)
        guard shift == 9 || shift == 12 else { throw ConversionError.damaged }
        let sector = 1 << shift, most = data.count / sector + 1
        func block(_ index: Int) -> Data? {
            let start = (index + 1) * sector
            guard index >= 0, index < most, start < data.count else { return nil }
            return data.subdata(in: start..<min(start + sector, data.count))
        }
        // The list of blocks that hold the table: 109 in the header, the rest in a chain.
        var tableBlocks = (0..<109).map { data.number(76 + $0 * 4, 4) }, next = data.number(68, 4), steps = 0
        while next < 0xFFFF_FFFA, let extra = block(next), steps < most {
            tableBlocks += (0..<(sector / 4 - 1)).map { extra.number($0 * 4, 4) }
            next = extra.number(sector - 4, 4)
            steps += 1
        }
        var table: [Int] = []
        for index in tableBlocks.prefix(most + 109) where index < 0xFFFF_FFFA {
            guard let part = block(index) else { throw ConversionError.damaged }
            table += (0..<(sector / 4)).map { part.number($0 * 4, 4) }
        }
        func chain(_ start: Int) -> Data {
            var result = Data(), index = start, steps = 0
            while index < 0xFFFF_FFFA, steps < most, let part = block(index) {
                result += part
                index = index < table.count ? table[index] : 0xFFFF_FFFE
                steps += 1
            }
            return result
        }

        let directory = chain(data.number(48, 4))
        struct Raw { let name: String, kind, left, right, child: Int; let entry: Entry }
        let raw: [Raw] = stride(from: 0, to: directory.count - 127, by: 128).map { at in
            let length = Swift.min(Swift.max(directory.number(at + 64, 2) - 2, 0), 62)
            let name = String(data: directory.subdata(in: at..<(at + length)), encoding: .utf16LittleEndian) ?? ""
            return Raw(name: name, kind: directory.number(at + 66, 1), left: directory.number(at + 68, 4), right: directory.number(at + 72, 4),
                       child: directory.number(at + 76, 4), entry: Entry(start: directory.number(at + 116, 4), size: directory.number(at + 120, 4)))
        }
        guard let first = raw.first, first.kind == 5 else { throw ConversionError.damaged }
        var seen: Set<Int> = [0]
        var waiting: [(index: Int, parent: Entry)] = [(first.child, first.entry)]
        while let (index, parent) = waiting.popLast() {
            guard index < raw.count, seen.insert(index).inserted else { continue }
            let item = raw[index]
            parent.children[item.name] = item.entry
            waiting += [(item.left, parent), (item.right, parent)]
            if item.kind == 1 { waiting.append((item.child, item.entry)) }
        }
        (self.data, self.sector, self.table, root) = (data, sector, table, first.entry)
        smallLimit = data.number(56, 4)
        smallData = chain(first.entry.start)
        let small = chain(data.number(60, 4))
        smallTable = (0..<(small.count / 4)).map { small.number($0 * 4, 4) }
    }

    func contents(_ entry: Entry) -> Data {
        var result = Data(), index = entry.start, steps = 0
        let isSmall = entry.size < smallLimit, size = isSmall ? 64 : sector, links = isSmall ? smallTable : table, source = isSmall ? smallData : data
        while index < 0xFFFF_FFFA, result.count < entry.size, steps <= source.count / size {
            let start = isSmall ? index * 64 : (index + 1) * sector
            guard start < source.count else { break }
            result += source.subdata(in: start..<min(start + size, source.count))
            index = index < links.count ? links[index] : 0xFFFF_FFFE
            steps += 1
        }
        return result.prefix(entry.size)
    }
}

/// Outlook often keeps a web page wrapped inside rich text, and that packed.
enum RichText {
    private static let dictionary = Array(#"{\rtf1\ansi\mac\deff0\deftab720{\fonttbl;}{\f0\fnil \froman \fswiss \fmodern \fscript \fdecor MS Sans SerifSymbolArialTimes New RomanCourier{\colortbl\red0\green0\blue0"#.utf8)
        + [13, 10] + Array(#"\par \pard\plain\f0\fs20\b\i\u\tab\tx"#.utf8)

    /// The LZFu method: a window of 4096 bytes that starts out with common words.
    static func unpack(_ data: Data) -> Data? {
        guard data.count > 16 else { return nil }
        let size = data.number(4, 4)
        if data.number(8, 4) == 0x414C_454D { return data.dropFirst(16).prefix(size) }
        guard data.number(8, 4) == 0x7546_5A4C, size < 200_000_000 else { return nil }
        let bytes = [UInt8](data)
        var window = dictionary + [UInt8](repeating: 0, count: 4096 - dictionary.count), write = dictionary.count
        var result = [UInt8](), i = 16
        func put(_ byte: UInt8) { result.append(byte); window[write] = byte; write = (write + 1) & 4095 }
        while i < bytes.count, result.count < size {
            let flags = bytes[i]
            i += 1
            for bit in 0..<8 where i < bytes.count {
                if flags >> bit & 1 == 0 { put(bytes[i]); i += 1; continue }
                guard i + 1 < bytes.count else { return Data(result) }
                let pair = Int(bytes[i]) << 8 | Int(bytes[i + 1]), from = pair >> 4
                i += 2
                if from == write { return Data(result.prefix(size)) }
                for step in 0..<((pair & 15) + 2) { put(window[(from + step) & 4095]) }
            }
        }
        return Data(result.prefix(size))
    }

    /// The one named at the start, such as \ansicpg950 for Chinese.
    static func encoding(_ rtf: Data) -> String.Encoding? {
        let head = String(decoding: rtf.prefix(200), as: UTF8.self)
        guard let found = head.range(of: #"\\ansicpg\d+"#, options: .regularExpression), let page = Int(head[found].dropFirst(8)) else { return nil }
        return Message.encoding(codepage: page)
    }

    /// The wrapped web page, or nil if this is real rich text.
    static func html(in rtf: Data, _ encoding: String.Encoding) -> String? {
        guard rtf.prefix(2000).range(of: Data("\\fromhtml1".utf8)) != nil else { return nil }
        let bytes = [UInt8](rtf)
        var output = Data(), i = 0, skipLetters = 0
        // For each open brace: whether its text is left out, whether it only repeats the page for rich text, and letters after \u.
        var stack: [(ignored: Bool, rtfOnly: Bool, uc: Int)] = [], now = (ignored: false, rtfOnly: false, uc: 1)
        func put(_ data: Data) { if !now.ignored, !now.rtfOnly { output += data } }
        func put(_ text: String) { put(text.data(using: encoding, allowLossyConversion: false) ?? Data(text.unicodeScalars.map { "&#\($0.value);" }.joined().utf8)) }
        let ignored: Set<String> = ["fonttbl", "colortbl", "stylesheet", "info", "pntext", "generator"]
        while i < bytes.count {
            let byte = bytes[i]
            i += 1
            switch byte {
            case UInt8(ascii: "{"): stack.append(now); skipLetters = 0
            case UInt8(ascii: "}"): if let last = stack.popLast() { now = last }; skipLetters = 0
            case 13, 10: break
            case UInt8(ascii: "\\"):
                guard i < bytes.count else { break }
                let next = bytes[i]
                if next == UInt8(ascii: "'") {
                    let value = i + 2 < bytes.count ? UInt8(String(decoding: bytes[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) : nil
                    i += 3
                    if skipLetters > 0 { skipLetters -= 1 } else if let value { put(Data([value])) }
                } else if next == UInt8(ascii: "*") {
                    i += 1
                    // Unknown "\*" groups are left out; the ones with parts of the page are not.
                    let ahead = String(decoding: bytes[i..<min(i + 9, bytes.count)], as: UTF8.self)
                    if !ahead.hasPrefix("\\htmltag") { now.ignored = true }
                } else if (65...90).contains(next) || (97...122).contains(next) {
                    var word = "", number = ""
                    while i < bytes.count, (65...90).contains(bytes[i]) || (97...122).contains(bytes[i]) { word.append(Character(UnicodeScalar(bytes[i]))); i += 1 }
                    while i < bytes.count, (48...57).contains(bytes[i]) || (number.isEmpty && bytes[i] == 45) { number.append(Character(UnicodeScalar(bytes[i]))); i += 1 }
                    if i < bytes.count, bytes[i] == 32 { i += 1 }
                    switch word {
                    case "htmlrtf": now.rtfOnly = number != "0"
                    case "par", "line": put("\r\n")
                    case "tab": put("\t")
                    case "lquote": put("‘")
                    case "rquote": put("’")
                    case "ldblquote": put("“")
                    case "rdblquote": put("”")
                    case "bullet": put("•")
                    case "endash": put("–")
                    case "emdash": put("—")
                    case "uc": now.uc = Int(number) ?? 1
                    case "u":
                        if let value = Int(number) { put(Data("&#\(value < 0 ? value + 65536 : value);".utf8)) }
                        skipLetters = now.uc
                    case let word where ignored.contains(word): now.ignored = true
                    default: break
                    }
                } else {
                    i += 1
                    if [UInt8(ascii: "\\"), UInt8(ascii: "{"), UInt8(ascii: "}")].contains(next) { put(Data([next])) }
                    else if next == UInt8(ascii: "~") { put("&nbsp;") } else if next == UInt8(ascii: "_") { put("-") }
                }
            default: if skipLetters > 0 { skipLetters -= 1 } else { put(Data([byte])) }
            }
        }
        // Letters outside the basic range come as two halves, which web pages don't allow as separate numbers.
        let html = String(data: output, encoding: encoding) ?? Message.decode(output, charset: nil)
        return joinHalves(html)
    }

    private static func joinHalves(_ html: String) -> String {
        let expression = try! NSRegularExpression(pattern: "&#(5[5-6]\\d{3});&#(5[6-7]\\d{3});")
        var result = "", end = html.startIndex
        for match in expression.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            let whole = Range(match.range, in: html)!
            guard let high = UInt16(html[Range(match.range(at: 1), in: html)!]), let low = UInt16(html[Range(match.range(at: 2), in: html)!]) else { continue }
            result += html[end..<whole.lowerBound] + String(decoding: [high, low], as: UTF16.self)
            end = whole.upperBound
        }
        return result + html[end...]
    }
}
