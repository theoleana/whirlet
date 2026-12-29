import ConverterCore
import Foundation

/// iPhone photos. macOS can copy one without touching the picture, but leaves names and places in, so the details are
/// overwritten right where they are. Nothing moves, and the picture stays byte for byte the same.
enum HEIF {
    private struct Box { let type: String, body: Range<Int> }

    static func clean(_ original: Data, record: Data) throws -> (Data, Set<Detail>) {
        var data = original, dropped: Set<Detail> = []
        var end = 0
        let boxes = try boxes(in: 0..<data.count, of: data)
        guard let meta = boxes.first(where: { $0.type == "meta" }) else { throw ConversionError.damaged }
        // Some phones add a short film behind the photo.
        for box in boxes where ["ftyp", "meta", "mdat", "moov", "idat"].contains(box.type) { end = box.body.upperBound }
        if data[end...].contains(where: { $0 != 0 }) { dropped.insert(.extras) }

        let parts = try self.boxes(in: meta.body.lowerBound + 4..<meta.body.upperBound, of: data)
        guard let list = parts.first(where: { $0.type == "iinf" }), let places = parts.first(where: { $0.type == "iloc" }) else { throw ConversionError.damaged }
        let details = try items(list, data), stored = parts.first { $0.type == "idat" }?.body.lowerBound
        for (item, ranges) in try locations(places, stored, data) {
            guard let kind = details[item] else { continue }
            guard ranges.allSatisfy({ $0.lowerBound >= 0 && $0.upperBound <= end }) else { throw ConversionError.damaged }
            let old = ranges.reduce(Data()) { $0 + data[$1] }
            // How bright the brightest parts may get is kept with a second, small picture and says nothing else.
            if kind == "mime", old.count < 1500, old.range(of: Data("HDRGainMap".utf8)) != nil, !["creator", "Date", "GPS", "photoshop"].contains(where: { old.range(of: Data($0.utf8)) != nil }) { continue }
            var new = kind == "Exif" ? Data([0, 0, 0, 0]) + record : Data("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"/>".utf8)
            if new.count > old.count { new = Data() }
            new += Data(repeating: kind == "Exif" ? 0 : 32, count: old.count - new.count)
            guard new != old else { continue }
            dropped.insert(.other)
            var from = 0
            for range in ranges {
                data.replaceSubrange(range, with: new[from..<from + range.count])
                from += range.count
            }
        }
        return (Data(data[..<end]), dropped)
    }

    private static func number(_ data: Data, _ at: Int, _ length: Int) throws -> Int {
        guard at >= 0, length <= 8, at + length <= data.count else { throw ConversionError.damaged }
        let value = data[at..<at + length].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard value < 1 << 48 else { throw ConversionError.damaged }
        return Int(value)
    }

    private static func boxes(in range: Range<Int>, of data: Data) throws -> [Box] {
        var found: [Box] = [], at = range.lowerBound
        while at + 8 <= range.upperBound {
            var size = try number(data, at, 4), head = 8
            if size == 1 { size = try number(data, at + 8, 8); head = 16 }
            if size == 0 { size = range.upperBound - at }
            guard size >= head, at + size <= range.upperBound else {
                if found.contains(where: { $0.type == "mdat" }) { return found }  // Something else was added at the end.
                throw ConversionError.damaged
            }
            found.append(Box(type: String(decoding: data[at + 4..<at + 8], as: UTF8.self), body: at + head..<at + size))
            at += size
        }
        return found
    }

    /// The items that hold details: "Exif", and "mime" for descriptions.
    private static func items(_ box: Box, _ data: Data) throws -> [Int: String] {
        let isShort = data[box.body.lowerBound] == 0
        var found: [Int: String] = [:]
        for entry in try boxes(in: box.body.lowerBound + (isShort ? 6 : 8)..<box.body.upperBound, of: data) where entry.type == "infe" {
            let at = entry.body.lowerBound, version = try number(data, at, 1)
            guard version >= 2 else { continue }
            let length = version == 2 ? 2 : 4, place = at + 4 + length + 2
            guard place + 4 <= entry.body.upperBound else { throw ConversionError.damaged }
            let kind = String(decoding: data[place..<place + 4], as: UTF8.self)
            if ["Exif", "mime"].contains(kind) { found[try number(data, at + 4, length)] = kind }
        }
        return found
    }

    private static func locations(_ box: Box, _ stored: Int?, _ data: Data) throws -> [Int: [Range<Int>]] {
        var at = box.body.lowerBound
        func next(_ length: Int) throws -> Int { defer { at += length }; return length == 0 ? 0 : try number(data, at, length) }
        let version = try next(1)
        _ = try next(3)
        let sizes = try next(2), offsetSize = sizes >> 12, lengthSize = sizes >> 8 & 15, baseSize = sizes >> 4 & 15, indexSize = version > 0 ? sizes & 15 : 0
        var found: [Int: [Range<Int>]] = [:]
        for _ in 0..<(try next(version < 2 ? 2 : 4)) {
            let item = try next(version < 2 ? 2 : 4), method = version > 0 ? try next(2) & 15 : 0
            _ = try next(2)
            var base = try next(baseSize)
            if method == 1 { guard let stored else { throw ConversionError.damaged }; base += stored }
            var ranges: [Range<Int>] = []
            for _ in 0..<(try next(2)) {
                _ = try next(indexSize)
                let start = base + (try next(offsetSize)), length = try next(lengthSize)
                if method < 2 { ranges.append(start..<start + length) }
            }
            found[item] = ranges
        }
        return found
    }
}
