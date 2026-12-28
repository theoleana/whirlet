import ConverterCore
import CoreGraphics
import Foundation
import ImagePDF
import ImageIO
import UniformTypeIdentifiers

enum PhotoFormat: String {
    case jpg, png, heic, webp

    var title: String { self == .webp ? "WebP" : rawValue.uppercased() }
    var keepsTransparency: Bool { self != .jpg }

    /// ImageIO's scale for JPG and HEIC, cwebp's (divided by 100) for WebP. Chosen to look alike.
    var smallQuality: Double {
        switch self {
        case .jpg: return 0.7
        case .heic: return 0.55
        case .webp, .png: return 0.78
        }
    }

    /// Nil where macOS can read the format but not write it.
    fileprivate var type: UTType? {
        switch self {
        case .jpg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .webp: return nil
        }
    }
}

/// A decoded photo, turned upright, with its date, camera and place kept for the copy.
struct Photo {
    static let cwebp = Tool.bundled(folder: "Photos", name: "cwebp", path: "libwebp-1.6.0-mac-arm64/bin/cwebp")

    let image: CGImage
    private let details: [CFString: Any]

    /// `format` is what it will be saved as: it decides whether transparency becomes white.
    init(_ file: URL, format: PhotoFormat) throws {
        guard try PhotoResult.size(of: file) > 0 else { throw ConversionError.empty }
        guard ImagePDF.isImage(file), let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let bytes = try? Data(contentsOf: file, options: .mappedIfSafe), Completeness.isComplete(bytes, source: source)
        else { throw ConversionError.damaged }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let picture = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw ConversionError.damaged }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up

        image = try Self.draw(picture, orientation, scale: 1, transparent: format.keepsTransparency && picture.hasTransparency, webSafe: format == .webp)
        var kept: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary,
                    kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { kept[key] = properties[key] }
        // The pixels are upright now, so a leftover rotation would turn them again.
        if var tiff = kept[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = nil
            kept[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = kept[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            kept[kCGImagePropertyExifDictionary] = exif
        }
        details = kept
    }

    private init(image: CGImage, details: [CFString: Any]) {
        self.image = image
        self.details = details
    }

    /// A new picture without a date, camera or place.
    init(plain image: CGImage) { self.init(image: image, details: [:]) }

    /// The same photo with another picture in it.
    func replacing(image: CGImage) -> Photo { Photo(image: image, details: details) }

    func scaled(toFit side: Int) throws -> Photo {
        let longest = max(image.width, image.height)
        return longest <= side ? self : try scaled(by: Double(side) / Double(longest))
    }

    func scaled(by scale: Double) throws -> Photo {
        guard scale < 1 else { return self }
        return Photo(image: try Self.draw(image, .up, scale: scale, transparent: image.hasTransparency, webSafe: false), details: details)
    }

    func encoded(as format: PhotoFormat, quality: Double, job: Job) throws -> Data {
        if job.isCancelled { throw ConversionError.cancelled }
        guard let type = format.type else { return try webP(quality: quality, job: job) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw ConversionError.photoFailed }
        CGImageDestinationAddImage(destination, image, details.merging([kCGImageDestinationLossyCompressionQuality: quality]) { $1 } as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.photoFailed }
        return data as Data
    }

    /// macOS reads WebP but doesn't write it, so Google's own encoder does.
    private func webP(quality: Double, job: Job) throws -> Data {
        try job.withTemporaryFolder { folder in
            let input = folder.appendingPathComponent("in.png"), result = folder.appendingPathComponent("out.webp")
            try encoded(as: .png, quality: 1, job: job).write(to: input)
            let run = try job.run(Self.cwebp.locate(), [
                "-quiet", "-mt", "-metadata", "all", "-q", String(Int((quality * 100).rounded())), input.path, "-o", result.path,
            ], timeout: 180)
            guard run.status == 0, let data = try? Data(contentsOf: result), !data.isEmpty else { throw ConversionError.photoFailed }
            return data
        }
    }

    private static func draw(_ picture: CGImage, _ orientation: CGImagePropertyOrientation, scale: Double, transparent: Bool, webSafe: Bool) throws -> CGImage {
        let sideways = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        let w = max(1, (Double(picture.width) * scale).rounded()), h = max(1, (Double(picture.height) * scale).rounded())
        let size = sideways ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        // Keep an iPhone's wide colours, but not HDR or print colours, which these formats show wrongly.
        var space = sRGB
        if !webSafe, let own = picture.colorSpace, own.model == .rgb, own.supportsOutput {
            space = CGColorSpaceUsesITUR_2100TF(own) || CGColorSpaceUsesExtendedRange(own) ? CGColorSpace(name: CGColorSpace.displayP3)! : own
        }
        let alpha = transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)
        else { throw ConversionError.photoFailed }
        if !transparent {
            context.setFillColor(.white)
            context.fill(CGRect(origin: .zero, size: size))
        }
        context.interpolationQuality = .high
        switch orientation {
        case .up: break
        case .upMirrored: context.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0))
        case .down: context.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h))
        case .downMirrored: context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h))
        case .left: context.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0))
        case .right: context.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w))
        case .leftMirrored: context.concatenate(CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w))
        case .rightMirrored: context.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0))
        }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let image = context.makeImage() else { throw ConversionError.photoFailed }
        return image
    }
}

extension CGImage {
    var hasTransparency: Bool { ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) }
}

extension ConversionError {
    static let photoFailed = ConversionError("the picture couldn't be drawn")
}
