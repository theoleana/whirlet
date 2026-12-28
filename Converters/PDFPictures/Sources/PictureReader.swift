import AppKit
import CoreGraphics
import ImageIO

/// Turns a stored picture into a JPEG or PNG file. JPEGs come out exactly as they went in, where possible.
struct PictureReader {
    private let stream: CGPDFStreamRef
    private let values: CGPDFDictionaryRef
    private let width: Int, height: Int

    init?(_ stream: CGPDFStreamRef) {
        guard let values = CGPDFStreamGetDictionary(stream), let width = values.integer("Width"), let height = values.integer("Height"),
              width > 0, height > 0, width <= 60_000, height <= 60_000, width * height <= 400_000_000 else { return nil }
        (self.stream, self.values, self.width, self.height) = (stream, values, width, height)
    }

    func read() -> (data: Data, type: String)? {
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format) as Data?, !data.isEmpty else { return nil }
        let hasMask = values.stream("SMask") != nil || values.object("Mask") != nil
        if format == .raw {
            guard let image = raw(data) else { return nil }
            return (hasMask ? masked(image) : image).flatMap { Self.png($0) }.map { ($0, "png") }
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil).map(asInPDF) else { return nil }
        if hasMask { return masked(image).flatMap { Self.png($0) }.map { ($0, "png") } }
        if format == .jpegEncoded, image.colorSpace?.model != .cmyk { return (data, "jpg") }
        // JPEG 2000, and JPEGs in printing colours, which many programs show wrongly.
        return Self.jpeg(image).map { ($0, "jpg") }
    }

    /// Photoshop writes printing colours the wrong way round, and ImageIO turns them back. In a PDF only its own "Decode" counts.
    private func asInPDF(_ image: CGImage) -> CGImage {
        guard let space = image.colorSpace, space.model == .cmyk, let pixels = image.dataProvider else { return image }
        let decode = values.array("Decode")?.numbers
        return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel,
                       bytesPerRow: image.bytesPerRow, space: space, bitmapInfo: image.bitmapInfo, provider: pixels,
                       decode: decode?.count == 8 ? decode : nil, shouldInterpolate: false, intent: .defaultIntent) ?? image
    }

    // MARK: Pixels stored plainly

    private func raw(_ data: Data) -> CGImage? {
        let isStencil = values.isTrue("ImageMask")
        let bits = isStencil ? 1 : values.integer("BitsPerComponent") ?? 8
        // A stencil paints where it is 0, so as a grey picture it is black on white: right for scanned text.
        guard let space = isStencil ? CGColorSpaceCreateDeviceGray() : values.object("ColorSpace").flatMap({ Self.colorSpace($0) }) else { return nil }
        return Self.image(data, width, height, bits: bits, space, decode: values.array("Decode")?.numbers)
    }

    private static func image(_ data: Data, _ width: Int, _ height: Int, bits: Int, _ space: CGColorSpace, decode: [CGFloat]?) -> CGImage? {
        let row = (width * bits * space.numberOfComponents + 7) / 8
        guard [1, 2, 4, 8, 16].contains(bits), data.count >= row * height, let provider = CGDataProvider(data: data as CFData) else { return nil }
        let decode = decode?.count == space.numberOfComponents * 2 ? decode : nil
        return CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits * space.numberOfComponents, bytesPerRow: row,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: decode,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func colorSpace(_ object: CGPDFObjectRef, depth: Int = 0) -> CGColorSpace? {
        var name: UnsafePointer<CChar>?, array: CGPDFArrayRef?
        if CGPDFObjectGetValue(object, .name, &name), let name { return plain(String(cString: name)) }
        guard depth < 4, CGPDFObjectGetValue(object, .array, &array), let array, CGPDFArrayGetName(array, 0, &name), let name else { return nil }
        switch String(cString: name) {
        case "ICCBased":
            var profile: CGPDFStreamRef?, format = CGPDFDataFormat.raw
            guard CGPDFArrayGetStream(array, 1, &profile), let profile else { return nil }
            let count = CGPDFStreamGetDictionary(profile)?.integer("N")
            if let data = CGPDFStreamCopyData(profile, &format), let space = CGColorSpace(iccData: data), space.numberOfComponents == count { return space }
            return plain(count == 1 ? "DeviceGray" : count == 4 ? "DeviceCMYK" : "DeviceRGB")
        case "Indexed", "I":
            var base: CGPDFObjectRef?, last: CGPDFInteger = 0, text: CGPDFStringRef?, stream: CGPDFStreamRef?, format = CGPDFDataFormat.raw
            guard CGPDFArrayGetObject(array, 1, &base), let base, let space = colorSpace(base, depth: depth + 1),
                  CGPDFArrayGetInteger(array, 2, &last), (0...255).contains(last) else { return nil }
            var table = Data()
            if CGPDFArrayGetString(array, 3, &text), let text, let bytes = CGPDFStringGetBytePtr(text) {
                table = Data(bytes: bytes, count: CGPDFStringGetLength(text))
            } else if CGPDFArrayGetStream(array, 3, &stream), let stream, let data = CGPDFStreamCopyData(stream, &format) { table = data as Data }
            let needed = (last + 1) * space.numberOfComponents
            guard !table.isEmpty else { return nil }
            if table.count < needed { table.append(Data(count: needed - table.count)) }
            return table.withUnsafeBytes { CGColorSpace(indexedBaseSpace: space, last: last, colorTable: $0.bindMemory(to: UInt8.self).baseAddress!) }
        case "CalRGB": return CGColorSpace(name: CGColorSpace.sRGB)
        case "CalGray": return CGColorSpaceCreateDeviceGray()
        case let other: return plain(other)
        }
    }

    private static func plain(_ name: String) -> CGColorSpace? {
        switch name {
        case "DeviceGray", "G": return CGColorSpaceCreateDeviceGray()
        case "DeviceRGB", "RGB": return CGColorSpace(name: CGColorSpace.sRGB)
        case "DeviceCMYK", "CMYK": return CGColorSpaceCreateDeviceCMYK()
        default: return nil
        }
    }

    // MARK: See-through parts

    /// PDFs keep what is see-through in a second picture, which may have another size.
    private func masked(_ image: CGImage) -> CGImage? {
        var mask: CGImage?, size = (image.width, image.height)
        var format = CGPDFDataFormat.raw
        if let stream = values.stream("SMask") ?? values.stream("Mask"), let facts = CGPDFStreamGetDictionary(stream),
           let width = facts.integer("Width"), let height = facts.integer("Height"), width > 0, height > 0, width * height <= 400_000_000 {
            guard let data = CGPDFStreamCopyData(stream, &format) as Data? else { return nil }
            if values.stream("SMask") != nil {
                if format == .raw {
                    mask = Self.image(data, width, height, bits: facts.integer("BitsPerComponent") ?? 8, CGColorSpaceCreateDeviceGray(), decode: facts.array("Decode")?.numbers)
                } else if let source = CGImageSourceCreateWithData(data as CFData, nil) { mask = CGImageSourceCreateImageAtIndex(source, 0, nil) }
            } else if format == .raw, data.count >= (width + 7) / 8 * height, let provider = CGDataProvider(data: data as CFData) {
                mask = CGImage(maskWidth: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: (width + 7) / 8,
                               provider: provider, decode: facts.array("Decode")?.numbers, shouldInterpolate: false)
            }
            guard mask != nil else { return nil }
            if width * height > size.0 * size.1 { size = (width, height) }
        } else if let colours = values.array("Mask")?.numbers {
            // One colour stands for "nothing here".
            return image.copy(maskingColorComponents: colours) ?? image
        }
        guard let mask else { return image }
        guard let context = CGContext(data: nil, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let area = CGRect(x: 0, y: 0, width: size.0, height: size.1)
        context.interpolationQuality = .high
        context.clip(to: area, mask: mask)
        context.draw(image, in: area)
        return context.makeImage()
    }

    // MARK: Files

    private static func png(_ image: CGImage) -> Data? {
        // PNG has no printing colours.
        (image.colorSpace?.model == .cmyk || image.colorSpace?.baseColorSpace?.model == .cmyk ? screenColours(image) : image).flatMap { write($0, "public.png", [:]) }
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        screenColours(image).flatMap { write($0, "public.jpeg", [kCGImageDestinationLossyCompressionQuality: 0.92]) }
    }

    private static func screenColours(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    private static func write(_ image: CGImage, _ type: String, _ options: [CFString: Any]) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, options as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }
}

extension CGPDFArrayRef {
    var numbers: [CGFloat]? {
        var result: [CGFloat] = []
        for index in 0..<CGPDFArrayGetCount(self) {
            var value: CGFloat = 0
            guard CGPDFArrayGetNumber(self, index, &value) else { return nil }
            result.append(value)
        }
        return result
    }
}
