import ConverterCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns an image into PDF pages. Shared by the converters that make PDFs from pictures.
public enum ImagePDF {
    /// File name extensions of the pictures it reads.
    public static let types = ["jpg", "jpeg", "jpe", "png", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp", "avif"]

    private static let supportedTypes: [UTType] =
        [.jpeg, .png, .heic, .heif, .tiff, .webP, .gif, .bmp] + [UTType("public.avif")].compactMap { $0 }

    /// Longest page side in points (A4 height). Only the page is scaled; every pixel is kept.
    static let maxPageSide: CGFloat = 842

    /// For converters that let the owner choose the page size.
    public static func paperSetting(_ title: String, note: String? = nil) -> ConverterSetting {
        ConverterSetting(id: "paper", title: title, choices: [.init("own", "Same as the photo", "no edges"), .init("a4", "A4", "210 × 297 mm"), .init("letter", "US Letter", "8.5 × 11 in")], usual: "own", note: note)
    }
    private static let papers = ["a4": CGSize(width: 595.28, height: 841.89), "letter": CGSize(width: 612, height: 792)]

    /// JPEG quality for photos stored in formats PDF can't hold directly (HEIC, AVIF).
    static let photoQuality = 0.9

    private struct Page {
        let picture: CGImage
        let orientation: CGImagePropertyOrientation
        let dpi: CGFloat
    }

    /// True if the contents are a picture macOS can read, whatever the file is called.
    public static func isImage(_ file: URL) -> Bool {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
            .map { type in supportedTypes.contains { type.conforms(to: $0) } } ?? false
    }

    /// False if the picture was cut off, which ImageIO often doesn't notice.
    public static func isComplete(_ data: Data, source: CGImageSource) -> Bool {
        guard CGImageSourceGetStatus(source) == .statusComplete, let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { return false }
        return Completeness.isComplete(data, type: type)
    }

    /// `paper` is a choice of `paperSetting`. On real paper the picture is as large as fits, with the sheet turned its way.
    public static func pdfData(for source: URL, paper: String = "own") throws -> Data {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let image = CGImageSourceCreateWithURL(source as CFURL, options),
              let typeID = CGImageSourceGetType(image),
              let type = UTType(typeID as String)
        else { throw types.contains(source.pathExtension.lowercased()) ? ConversionError.damaged : .unsupported }
        // The real contents decide, not the file name.
        guard supportedTypes.contains(where: { type.conforms(to: $0) }) else { throw ConversionError.unsupported }
        guard let bytes = try? Data(contentsOf: source, options: .mappedIfSafe),
              Completeness.isComplete(bytes, type: type),
              CGImageSourceGetStatus(image) == .statusComplete
        else { throw ConversionError.damaged }

        // A TIFF can be a scan with many pages. For the others, the main picture (a GIF's first frame).
        let indexes = type.conforms(to: .tiff) ? Array(0..<CGImageSourceGetCount(image)) : [CGImageSourceGetPrimaryImageIndex(image)]
        guard !indexes.isEmpty else { throw ConversionError.damaged }
        let isPhotoFormat = type.conforms(to: .heic) || type.conforms(to: .heif) || type.identifier == "public.avif"

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil)
        else { throw ConversionError.renderFailed }
        for index in indexes {
            try autoreleasepool {
                var page = try load(image, index, options)
                if isPhotoFormat, let smaller = asJPEG(page.picture) {
                    page = Page(picture: smaller, orientation: page.orientation, dpi: page.dpi)
                }
                draw(page, on: papers[paper], in: context)
            }
        }
        context.closePDF()
        return data as Data
    }

    private static func load(_ image: CGImageSource, _ index: Int, _ options: CFDictionary) throws -> Page {
        guard CGImageSourceGetStatusAtIndex(image, index) == .statusComplete,
              let picture = CGImageSourceCreateImageAtIndex(image, index, options),
              picture.width > 0, picture.height > 0,
              picture.dataProvider?.data != nil  // Forces a full decode, so bad data fails here.
        else { throw ConversionError.damaged }
        let properties = CGImageSourceCopyPropertiesAtIndex(image, index, options) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)
            .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
        return Page(picture: picture, orientation: orientation, dpi: dpi(from: properties))
    }

    /// The same pixels as a high-quality JPEG, which PDF stores as is. Without this, macOS stores HEIC
    /// photos uncompressed-lossless, several times bigger than the original.
    /// Pictures with transparency keep the lossless route, because JPEG has none.
    private static func asJPEG(_ picture: CGImage) -> CGImage? {
        guard [.none, .noneSkipFirst, .noneSkipLast].contains(picture.alphaInfo) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: photoQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let source = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    /// The image's own print resolution, ignoring missing or nonsensical values.
    private static func dpi(from properties: [CFString: Any]) -> CGFloat {
        guard let x = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue,
              let y = (properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue,
              abs(x - y) < 1, (36...2400).contains(x)
        else { return 72 }
        return CGFloat(x)
    }

    private static func draw(_ page: Page, on sheet: CGSize?, in context: CGContext) {
        let picture = page.picture
        var size = CGSize(width: CGFloat(picture.width) * 72 / page.dpi, height: CGFloat(picture.height) * 72 / page.dpi)
        let shrink = min(1, maxPageSide / max(size.width, size.height))
        size.width *= shrink
        size.height *= shrink

        var (transform, paper) = placement(page.orientation, size: size)
        if let sheet {
            let turned = paper.width > paper.height ? CGSize(width: sheet.height, height: sheet.width) : sheet
            let scale = min(turned.width / paper.width, turned.height / paper.height)
            transform = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: (turned.width - paper.width * scale) / 2, y: (turned.height - paper.height * scale) / 2))
            paper = turned
        }
        var box = CGRect(origin: .zero, size: paper)
        context.beginPage(mediaBox: &box)
        context.concatenate(transform)
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(origin: .zero, size: size))
        context.endPage()
    }

    /// Rotates/flips the drawing instead of the pixels, so orientation costs no quality.
    /// `size` is the unrotated drawing size; PDF coordinates start at the bottom left.
    static func placement(
        _ orientation: CGImagePropertyOrientation, size: CGSize
    ) -> (transform: CGAffineTransform, page: CGSize) {
        let w = size.width, h = size.height
        let turned = CGSize(width: h, height: w)
        switch orientation {
        case .up: return (.identity, size)
        case .upMirrored: return (CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0), size)
        case .down: return (CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h), size)
        case .downMirrored: return (CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h), size)
        case .leftMirrored: return (CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w), turned)
        case .right: return (CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w), turned)
        case .rightMirrored: return (CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0), turned)
        case .left: return (CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0), turned)
        }
    }
}
