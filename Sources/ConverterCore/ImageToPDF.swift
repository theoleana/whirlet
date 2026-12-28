import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ConversionError: Error, Equatable {
    case unsupported
    case isFolder
    case missing
    case unreadable(String)
    case damaged
    case cannotWrite(String)

    public var message: String {
        switch self {
        case .unsupported: return "not a JPG, PNG or HEIC image"
        case .isFolder: return "folders aren't supported"
        case .missing: return "the file could not be found"
        case .unreadable(let why): return "couldn't be opened (\(why))"
        case .damaged: return "the image is damaged or incomplete"
        case .cannotWrite(let why): return "couldn't save the PDF (\(why))"
        }
    }
}

/// Turns one image into a one-page PDF next to it. Originals are only ever read.
public enum ImageToPDF {
    static let supportedTypes: [UTType] = [.jpeg, .png, .heic, .heif]

    /// Longest page side in points (A4 height). Only the page is scaled; every pixel is kept.
    static let maxPageSide: CGFloat = 842

    /// Converts `source` and returns the URL of the new PDF.
    public static func convert(_ source: URL) throws -> URL {
        let pdf = try pdfData(for: source)
        return try OutputFile.write(
            pdf,
            in: source.deletingLastPathComponent(),
            baseName: source.deletingPathExtension().lastPathComponent,
            fileExtension: "pdf"
        )
    }

    static func pdfData(for source: URL) throws -> Data {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
            throw ConversionError.missing
        }
        if isDirectory.boolValue { throw ConversionError.isFolder }

        let hasSupportedExtension = UTType(filenameExtension: source.pathExtension)
            .map { type in supportedTypes.contains { type.conforms(to: $0) } } ?? false

        // Check the header first so a huge unrelated file is never read in full.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard FileManager.default.isReadableFile(atPath: source.path) else {
            throw ConversionError.unreadable("permission denied")
        }
        guard let image = CGImageSourceCreateWithURL(source as CFURL, options),
              let typeID = CGImageSourceGetType(image),
              let type = UTType(typeID as String)
        else {
            throw hasSupportedExtension ? ConversionError.damaged : ConversionError.unsupported
        }
        // The real contents decide, not the file name.
        guard supportedTypes.contains(where: { type.conforms(to: $0) }) else {
            throw ConversionError.unsupported
        }

        let index = CGImageSourceGetPrimaryImageIndex(image)
        guard let bytes = try? Data(contentsOf: source, options: .mappedIfSafe),
              Completeness.isComplete(bytes, type: type),
              CGImageSourceGetStatus(image) == .statusComplete,
              CGImageSourceGetStatusAtIndex(image, index) == .statusComplete,
              let picture = CGImageSourceCreateImageAtIndex(image, index, options),
              picture.width > 0, picture.height > 0,
              picture.dataProvider?.data != nil  // Forces a full decode, so bad data fails here.
        else { throw ConversionError.damaged }

        let properties = CGImageSourceCopyPropertiesAtIndex(image, index, options) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)
            .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up

        return try render(picture, orientation: orientation, dpi: dpi(from: properties))
    }

    /// The image's own print resolution, ignoring missing or nonsensical values.
    private static func dpi(from properties: [CFString: Any]) -> CGFloat {
        guard let x = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue,
              let y = (properties[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue,
              abs(x - y) < 1, (36...2400).contains(x)
        else { return 72 }
        return CGFloat(x)
    }

    private static func render(
        _ picture: CGImage, orientation: CGImagePropertyOrientation, dpi: CGFloat
    ) throws -> Data {
        var size = CGSize(width: CGFloat(picture.width) * 72 / dpi, height: CGFloat(picture.height) * 72 / dpi)
        let shrink = min(1, maxPageSide / max(size.width, size.height))
        size.width *= shrink
        size.height *= shrink

        let (transform, page) = placement(orientation, size: size)
        var box = CGRect(origin: .zero, size: page)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw ConversionError.cannotWrite("the PDF could not be created") }

        context.beginPDFPage(nil)
        context.concatenate(transform)
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(origin: .zero, size: size))
        context.endPDFPage()
        context.closePDF()
        return data as Data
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
