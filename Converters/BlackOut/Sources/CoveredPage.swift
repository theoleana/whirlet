import ConverterCore
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum CoveredPage {
    static func shownSize(_ page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    /// The page at 250 dots per inch with the boxes painted into the picture itself.
    static func picture(of page: PDFPage, boxes: [CGRect]) throws -> CGImage {
        let size = shownSize(page)
        guard size.width > 0, size.height > 0 else { throw ConversionError.damaged }
        let scale = min(250.0 / 72, 6000 / max(size.width, size.height))
        let width = max(Int((size.width * scale).rounded()), 1), height = max(Int((size.height * scale).rounded()), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ConversionError.renderFailed }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.setBlendMode(.copy)
        for box in boxes { context.fill(pixels(box, width, height)) }
        // As a JPEG, which goes into the PDF as it is and stays small.
        let data = NSMutableData()
        guard let image = context.makeImage(), let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw ConversionError.renderFailed }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(target), let source = CGImageSourceCreateWithData(data, nil), let small = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ConversionError.renderFailed }
        return small
    }

    /// Whole pixels, rounded outwards, with one more on each side for soft edges of letters.
    private static func pixels(_ box: CGRect, _ width: Int, _ height: Int) -> CGRect {
        CGRect(x: box.minX * CGFloat(width), y: (1 - box.maxY) * CGFloat(height), width: box.width * CGFloat(width), height: box.height * CGFloat(height)).integral.insetBy(dx: -1, dy: -1)
    }
}

/// Opens the finished file again and makes sure.
enum Check {
    static func isClean(_ data: Data, boxes: [Int: [CGRect]], pageCount: Int) throws {
        guard let provider = CGDataProvider(data: data as CFData), let raw = CGPDFDocument(provider), let catalog = raw.catalog,
              let document = PDFDocument(data: data), document.pageCount == pageCount else { throw ConversionError.renderFailed }
        // Only what every PDF needs. Anything else could hold words.
        guard keys(catalog).isSubset(of: ["Type", "Pages", "Version", "MarkInfo"]), raw.info.map(keys)?.isSubset(of: ["Producer", "CreationDate", "ModDate"]) != false else { throw ConversionError.notClean }
        for (index, rects) in boxes {
            try autoreleasepool {
                guard let page = document.page(at: index), let inside = raw.page(at: index + 1)?.dictionary else { throw ConversionError.renderFailed }
                var resources: CGPDFDictionaryRef?, fonts: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(inside, "Resources", &resources), let resources, CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts, CGPDFDictionaryGetCount(fonts) > 0 { throw ConversionError.notClean }
                guard (page.string ?? "").isEmpty, page.annotations.isEmpty, try isBlack(rects, on: page) else { throw ConversionError.notClean }
            }
        }
        withExtendedLifetime(raw) {}
    }

    private static func keys(_ dictionary: CGPDFDictionaryRef) -> Set<String> {
        var keys = Set<String>()
        CGPDFDictionaryApplyBlock(dictionary, { key, _, _ in keys.insert(String(cString: key)); return true }, nil)
        return keys
    }

    private static func isBlack(_ boxes: [CGRect], on page: PDFPage) throws -> Bool {
        let size = CoveredPage.shownSize(page), scale = min(2, 2000 / max(size.width, size.height))
        let width = max(Int(size.width * scale), 1), height = max(Int(size.height * scale), 1)
        var pixels = [UInt8](repeating: 255, count: width * height)
        try pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw ConversionError.renderFailed }
            context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
            page.draw(with: .cropBox, to: context)
        }
        for box in boxes {
            // Rows count from the top here, as in the boxes. The rim is mixed with what is next to it.
            let left = Int((box.minX * CGFloat(width)).rounded(.up)) + 1, right = Int(box.maxX * CGFloat(width)) - 1
            let top = Int((box.minY * CGFloat(height)).rounded(.up)) + 1, bottom = Int(box.maxY * CGFloat(height)) - 1
            guard left < right, top < bottom else { continue }
            for y in top..<bottom { for x in left..<right where pixels[y * width + x] > 40 { return false } }
        }
        return true
    }
}
