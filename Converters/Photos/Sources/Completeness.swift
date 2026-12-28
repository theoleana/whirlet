import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageIO decodes many cut-off pictures without complaint, leaving part of the picture blank.
/// These checks look for the format's own end marker instead. (ImageIO does reject cut-off HEICs.)
enum Completeness {
    static func isComplete(_ data: Data, source: CGImageSource) -> Bool {
        guard CGImageSourceGetStatus(source) == .statusComplete, let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { return false }
        return isComplete(data, type: type)
    }

    private static func isComplete(_ data: Data, type: UTType) -> Bool {
        data.withUnsafeBytes { bytes in
            if type.conforms(to: .jpeg) { return jpeg(bytes) }
            if type.conforms(to: .png) { return png(bytes) }
            if type.conforms(to: .gif) { return bytes.last { $0 != 0 } == 0x3B }  // The trailer byte.
            // These two state their own length near the start.
            if type.conforms(to: .webP) { return bytes.count >= 12 && littleEndian(bytes, at: 4) + 8 <= bytes.count }
            if type.conforms(to: .bmp) { return bytes.count >= 6 && littleEndian(bytes, at: 2) <= bytes.count }
            return true
        }
    }

    private static func littleEndian(_ b: UnsafeRawBufferPointer, at i: Int) -> Int {
        (0..<4).reduce(0) { $0 | Int(b[i + $1]) << (8 * $1) }
    }

    /// Steps over the header blocks (which may hold a thumbnail with its own end marker) to the
    /// picture data, then looks for the end marker FF D9.
    private static func jpeg(_ b: UnsafeRawBufferPointer) -> Bool {
        var i = 2
        while i + 3 < b.count {
            guard b[i] == 0xFF else { return false }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }  // Padding.
            if marker == 0xDA {
                var j = i + 2
                while j + 1 < b.count {
                    if b[j] == 0xFF && b[j + 1] == 0xD9 { return true }
                    j += 1
                }
                return false
            }
            i += 2 + (Int(b[i + 2]) << 8) + Int(b[i + 3])
        }
        return false
    }

    /// Steps through the blocks until the IEND block.
    private static func png(_ b: UnsafeRawBufferPointer) -> Bool {
        var i = 8
        while i + 12 <= b.count {
            if b[i + 4] == 0x49, b[i + 5] == 0x45, b[i + 6] == 0x4E, b[i + 7] == 0x44 { return true }
            let length = b[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            i += 12 + length
        }
        return false
    }
}
