import ConverterCore
import Foundation
import ImageIO

/// Takes everything out of a picture file but the picture. Where the format allows it, the stored picture is copied byte for byte.
enum PictureCleaner {
    static func clean(_ original: Data) throws -> Cleaned {
        let data = Data(original)  // Counts from zero.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?,
              CGImageSourceGetCount(source) > 0, CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw ConversionError.damaged }
        let turn = orientation(source)
        var result = facts(source)
        let (clean, dropped): (Data, Set<Detail>)
        switch type {
        case "public.jpeg": (clean, dropped) = try jpeg(data, turn)
        case "public.png": (clean, dropped) = try png(data, turn)
        case "org.webmproject.webp": (clean, dropped) = try webP(data, turn)
        case "com.compuserve.gif": (clean, dropped) = try gif(data)
        case "public.heic", "public.heif": (clean, dropped) = try HEIF.clean(data, record: turnRecord(turn))
        case "public.tiff": (clean, dropped) = (try tiff(source), [])
        default: throw ConversionError.unsupported
        }
        if result.removed.isEmpty { result.removed = dropped } else if dropped.contains(.extras) { result.removed.insert(.extras) }
        if result.removed.isEmpty { result.data = original; return result }

        guard let check = CGImageSourceCreateWithData(clean as CFData, nil), CGImageSourceGetCount(check) == CGImageSourceGetCount(source),
              let image = CGImageSourceCreateImageAtIndex(check, 0, nil), let old = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == old.width, image.height == old.height, orientation(check) == turn else { throw ConversionError.damaged }
        guard facts(check).removed.isEmpty else { throw ConversionError.staysUnclean }
        if hasGainMap(source), !hasGainMap(check) { result.remarks.append("Its extra HDR brightness is gone too") }
        result.data = clean
        return result
    }

    private static func hasGainMap(_ source: CGImageSource) -> Bool {
        [kCGImageAuxiliaryDataTypeHDRGainMap, "kCGImageAuxiliaryDataTypeISOGainMap" as CFString].contains { CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil }
    }

    private static func properties(_ source: CGImageSource, _ index: Int) -> [CFString: Any] { CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:] }
    private static func orientation(_ source: CGImageSource) -> Int { properties(source, 0)[kCGImagePropertyOrientation] as? Int ?? 1 }

    // MARK: What is in it

    /// Reads the details the way any program would, to name them.
    static func facts(_ source: CGImageSource) -> Cleaned {
        var found = Cleaned()
        for index in 0..<CGImageSourceGetCount(source) {
            if let gps = properties(source, index)[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty { found.removed.insert(.place) }
            guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) else { continue }
            for tag in CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? [] {
                guard let prefix = CGImageMetadataTagCopyPrefix(tag) as String?, let name = CGImageMetadataTagCopyName(tag) as String? else { continue }
                guard let detail = detail(prefix, name) else { continue }
                found.removed.insert(detail)
                if detail == .names { texts(CGImageMetadataTagCopyValue(tag)).forEach { found.remember($0) } }
            }
        }
        return found
    }

    private static func texts(_ value: CFTypeRef?) -> [String] {
        if let text = value as? String { return [text] }
        return (value as? [Any] ?? []).flatMap { item -> [String] in
            CFGetTypeID(item as CFTypeRef) == CGImageMetadataTagGetTypeID() ? texts(CGImageMetadataTagCopyValue(item as! CGImageMetadataTag)) : texts(item as CFTypeRef)
        }
    }

    /// What a detail tells, or nil for one that only describes the picture's shape and colours.
    private static func detail(_ prefix: String, _ name: String) -> Detail? {
        let neutral: Set<String> = [
            "Orientation", "XResolution", "YResolution", "ResolutionUnit", "PixelXDimension", "PixelYDimension", "ColorSpace", "ExifVersion", "FlashpixVersion",
            "ComponentsConfiguration", "YCbCrPositioning", "YCbCrSubSampling", "YCbCrCoefficients", "Compression", "PhotometricInterpretation", "BitsPerSample", "SamplesPerPixel",
            "PlanarConfiguration", "ImageWidth", "ImageLength", "TileWidth", "TileLength", "WhitePoint", "PrimaryChromaticities", "ReferenceBlackWhite", "TransferFunction",
            "CompressedBitsPerPixel", "InterlaceType", "Gamma", "Chromaticities", "hasXMP", "NativeDigest",
        ]
        if name.hasPrefix("GPS") || ["City", "State", "Country", "Location", "CountryCode", "LocationShown", "LocationCreated"].contains(name) { return .place }
        if neutral.contains(name) || prefix == "iio" { return nil }
        if ["creator", "Artist", "rights", "Copyright", "CameraOwnerName", "OwnerName", "Credit", "CaptionWriter", "CreatorContactInfo", "publisher", "contributor", "AuthorsPosition"].contains(name) { return .names }
        if name.contains("Date") || name.hasPrefix("SubSec") || name.hasPrefix("OffsetTime") { return .dates }
        if ["Software", "CreatorTool", "ProcessingSoftware"].contains(name) { return .app }
        if ["title", "description", "subject", "Headline", "ImageDescription", "UserComment", "Instructions", "Source", "TransmissionReference", "Category", "SupplementalCategories"].contains(name) { return .titles }
        if ["xmpMM", "stEvt", "stRef"].contains(prefix) || name == "History" { return .history }
        if ["exif", "exifEX", "aux", "tiff"].contains(prefix) { return .camera }
        return .other
    }

    // MARK: Formats

    /// The smallest camera record there is, holding only which way up the picture goes.
    private static func turnRecord(_ turn: Int) -> Data {
        Data([0x49, 0x49, 0x2A, 0, 8, 0, 0, 0, 1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0, UInt8(turn), 0, 0, 0, 0, 0, 0, 0])
    }

    private static func jpeg(_ data: Data, _ turn: Int) throws -> (Data, Set<Detail>) {
        let bytes = [UInt8](data), end = bytes.count
        var out = Data([0xFF, 0xD8]), dropped: Set<Detail> = [], at = 2
        let record = Data("Exif\0\0".utf8) + turnRecord(turn)
        func starts(_ text: String, _ place: Int) -> Bool { bytes[place..<min(end, place + text.utf8.count)].elementsEqual(text.utf8) }
        var isTurnWritten = turn == 1
        func writeTurn() {
            guard !isTurnWritten else { return }
            out += [0xFF, 0xE1, 0, UInt8(record.count + 2)]
            out += record
            isTurnWritten = true
        }
        while true {
            guard at + 1 < end, bytes[at] == 0xFF else { throw ConversionError.damaged }
            let marker = bytes[at + 1]
            if marker == 0xFF { at += 1; continue }  // Padding.
            if marker == 0xD9 {
                out += [0xFF, 0xD9]
                // Phones put a second picture or a short film behind the first.
                if bytes[(at + 2)...].contains(where: { $0 != 0 }) { dropped.insert(.extras) }
                return (out, dropped)
            }
            guard at + 3 < end else { throw ConversionError.damaged }
            let next = at + 2 + Int(bytes[at + 2]) << 8 + Int(bytes[at + 3])
            guard next >= at + 4, next <= end else { throw ConversionError.damaged }
            let body = at + 4
            var keeps = true
            switch marker {
            case 0xE0:
                keeps = starts("JFIF\0", body)
                if keeps, next - body > 14 {  // With a small preview, which may show an older state of the picture.
                    out += [0xFF, 0xE0, 0, 16]
                    out += bytes[body..<body + 12]
                    out += [0, 0]
                    dropped.insert(.preview)
                    at = next
                    continue
                }
            case 0xE1:
                keeps = false
                if Data(bytes[body..<next]) == record { at = next; writeTurn(); continue }
            case 0xE2: keeps = starts("ICC_PROFILE\0", body)
            case 0xEE: keeps = starts("Adobe", body)
            case 0xE3...0xED, 0xEF, 0xFE: keeps = false
            default: break
            }
            if marker != 0xE0 { writeTurn() }
            guard keeps else { dropped.insert(.other); at = next; continue }
            out += bytes[at..<next]
            at = next
            guard marker == 0xDA else { continue }
            // The picture itself runs until a marker that isn't part of it.
            let begin = at
            while at + 1 < end, !(bytes[at] == 0xFF && bytes[at + 1] != 0 && !(0xD0...0xD7).contains(bytes[at + 1])) { at += 1 }
            guard at + 1 < end else { throw ConversionError.damaged }
            out += bytes[begin..<at]
        }
    }

    private static func number(_ data: Data, _ at: Int) -> Int { data[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }

    private static func png(_ data: Data, _ turn: Int) throws -> (Data, Set<Detail>) {
        let kept: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND", "tRNS", "gAMA", "cHRM", "sRGB", "iCCP", "sBIT", "bKGD", "pHYs", "hIST", "cICP", "mDCV", "cLLI", "mDCv", "cLLi", "acTL", "fcTL", "fdAT"]
        var out = Data(data.prefix(8)), dropped: Set<Detail> = [], at = 8
        let record = turnRecord(turn)
        while true {
            guard at + 12 <= data.count else { throw ConversionError.damaged }
            let length = number(data, at), next = at + 12 + length
            guard next <= data.count, let name = String(data: data[at + 4..<at + 8], encoding: .ascii) else { throw ConversionError.damaged }
            if kept.contains(name) { out += data[at..<next] } else if name != "eXIf" || data[at + 8..<at + 8 + length] != record { dropped.insert(.other) }
            if name == "IHDR", turn != 1 {
                let chunk = Data("eXIf".utf8) + record
                out += big(UInt32(record.count)) + chunk + big(Archive.checksum(chunk))
            }
            at = next
            if name == "IEND" {
                // Some editors leave the rest of a bigger, older picture here.
                if at < data.count { dropped.insert(.extras) }
                return (out, dropped)
            }
        }
    }

    private static func big(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    private static func little(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }

    private static func webP(_ data: Data, _ turn: Int) throws -> (Data, Set<Detail>) {
        guard data.count > 20 else { throw ConversionError.damaged }
        func size(_ at: Int) -> Int { data[at..<at + 4].reversed().reduce(0) { $0 << 8 | Int($1) } }
        let end = 8 + size(4), record = turnRecord(turn)
        guard end <= data.count else { throw ConversionError.damaged }
        var body = Data("WEBP".utf8), dropped: Set<Detail> = end < data.count ? [.extras] : [], at = 12, flags: Int?
        while at + 8 <= end {
            let length = size(at + 4), next = min(at + 8 + length + length % 2, end)
            guard at + 8 + length <= end else { throw ConversionError.damaged }
            let name = String(decoding: data[at..<at + 4], as: UTF8.self)
            if ["VP8 ", "VP8L", "VP8X", "ALPH", "ANIM", "ANMF", "ICCP"].contains(name) {
                if name == "VP8X" { flags = body.count + 8 }
                body += data[at..<next]
            } else if name != "EXIF" || data[at + 8..<at + 8 + length] != record { dropped.insert(.other) }
            at = next
        }
        if let flags {
            body[flags] &= ~0b1100  // "Has camera details" and "has a description".
            if turn != 1 { body[flags] |= 0b1000; body += Data("EXIF".utf8) + little(record.count) + record }
        }
        return (Data("RIFF".utf8) + little(body.count) + body, dropped)
    }

    private static func gif(_ data: Data) throws -> (Data, Set<Detail>) {
        guard data.count > 13 else { throw ConversionError.damaged }
        func table(_ flags: UInt8) -> Int { flags & 0x80 == 0 ? 0 : 3 << (Int(flags & 7) + 1) }
        var at = 13 + table(data[10]), dropped: Set<Detail> = []
        guard at < data.count else { throw ConversionError.damaged }
        var out = Data(data[..<at])
        func skipBlocks(_ from: Int) throws -> Int {
            var place = from
            while place < data.count, data[place] != 0 { place += Int(data[place]) + 1 }
            guard place < data.count else { throw ConversionError.damaged }
            return place + 1
        }
        while at < data.count {
            let begin = at
            switch data[at] {
            case 0x3B:
                out.append(0x3B)
                if at + 1 < data.count { dropped.insert(.extras) }
                return (out, dropped)
            case 0x2C:
                guard at + 10 < data.count else { throw ConversionError.damaged }
                at = try skipBlocks(at + 10 + table(data[at + 9]) + 1)
                out += data[begin..<at]
            case 0x21:
                guard at + 2 < data.count else { throw ConversionError.damaged }
                let kind = data[at + 1]
                at = try skipBlocks(at + 2)
                // Of the "application" blocks, only those for repeating and for colours belong to the picture.
                let isKept = kind == 0xF9 || kind == 0x01 || (kind == 0xFF && at - begin > 14 && ["NETSCAPE", "ANIMEXTS", "ICCRGBG1"].contains(String(decoding: data[begin + 3..<begin + 11], as: UTF8.self)))
                if isKept { out += data[begin..<at] } else { dropped.insert(.other) }
            default: throw ConversionError.damaged
            }
        }
        throw ConversionError.damaged
    }

    /// Written again, which loses nothing for this type.
    private static func tiff(_ source: CGImageSource) throws -> Data {
        let data = NSMutableData(), count = CGImageSourceGetCount(source)
        guard let destination = CGImageDestinationCreateWithData(data, "public.tiff" as CFString, count, nil) else { throw ConversionError.damaged }
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw ConversionError.damaged }
            let old = properties(source, index)
            var kept: [CFString: Any] = [:]
            for key in [kCGImagePropertyOrientation, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { kept[key] = old[key] }
            // Packed without loss, except where the file had something smaller that macOS can't write again.
            let packing = (old[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFCompression] as? Int ?? 1
            kept[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: packing == 1 ? 1 : 5]
            CGImageDestinationAddImage(destination, image, kept as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.damaged }
        return data as Data
    }
}
