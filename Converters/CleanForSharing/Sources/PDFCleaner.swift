import ConverterCore
import Foundation
import ImageIO
import PDFKit

/// macOS writes the PDF out once, which leaves older versions of it behind and gives a file that is simple to read.
/// Then each object in it that can hold hidden details is edited, and only those still in use are written.
/// Pages, fonts and pictures are never drawn again, so nothing people see changes.
enum PDFCleaner {
    static func clean(_ original: Data, job: Job) throws -> Cleaned {
        // macOS quietly repairs cut-off PDFs by dropping pages, so insist on the end marker.
        guard original.suffix(4096).range(of: Data("%%EOF".utf8)) != nil, let document = PDFDocument(data: original) else { throw ConversionError.damaged }
        guard !document.isLocked else { throw ConversionError.passwordProtected }
        guard !document.isEncrypted else { throw ConversionError("it restricts what others may do with it, and a clean copy would lose that") }
        guard document.pageCount > 0 else { throw ConversionError.damaged }
        guard original.range(of: Data("/ByteRange".utf8)) == nil else { throw ConversionError.signed }
        job.report(0.1, "Looking for hidden details")
        var result = Cleaned()
        readProperties(document, &result)
        let text = document.string
        guard let plain = document.dataRepresentation() else { throw ConversionError.damaged }
        if job.isCancelled { throw ConversionError.cancelled }

        var file = try PDFFile(plain)
        if file.isSigned { throw ConversionError.signed }
        file.clean(&result)
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { throw ConversionError.damaged }
            let whole = page.bounds(for: .mediaBox), shown = page.bounds(for: .cropBox)
            if shown.width * shown.height < whole.width * whole.height * 0.95 { result.left.append("what was cropped off the pages"); break }
        }
        if let text, result.showsName(in: text) { result.left.append("a removed name in the text") }
        // Every rewrite leaves the older versions behind.
        if original.ranges(of: Data("startxref".utf8)).count > 1, !isLinearized(original) { result.removed.insert(.history) }
        guard !result.removed.isEmpty else { result.data = original; return result }

        result.data = file.data()
        guard let check = PDFDocument(data: result.data), check.pageCount == document.pageCount, check.string == text else { throw ConversionError.staysUnclean }
        return result
    }

    /// Files made for the web have two tables of contents from the start.
    private static func isLinearized(_ data: Data) -> Bool { data.prefix(1024).range(of: Data("/Linearized".utf8)) != nil && data.ranges(of: Data("startxref".utf8)).count == 2 }

    private static func readProperties(_ document: PDFDocument, _ result: inout Cleaned) {
        for (key, value) in document.documentAttributes ?? [:] {
            let text = (value as? String) ?? (value as? [String])?.joined() ?? "\(value)"
            guard !text.isEmpty else { continue }
            switch key as? String {
            case "Author": result.removed.insert(.names); result.remember(text)
            case "Company": result.removed.insert(.company); result.remember(text)
            case "Title", "Subject", "Keywords": result.removed.insert(.titles)
            case "CreationDate", "ModDate": result.removed.insert(.dates)
            case "Creator", "Producer": result.removed.insert(.app)
            default: result.removed.insert(.other)
            }
        }
    }
}

