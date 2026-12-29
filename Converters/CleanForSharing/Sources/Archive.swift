import ConverterCore
import Foundation

/// A ZIP file in memory. Entries that aren't replaced keep their exact bytes.
struct Archive {
    private struct Entry {
        var name: String
        var method: UInt16, checksum: UInt32, size: Int
        var packed: Data
    }

    private var entries: [Entry] = []

    var names: [String] { entries.map(\.name) }
    func contains(_ name: String) -> Bool { entries.contains { $0.name == name } }

    init(_ data: Data) throws {
        let bytes = Data(data)  // Counts from zero.
        func number(_ at: Int, _ length: Int) throws -> Int {
            guard at >= 0, at + length <= bytes.count else { throw ConversionError.damaged }
            return (0..<length).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        // The directory at the end lists everything; a comment of up to 64 KB may follow it.
        guard let end = bytes.range(of: Data([0x50, 0x4B, 5, 6]), options: .backwards, in: max(0, bytes.count - 65_557)..<bytes.count)?.lowerBound
        else { throw ConversionError.damaged }
        let count = try number(end + 10, 2)
        var place = try number(end + 16, 4)
        guard count < 0xFFFF, place < 0xFFFF_FFFF else { throw ConversionError("it's too big for me to clean") }
        var total = 0
        for _ in 0..<count {
            guard try number(place, 4) == 0x0201_4B50 else { throw ConversionError.damaged }
            let flags = try number(place + 8, 2), method = try number(place + 10, 2), checksum = try number(place + 16, 4)
            let packed = try number(place + 20, 4), size = try number(place + 24, 4), nameLength = try number(place + 28, 2)
            let start = try number(place + 42, 4)
            if flags & 1 != 0 { throw ConversionError.passwordProtected }
            guard place + 46 + nameLength <= bytes.count, method == 0 || method == 8,
                  let name = String(data: bytes[place + 46..<place + 46 + nameLength], encoding: .utf8),
                  try number(start, 4) == 0x0403_4B50 else { throw ConversionError.damaged }
            let content = start + 30 + (try number(start + 26, 2)) + (try number(start + 28, 2))
            guard content + packed <= bytes.count else { throw ConversionError.damaged }
            total += size
            guard total < 4_000_000_000 else { throw ConversionError("it's too big for me to clean") }
            entries.append(Entry(name: name, method: UInt16(method), checksum: UInt32(checksum), size: size, packed: bytes.subdata(in: content..<content + packed)))
            place += 46 + nameLength + (try number(place + 30, 2)) + (try number(place + 32, 2))
        }
    }

    func read(_ name: String) throws -> Data {
        guard let entry = entries.first(where: { $0.name == name }) else { throw ConversionError.damaged }
        if entry.size == 0 { return Data() }
        guard let data = entry.method == 0 ? entry.packed : try? (entry.packed as NSData).decompressed(using: .zlib) as Data,
              data.count == entry.size, Self.checksum(data) == entry.checksum else { throw ConversionError.damaged }
        return data
    }

    /// Replaces an entry's contents, and its name if `newName` is given.
    mutating func replace(_ name: String, with data: Data, newName: String? = nil) throws {
        guard let index = entries.firstIndex(where: { $0.name == name }) else { throw ConversionError.damaged }
        let deflated = data.isEmpty ? data : try (data as NSData).compressed(using: .zlib) as Data
        let isWorthIt = deflated.count < data.count
        entries[index] = Entry(name: newName ?? name, method: isWorthIt ? 8 : 0, checksum: Self.checksum(data), size: data.count, packed: isWorthIt ? deflated : data)
    }

    mutating func remove(_ names: Set<String>) { entries.removeAll { names.contains($0.name) } }

    /// Dates, comments and extra fields of the old file aren't written.
    func data() throws -> Data {
        var body = Data(), directory = Data()
        func put(_ value: Int, _ length: Int, _ target: inout Data) { for index in 0..<length { target.append(UInt8(truncatingIfNeeded: value >> (8 * index))) } }
        for entry in entries {
            let name = Data(entry.name.utf8)
            var facts = Data()
            put(20, 2, &facts); put(0x800, 2, &facts); put(Int(entry.method), 2, &facts)
            put(0, 2, &facts); put(0x21, 2, &facts)  // 1 January 1980, as Office writes.
            put(Int(entry.checksum), 4, &facts); put(entry.packed.count, 4, &facts); put(entry.size, 4, &facts)
            put(name.count, 2, &facts); put(0, 2, &facts)
            let start = body.count
            put(0x0403_4B50, 4, &body); body += facts; body += name; body += entry.packed
            put(0x0201_4B50, 4, &directory); put(20, 2, &directory); directory += facts
            put(0, 10, &directory); put(start, 4, &directory); directory += name
        }
        let start = body.count
        body += directory
        put(0x0605_4B50, 4, &body); put(0, 4, &body); put(entries.count, 2, &body); put(entries.count, 2, &body)
        put(directory.count, 4, &body); put(start, 4, &body); put(0, 2, &body)
        return body
    }

    private static let table: [UInt32] = (0..<256).map { value in (0..<8).reduce(UInt32(value)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 } }

    static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { bytes in ~bytes.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } }
    }
}
