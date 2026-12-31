import ConverterCore
import Foundation

/// Writes a ZIP archive in memory. PowerPoint files are ZIPs of XML files.
struct ZipFile {
    private var body = Data(), directory = Data(), count: UInt16 = 0

    mutating func add(_ name: String, _ content: Data) throws {
        // Pictures are compressed already. NSData's "zlib" is the plain deflate that ZIP uses.
        let isText = name.hasSuffix(".xml") || name.hasSuffix(".rels")
        let packed = isText ? try (content as NSData).compressed(using: .zlib) as Data : content
        guard body.count + packed.count < Int(UInt32.max), content.count < Int(UInt32.max) else { throw ConversionError.cannotWrite("the presentation is too big") }
        let path = Data(name.utf8)
        var facts = Data()
        facts.put(UInt16(20)); facts.put(UInt16(0x800)); facts.put(UInt16(isText ? 8 : 0))
        facts.put(UInt16(0)); facts.put(UInt16(0x21))  // 1 January 1980: ZIP's own "no date".
        facts.put(Self.checksum(content)); facts.put(UInt32(packed.count)); facts.put(UInt32(content.count))
        facts.put(UInt16(path.count)); facts.put(UInt16(0))
        let offset = UInt32(body.count)
        body.put(UInt32(0x0403_4B50)); body += facts; body += path; body += packed
        directory.put(UInt32(0x0201_4B50)); directory.put(UInt16(20)); directory += facts
        directory.put(UInt16(0)); directory.put(UInt16(0)); directory.put(UInt16(0)); directory.put(UInt32(0)); directory.put(offset)
        directory += path
        count += 1
    }

    func finish() -> Data {
        var result = body + directory
        result.put(UInt32(0x0605_4B50)); result.put(UInt16(0)); result.put(UInt16(0)); result.put(count); result.put(count)
        result.put(UInt32(directory.count)); result.put(UInt32(body.count)); result.put(UInt16(0))
        return result
    }

    private static let table: [UInt32] = (0..<256).map { value in (0..<8).reduce(UInt32(value)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 } }

    static func checksum(_ data: Data) -> UInt32 { ~data.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } }
}

extension Data {
    fileprivate mutating func put<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