/// A value in a PDF. Plain ones keep their exact bytes.
indirect enum PDFValue {
    case plain(Data)
    case name(String)
    case text(Data)  // With its brackets.
    case link(Int)
    case list([PDFValue])
    case dictionary([(key: String, value: PDFValue)])

    subscript(_ key: String) -> PDFValue? {
        guard case .dictionary(let entries) = self else { return nil }
        return entries.first { $0.key == key }?.value
    }

    var isName: String? { if case .name(let name) = self { return name } else { return nil } }
    var isText: Bool { if case .text = self { return true } else { return false } }
    var items: [PDFValue] { if case .list(let items) = self { return items } else { return [] } }

    var string: String? {
        guard case .text(let data) = self else { return nil }
        let raw = [UInt8](data)
        var bytes: [UInt8] = []
        if raw[0] == UInt8(ascii: "<") {
            var digits = raw.compactMap { Character(UnicodeScalar($0)).hexDigitValue }
            if digits.count % 2 == 1 { digits.append(0) }
            bytes = stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) }
        } else {
            var at = 1
            while at < raw.count - 1 {
                guard raw[at] == UInt8(ascii: "\\"), at + 1 < raw.count - 1 else { bytes.append(raw[at]); at += 1; continue }
                at += 1
                switch raw[at] {
                case UInt8(ascii: "n"): bytes.append(10)
                case UInt8(ascii: "r"): bytes.append(13)
                case UInt8(ascii: "t"): bytes.append(9)
                case UInt8(ascii: "b"): bytes.append(8)
                case UInt8(ascii: "f"): bytes.append(12)
                case 10: break
                case 13: if raw[at + 1] == 10 { at += 1 }
                case 48...55:
                    var value = 0, count = 0
                    while count < 3, (48...55).contains(raw[at]) { value = value * 8 + Int(raw[at]) - 48; at += 1; count += 1 }
                    bytes.append(UInt8(truncatingIfNeeded: value))
                    continue
                default: bytes.append(raw[at])
                }
                at += 1
            }
        }
        if bytes.starts(with: [0xFE, 0xFF]) { return String(data: Data(bytes.dropFirst(2)), encoding: .utf16BigEndian) }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: Data(bytes.dropFirst(3)), encoding: .utf8) }
        return String(data: Data(bytes), encoding: .isoLatin1)
    }

    init(string: String) {
        var bytes: [UInt8] = [0xFE, 0xFF]
        for unit in string.utf16 { bytes += [UInt8(unit >> 8), UInt8(unit & 255)] }
        self = .text(Data("<\(bytes.map { String(format: "%02X", $0) }.joined())>".utf8))
    }

    func write(to out: inout Data) {
        switch self {
        case .plain(let data), .text(let data): out += data
        case .name(let name): out += "/\(name)".utf8
        case .link(let number): out += "\(number) 0 R".utf8
        case .list(let items):
            out += "[".utf8
            for item in items { item.write(to: &out); out += " ".utf8 }
            out += "]".utf8
        case .dictionary(let entries):
            out += "<<".utf8
            for entry in entries { out += "/\(entry.key) ".utf8; entry.value.write(to: &out); out += " ".utf8 }
            out += ">>".utf8
        }
    }

    var links: [Int] {
        switch self {
        case .link(let number): return [number]
        case .list(let items): return items.flatMap(\.links)
        case .dictionary(let entries): return entries.flatMap(\.value.links)
        default: return []
        }
    }
}

/// Reads the plain kind of PDF that macOS writes: one table of contents, and every object on its own.
private struct PDFFile {
    private var objects: [Int: (value: PDFValue, stream: Data?)] = [:]
    private var root = 0
    private var people = AuthorNames()

    var isSigned: Bool { objects.values.contains { $0.value["ByteRange"] != nil && $0.value["Contents"] != nil } }

    // MARK: Reading

    init(_ file: Data) throws {
        var reader = Reader(bytes: Data(file))
        guard let last = reader.bytes.range(of: Data("startxref".utf8), options: .backwards) else { throw ConversionError.damaged }
        reader.at = last.upperBound
        reader.at = try reader.number()
        guard try reader.word() == "xref" else { throw ConversionError.damaged }
        var places: [Int: Int] = [:]
        while true {
            let word = try reader.word()
            if word == "trailer" { break }
            guard let first = Int(word) else { throw ConversionError.damaged }
            for index in 0..<(try reader.number()) {
                let place = try reader.number()
                _ = try reader.number()
                if try reader.word() == "n" { places[first + index] = place }
            }
        }
        let trailer = try reader.value()
        guard trailer["Prev"] == nil, case .link(let number)? = trailer["Root"] else { throw ConversionError.damaged }
        root = number
        for (number, place) in places {
            reader.at = place
            guard try reader.number() == number, try reader.number() == 0, try reader.word() == "obj" else { throw ConversionError.damaged }
            let value = try reader.value()
            var stream: Data?
            if try reader.word() == "stream" {
                if reader.bytes[reader.at] == 13 { reader.at += 1 }
                reader.at += 1
                guard case .plain(let digits)? = value["Length"], let length = Int(String(decoding: digits, as: UTF8.self)), length >= 0, reader.at + length <= reader.bytes.count else { throw ConversionError.damaged }
                stream = reader.bytes[reader.at..<reader.at + length]
                reader.at += length
                guard try reader.word() == "endstream" else { throw ConversionError.damaged }
            }
            objects[number] = (value, stream)
        }
        guard objects[root] != nil else { throw ConversionError.damaged }
    }

    private struct Reader {
        let bytes: Data
        var at = 0

        private static func isSpace(_ byte: UInt8) -> Bool { [0, 9, 10, 12, 13, 32].contains(byte) }
        private static let marks = Set("()<>[]{}/%".utf8)

        private mutating func skipSpace() throws {
            while at < bytes.count {
                if bytes[at] == UInt8(ascii: "%") { while at < bytes.count, bytes[at] != 10, bytes[at] != 13 { at += 1 } } else if Self.isSpace(bytes[at]) { at += 1 } else { return }
            }
            throw ConversionError.damaged
        }

        mutating func word() throws -> String {
            try skipSpace()
            let begin = at
            while at < bytes.count, !Self.isSpace(bytes[at]), !Self.marks.contains(bytes[at]) { at += 1 }
            guard at > begin else { throw ConversionError.damaged }
            return String(decoding: bytes[begin..<at], as: UTF8.self)
        }

