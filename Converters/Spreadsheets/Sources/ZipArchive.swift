import ConverterCore
import Foundation
import zlib

/// Reads parts of a zip file from memory. Files come from anywhere, so nothing in them is believed: every place is checked,
/// and unpacking stops at a limit, whatever size the file claims.
struct ZipArchive {
    private struct Entry { let method: Int, crc: UInt32, packed: Int, size: Int, header: Int }
    private let data: Data
    private var entries: [String: Entry] = [:]
    /// How much may still be unpacked from this file.
    private(set) var allowance: Int

    init(_ data: Data, limit: Int) throws {
        self.data = data
        allowance = limit
        // The list is found from the end, before a comment of at most 65535 bytes.
        let start = max(0, data.count - 65_557)
        guard data.count >= 22, let end = data.range(of: Data([0x50, 0x4B, 5, 6]), options: .backwards, in: start..<data.count)?.lowerBound else { throw ConversionError.damaged }
        var count = try number(end + 10, 2), place = try number(end + 16, 4)
        if count == 0xFFFF || place == 0xFFFF_FFFF {  // Zip64.
            guard try number(end - 20, 4) == 0x0706_4B50 else { throw ConversionError.damaged }
            let wide = try number(end - 12, 8)
            guard try number(wide, 4) == 0x0606_4B50 else { throw ConversionError.damaged }
            (count, place) = (try number(wide + 32, 8), try number(wide + 48, 8))
        }
        guard count <= 100_000 else { throw ConversionError.damaged }
        for _ in 0..<count {
            guard try number(place, 4) == 0x0201_4B50 else { throw ConversionError.damaged }
            let name = try number(place + 28, 2), extra = try number(place + 30, 2), comment = try number(place + 32, 2)
            var size = try number(place + 24, 4), packed = try number(place + 20, 4), header = try number(place + 42, 4)
            var field = place + 46 + name
            let fields = field + extra
            while field + 4 <= fields {
                let length = try number(field + 2, 2)
                if try number(field, 2) == 1 {
                    var value = field + 4
                    if size == 0xFFFF_FFFF { size = try number(value, 8); value += 8 }
                    if packed == 0xFFFF_FFFF { packed = try number(value, 8); value += 8 }
                    if header == 0xFFFF_FFFF { header = try number(value, 8) }
                }
                field += 4 + length
            }
            if try number(place + 8, 2) & 1 == 1 { throw ConversionError.passwordProtected }
            let path = String(decoding: try bytes(place + 46, name), as: UTF8.self)
            entries[path.lowercased()] = Entry(method: try number(place + 10, 2), crc: UInt32(try number(place + 16, 4)), packed: packed, size: size, header: header)
            place = fields + comment
        }
    }

    private func bytes(_ offset: Int, _ count: Int) throws -> Data {
        guard offset >= 0, count >= 0, count <= data.count, offset <= data.count - count else { throw ConversionError.damaged }
        return data[data.startIndex + offset..<data.startIndex + offset + count]
    }

    private func number(_ offset: Int, _ count: Int) throws -> Int {
        let value = try bytes(offset, count).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard value < 1 << 60 else { throw ConversionError.damaged }
        return Int(value)
    }

    /// The contents of a part, or nil if there is none of that name.
    mutating func read(_ path: String, isStopped: () -> Bool = { false }) throws -> Data? {
        guard let entry = entries[path.lowercased()] else { return nil }
        guard try number(entry.header, 4) == 0x0403_4B50 else { throw ConversionError.damaged }
        let packed = try bytes(entry.header + 30 + number(entry.header + 26, 2) + number(entry.header + 28, 2), entry.packed)
        let result: Data
        switch entry.method {
        case 0:
            guard packed.count <= allowance else { throw ConversionError.tooMuchInside }
            result = Data(packed)
        case 8: result = try Self.inflate(packed, limit: allowance, isStopped)
        default: throw ConversionError.damaged
        }
        guard result.count == entry.size, Self.checksum(result) == entry.crc else { throw ConversionError.damaged }
        allowance -= result.count
        return result
    }

    private static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(truncatingIfNeeded: crc32_z(0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)) }
    }

    private static func inflate(_ packed: Data, limit: Int, _ isStopped: () -> Bool) throws -> Data {
        guard packed.count < Int(UInt32.max), !packed.isEmpty else { throw ConversionError.damaged }
        var stream = z_stream()
        guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ConversionError.damaged }
        defer { inflateEnd(&stream) }
        var result = Data(), chunk = [UInt8](repeating: 0, count: 1 << 18)
        return try packed.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            while true {
                if isStopped() { throw ConversionError.cancelled }
                let (status, made) = chunk.withUnsafeMutableBufferPointer { output -> (Int32, Int) in
                    stream.next_out = output.baseAddress
                    stream.avail_out = UInt32(output.count)
                    let status = zlib.inflate(&stream, Z_NO_FLUSH)
                    return (status, output.count - Int(stream.avail_out))
                }
                guard status == Z_OK || status == Z_STREAM_END, made > 0 || status == Z_STREAM_END else { throw ConversionError.damaged }
                guard result.count + made <= limit else { throw ConversionError.tooMuchInside }
                result.append(contentsOf: chunk[0..<made])
                if status == Z_STREAM_END { return result }
            }
        }
    }
}

extension ConversionError {
    static let tooMuchInside = ConversionError("it unpacks to more than Whirlet can handle")
}
