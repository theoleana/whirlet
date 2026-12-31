import ConverterCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Shrinks the pictures in an Office file, keeping every link to them right.
enum OfficePictures {
    /// The longest side in pixels, and the JPEG quality.
    struct Size { let longest: Int, quality: Double }
    /// Sharp on a full screen slide and on a printed A4 page.
    static let usual = Size(longest: 2000, quality: 0.75)
    /// The other choices in Settings.
    static let sizes = ["smaller": Size(longest: 1200, quality: 0.65), "sharper": Size(longest: 3000, quality: 0.85)]
    /// Pictures below this many bytes aren't worth touching.
    static let worthwhile = 50_000

    /// Returns how many pictures became smaller.
    static func shrink(in archive: inout Archive, to size: Size, job: Job) throws -> Int {
        var count = 0, renamed: [String: String] = [:]
        for name in archive.names where name.contains("/media/") && ["jpg", "jpeg", "png", "tif", "tiff", "bmp"].contains((name as NSString).pathExtension.lowercased()) {
            if job.isCancelled { throw ConversionError.cancelled }
            try autoreleasepool {
                let old = try archive.read(name)
                guard old.count > worthwhile, let new = smaller(old, size), new.data.count < old.count * 9 / 10 else { return }
                let type = (name as NSString).pathExtension.lowercased()
                if new.type == "jpg" ? ["jpg", "jpeg"].contains(type) : type == "png" { try archive.replace(name, with: new.data) } else {
                    let base = (name as NSString).deletingPathExtension
                    var free = "\(base).\(new.type)", number = 2
                    while archive.names.contains(where: { $0.lowercased() == free.lowercased() }) { free = "\(base)_\(number).\(new.type)"; number += 1 }
                    try archive.replace(name, with: new.data, newName: free)
                    renamed[name] = free
                }
                count += 1
            }
        }
        if !renamed.isEmpty { try relink(renamed, in: &archive) }
        return count
    }

    /// The picture with fewer pixels or as a JPEG, or nil if it's best left alone.
    static func smaller(_ data: Data, _ size: Size) -> (data: Data, type: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete, let kind = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let space = image.colorSpace,
              space.model == .rgb || space.model == .monochrome || space.model == .indexed, image.bitsPerComponent <= 16 else { return nil }
        let longest = max(image.width, image.height)
        guard longest > 64 else { return nil }
        let scale = min(1, CGFloat(size.longest) / CGFloat(longest))
        let isClear = hasTransparency(image)
        guard let picture = redrawn(image, scale, isClear: isClear) else { return nil }
        // Office shows the pixels as they are stored, so a photo's "turned" mark has to stay a mark.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let turned = properties?[kCGImagePropertyOrientation]

        let png = kind.conforms(to: .jpeg) ? nil : encoded(picture, .png, size, turned)
        let jpg = isClear ? nil : encoded(picture, .jpeg, size, turned)
        // Screenshots and diagrams stay PNG, which is sharper, unless JPEG is far smaller.
        if let jpg, png.map({ jpg.count * 2 < $0.count }) ?? true { return (jpg, "jpg") }
        return png.map { ($0, "png") }
    }

    private static func hasTransparency(_ image: CGImage) -> Bool {
        if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { return false }
        // Many PNGs could be see-through but aren't anywhere. Look at the alpha of every pixel.
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.data else { return true }
        return UnsafeRawBufferPointer(start: pixels, count: image.width * image.height).contains { $0 < 250 }
    }

    private static func redrawn(_ image: CGImage, _ scale: CGFloat, isClear: Bool) -> CGImage? {
        let width = max(1, Int((CGFloat(image.width) * scale).rounded())), height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha = isClear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func encoded(_ image: CGImage, _ type: UTType, _ size: Size, _ turned: Any?) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        var properties: [CFString: Any] = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: size.quality] : [:]
        if let turned { properties[kCGImagePropertyOrientation] = turned }
        CGImageDestinationAddImage(target, image, properties as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }

    // MARK: Links

    /// Pictures are named in small ".rels" files beside the parts that use them, and their types in one list.
    private static func relink(_ renamed: [String: String], in archive: inout Archive) throws {
        for name in archive.names where name.hasSuffix(".rels") {
            let document = try XMLDocument(data: try archive.read(name), options: .nodePreserveAll)
            // "ppt/slides/_rels/slide1.xml.rels" speaks for "ppt/slides/slide1.xml".
            let folder = ((name as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            var isChanged = false
            for link in document.rootElement()?.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                guard link.attribute(forName: "TargetMode")?.stringValue != "External", let target = link.attribute(forName: "Target"), let path = target.stringValue,
                      let new = renamed[resolved(path.removingPercentEncoding ?? path, from: folder)] else { continue }
                target.stringValue = (path as NSString).deletingLastPathComponent + "/" + ((new as NSString).lastPathComponent)
                isChanged = true
            }
            if isChanged { try archive.replace(name, with: document.xmlData(options: .nodePreserveAll)) }
        }
        let list = "[Content_Types].xml"
        let document = try XMLDocument(data: try archive.read(list), options: .nodePreserveAll)
        guard let root = document.rootElement() else { throw ConversionError.damaged }
        let known = (root.children ?? []).compactMap { $0 as? XMLElement }
        for part in known where part.localName == "Override" {
            guard let name = part.attribute(forName: "PartName"), let path = name.stringValue, let new = renamed[String(path.dropFirst())] else { continue }
            name.stringValue = "/" + new
            part.attribute(forName: "ContentType")?.stringValue = new.hasSuffix(".png") ? "image/png" : "image/jpeg"
        }
        for (type, mime) in [("jpg", "image/jpeg"), ("png", "image/png")] where renamed.values.contains(where: { $0.hasSuffix(".\(type)") }) {
            guard !known.contains(where: { $0.localName == "Default" && $0.attribute(forName: "Extension")?.stringValue?.lowercased() == type }) else { continue }
            let entry = XMLElement(name: "Default", uri: root.uri)
            entry.setAttributesWith(["Extension": type, "ContentType": mime])
            root.insertChild(entry, at: 0)
        }
        try archive.replace(list, with: document.xmlData(options: .nodePreserveAll))
    }

    static func resolved(_ path: String, from folder: String) -> String {
        if path.hasPrefix("/") { return String(path.dropFirst()) }
        var parts = folder.split(separator: "/").map(String.init)
        for part in path.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }
}