        mutating func number() throws -> Int {
            guard let number = Int(try word()), number >= 0 else { throw ConversionError.damaged }
            return number
        }

        private mutating func nameValue() -> String {
            at += 1
            let begin = at
            while at < bytes.count, !Self.isSpace(bytes[at]), !Self.marks.contains(bytes[at]) { at += 1 }
            // One character for each byte, so that odd names are found again. They are written as #xx.
            return bytes[begin..<at].map { $0 < 128 ? String(UnicodeScalar($0)) : String(format: "#%02X", $0) }.joined()
        }

        mutating func value(_ depth: Int = 0) throws -> PDFValue {
            guard depth < 200 else { throw ConversionError.damaged }
            try skipSpace()
            let begin = at
            switch bytes[at] {
            case UInt8(ascii: "/"): return .name(nameValue())
            case UInt8(ascii: "("):
                var open = 0
                while at < bytes.count {
                    if bytes[at] == UInt8(ascii: "\\") { at += 1 } else if bytes[at] == UInt8(ascii: "(") { open += 1 } else if bytes[at] == UInt8(ascii: ")") { open -= 1 }
                    at += 1
                    if open == 0 { break }
                }
                guard open == 0, at <= bytes.count else { throw ConversionError.damaged }
                return .text(bytes.subdata(in: begin..<at))
            case UInt8(ascii: "["):
                at += 1
                var items: [PDFValue] = []
                while true {
                    try skipSpace()
                    if bytes[at] == UInt8(ascii: "]") { at += 1; return .list(items) }
                    items.append(try value(depth + 1))
                }
            case UInt8(ascii: "<"):
                guard at + 1 < bytes.count, bytes[at + 1] == UInt8(ascii: "<") else {
                    guard let end = bytes[at...].firstIndex(of: UInt8(ascii: ">")) else { throw ConversionError.damaged }
                    at = end + 1
                    return .text(bytes.subdata(in: begin..<at))
                }
                at += 2
                var entries: [(String, PDFValue)] = []
                while true {
                    try skipSpace()
                    if bytes[at] == UInt8(ascii: ">") { at += 2; return .dictionary(entries) }
                    guard bytes[at] == UInt8(ascii: "/") else { throw ConversionError.damaged }
                    let key = nameValue()
                    entries.append((key, try value(depth + 1)))
                }
            default:
                let first = try word(), after = at
                // "12 0 R" points at an object.
                if let number = Int(first), number > 0, (try? word()) == "0", (try? word()) == "R" { return .link(number) }
                at = after
                return .plain(Data(first.utf8))
            }
        }
    }

    // MARK: Cleaning

    private func followed(_ value: PDFValue?) -> PDFValue? {
        if case .link(let number)? = value { return objects[number]?.value }
        return value
    }

    mutating func clean(_ result: inout Cleaned) {
        var comments = 0, files = 0, fileLinks = 0
        for number in objects.keys.sorted() {
            guard let old = objects[number] else { continue }
            var value = edited(old.value, &result, &comments, &fileLinks), stream = old.stream
            if value["Type"]?.isName == "EmbeddedFile" { files += 1 }
            // A photo keeps its camera's details, and its place, inside a PDF too.
            let filter = value["Filter"], isPhoto = filter?.isName == "DCTDecode" || (filter?.items.count == 1 && filter?.items[0].isName == "DCTDecode")
            if isPhoto, let photo = stream, let picture = try? PictureCleaner.clean(photo), !picture.removed.isEmpty, case .dictionary(var entries) = value {
                result.removed.formUnion(picture.removed)
                result.names.formUnion(picture.names)
                stream = picture.data
                entries.removeAll { $0.key == "Length" }
                entries.append(("Length", .plain(Data("\(picture.data.count)".utf8))))
                value = .dictionary(entries)
            }
            objects[number] = (value, stream)
        }
        result.left += counted(comments, "comment or marking", "comments or markings")
        let layers = followed(objects[root]?.value["OCProperties"]), usual = followed(layers?["D"])
        if !(followed(usual?["OFF"])?.items.isEmpty ?? true) || usual?["BaseState"]?.isName == "OFF" { result.left.append("hidden layers") }
        result.left += counted(files, "attached file, which I didn't clean", "attached files, which I didn't clean")
        result.left += counted(fileLinks, "link to a file on a computer", "links to files on a computer")
    }

    private static let markings: Set<String> = ["Text", "FreeText", "Line", "Square", "Circle", "Polygon", "PolyLine", "Highlight", "Underline", "Squiggly", "StrikeOut", "Stamp", "Caret", "Ink", "FileAttachment", "Sound", "Redact"]

    private mutating func edited(_ value: PDFValue, _ result: inout Cleaned, _ comments: inout Int, _ fileLinks: inout Int) -> PDFValue {
        switch value {
        case .list(let items): return .list(items.map { edited($0, &result, &comments, &fileLinks) })
        case .dictionary(let entries):
            let type = value["Type"]?.isName, kind = value["Subtype"]?.isName
            let isNote = value["Rect"] != nil && kind != nil && (type == nil || type == "Annot"), isMarking = isNote && Self.markings.contains(kind!)
            if isMarking { comments += 1 }
            if value["S"]?.isName == "Launch" || value["S"]?.isName == "GoToR" || (value["URI"]?.string).map({ withoutFolders($0) != nil }) == true { fileLinks += 1 }
            var kept: [(key: String, value: PDFValue)] = []
            for (key, item) in entries {
                let target = followed(item)
                switch key {
                case "Metadata" where target?["Type"]?.isName == "Metadata" || target?["Subtype"]?.isName == "XML":
                    if case .link(let number) = item, let stream = objects[number]?.stream { readXMP(stream, target, &result) }
                    if result.removed.isEmpty { result.removed.insert(.other) }
                    continue
                case "PieceInfo": result.removed.insert(.other); continue  // What drawing programs keep for themselves, often the whole original.
                case "LastModified" where target?.isText == true: result.removed.insert(.dates); continue
                case "Thumb" where type == "Page": result.removed.insert(.preview); continue
                case "CreatorInfo": result.removed.insert(.app); continue
                case "M" where isNote, "CreationDate" where isNote || type == nil || type == "EmbeddedFile", "ModDate" where type == nil || type == "EmbeddedFile":
                    if target?.isText == true { result.removed.insert(.dates); continue }
                case "NM" where isNote && target?.isText == true: result.removed.insert(.other); continue
                case "T" where isMarking || kind == "Popup":
                    if let name = target?.string, let new = people.standIn(for: name) {
                        result.removed.insert(.names)
                        result.remember(name)
                        kept.append((key, PDFValue(string: new.name)))
                        continue
                    }
                case "Alt", "TU", "Title", "T":
                    if let text = target?.string, let short = withoutFolders(text) {
                        result.removed.insert(.folders)
                        kept.append((key, PDFValue(string: short)))
                        continue
                    }
                default: break
                }
                kept.append((key, edited(item, &result, &comments, &fileLinks)))
            }
            return .dictionary(kept)
        default: return value
        }
    }

    /// Names in the description that macOS doesn't read by itself.
    private func readXMP(_ stream: Data, _ info: PDFValue?, _ result: inout Cleaned) {
        guard info?["Filter"] == nil, let metadata = CGImageMetadataCreateFromXMPData(stream as CFData) else { return }
        for tag in CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? [] where CGImageMetadataTagCopyName(tag) as String? == "creator" {
            result.removed.insert(.names)
            for item in CGImageMetadataTagCopyValue(tag) as? [CGImageMetadataTag] ?? [] { (CGImageMetadataTagCopyValue(item) as? String).map { result.remember($0) } }
        }
    }

    // MARK: Writing

    /// Only what can be reached from the start, so nothing that was let go comes along.
    func data() -> Data {
        var numbers: [Int: Int] = [root: 1], order = [root], next = 0
        while next < order.count {
            for link in objects[order[next]]?.value.links ?? [] where numbers[link] == nil && objects[link] != nil {
                order.append(link)
                numbers[link] = order.count
            }
            next += 1
        }
        var out = Data("%PDF-1.7\n%".utf8) + Data([0xE2, 0xE3, 0xCF, 0xD3, 10]), places: [Int] = []
        for number in order {
            guard let object = objects[number] else { continue }
            places.append(out.count)
            out += "\(places.count) 0 obj\n".utf8
            renumbered(object.value, numbers).write(to: &out)
            if let stream = object.stream { out += "\nstream\n".utf8; out += stream; out += "\nendstream".utf8 }
            out += "\nendobj\n".utf8
        }
        let start = out.count
        out += "xref\n0 \(places.count + 1)\n0000000000 65535 f \n".utf8
        for place in places { out += String(format: "%010d 00000 n \n", place).utf8 }
        out += "trailer\n<</Size \(places.count + 1) /Root 1 0 R>>\nstartxref\n\(start)\n%%EOF\n".utf8
        return out
    }

    private func renumbered(_ value: PDFValue, _ numbers: [Int: Int]) -> PDFValue {
        switch value {
        case .link(let number): return numbers[number].map { .link($0) } ?? .plain(Data("null".utf8))
        case .list(let items): return .list(items.map { renumbered($0, numbers) })
        case .dictionary(let entries): return .dictionary(entries.map { ($0.key, renumbered($0.value, numbers)) })
        default: return value
        }
    }
}
