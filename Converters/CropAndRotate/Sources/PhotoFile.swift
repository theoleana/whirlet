import ConverterCore
import CoreGraphics
import Foundation
import ImageIO
import ImagePDF
import UniformTypeIdentifiers

/// A photo on disk, checked but not decoded yet. Date, camera and place are kept for the copy.
struct PhotoFile: @unchecked Sendable {
    enum Format: String {
        case jpg, png, heic, webp
        /// Nil where macOS can read the format but not write it.
        var type: UTType? { [.jpg: .jpeg, .png: .png, .heic: .heic][self] }
    }

    static let cwebp = Tool.bundled(folder: "CropAndRotate", name: "cwebp", path: "libwebp-1.6.0-mac-arm64/bin/cwebp")

    /// As people see it.
    let size: CGSize
    /// The same as before if macOS or cwebp can write it.
    let format: Format
    private let source: CGImageSource
    private let index: Int
    private let orientation: CGImagePropertyOrientation
    private let details: [CFString: Any]

    init(_ file: URL) throws {
        guard let bytes = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw ConversionError.damaged }
        guard !bytes.isEmpty else { throw ConversionError.empty }
        guard ImagePDF.isImage(file), let source = CGImageSourceCreateWithURL(file as CFURL, nil), ImagePDF.isComplete(bytes, source: source) else { throw ConversionError.damaged }
        self.source = source
        index = CGImageSourceGetPrimaryImageIndex(source)
        guard let found = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any], let width = found[kCGImagePropertyPixelWidth] as? Double,
              let height = found[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { throw ConversionError.damaged }
        orientation = (found[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
        size = orientation.isSideways ? CGSize(width: height, height: width) : CGSize(width: width, height: height)

        let same: [String: Format] = ["jpg": .jpg, "jpeg": .jpg, "jpe": .jpg, "png": .png, "heic": .heic, "heif": .heic, "webp": .webp]
        format = same[file.pathExtension.lowercased()] ?? (found[kCGImagePropertyHasAlpha] as? Bool == true ? .png : .jpg)

        var kept: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary,
                    kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { kept[key] = found[key] }
        // The copy is upright and has another size, so what the original says about these would be wrong.
        for (part, keys) in [(kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFOrientation]), (kCGImagePropertyExifDictionary, [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifSubjectArea])] {
            guard var values = kept[part] as? [CFString: Any] else { continue }
            keys.forEach { values[$0] = nil }
            kept[part] = values
        }
        details = kept
    }

    /// Upright and at most `side` pixels long, for the window.
    func preview(_ side: Int) throws -> CGImage {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { throw ConversionError.damaged }
        return image
    }

    /// Everything happens in one step, so the picture is redrawn only once, and not at all unless it is straightened.
    func cropped(_ crop: PictureCrop) throws -> CGImage {
        guard let picture = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw ConversionError.damaged }
        let turned = crop.turned(size), (width, height) = crop.pixels(of: size), exact = crop.frame(in: size), isLevel = crop.angle == 0
        // Whole pixels, so that a level picture stays sharp.
        let corner = isLevel ? CGPoint(x: min(exact.minX.rounded(), turned.width - Double(width)), y: min(exact.minY.rounded(), turned.height - Double(height))) : exact.origin

        let isTransparent = format != .jpg && picture.hasTransparency
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space(for: picture),
                                      bitmapInfo: (isTransparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { throw ConversionError.photoFailed }
        if !isTransparent {
            context.setFillColor(.white)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.interpolationQuality = isLevel ? .none : .high
        // From here on, points are counted from the top left. The last step below is the first that a pixel of the file goes through.
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: Double(height)))
        context.translateBy(x: -corner.x, y: -corner.y)
        if !isLevel {
            let middle = CGPoint(x: turned.width / 2, y: turned.height / 2), more = 1 + 2 / min(turned.width, turned.height)
            context.translateBy(x: middle.x, y: middle.y)
            context.rotate(by: crop.angle * .pi / 180)
            context.scaleBy(x: more, y: more)  // A pixel wider all around, so that no pale edge shows in a corner.
            context.translateBy(x: -middle.x, y: -middle.y)
        }
        context.concatenate(Self.turning(crop.turn, size))
        let w = Double(picture.width), h = Double(picture.height)
        context.concatenate(orientation.upright(w, h))
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let image = context.makeImage() else { throw ConversionError.photoFailed }
        return image
    }

    /// Keeps an iPhone's wide colours, but not HDR or print colours, which these formats show wrongly. Many programs ignore a WebP's colours.
    private func space(for picture: CGImage) -> CGColorSpace {
        guard format != .webp, let own = picture.colorSpace, own.model == .rgb, own.supportsOutput else { return CGColorSpace(name: CGColorSpace.sRGB)! }
        return CGColorSpaceUsesITUR_2100TF(own) || CGColorSpaceUsesExtendedRange(own) ? CGColorSpace(name: CGColorSpace.displayP3)! : own
    }

    /// From the upright picture to the turned one, counted from the top left.
    private static func turning(_ turn: Int, _ size: CGSize) -> CGAffineTransform {
        switch turn {
        case 90: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
        case 180: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: size.width, ty: size.height)
        case 270: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: size.width)
        default: return .identity
        }
    }

    func encoded(_ image: CGImage, job: Job) throws -> Data {
        guard let type = format.type else {  // macOS reads WebP but doesn't write it, so Google's own encoder does.
            return try job.withTemporaryFolder { folder in
                let input = folder.appendingPathComponent("in.png"), result = folder.appendingPathComponent("out.webp")
                try write(image, as: .png).write(to: input)
                let run = try job.run(Self.cwebp.locate(), ["-quiet", "-mt", "-metadata", "all", "-q", "92", input.path, "-o", result.path], timeout: 180)
                guard run.status == 0, let data = try? Data(contentsOf: result), !data.isEmpty else { throw ConversionError.photoFailed }
                return data
            }
        }
        return try write(image, as: type)
    }

    private func write(_ image: CGImage, as type: UTType) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw ConversionError.photoFailed }
        CGImageDestinationAddImage(destination, image, details.merging([kCGImageDestinationLossyCompressionQuality: 0.92]) { $1 } as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.photoFailed }
        return data as Data
    }
}

extension CGImagePropertyOrientation {
    var isSideways: Bool { [.left, .right, .leftMirrored, .rightMirrored].contains(self) }

    /// From the pixels as they are in the file, `w` by `h`, to the picture as people see it. Both counted from the top left.
    fileprivate func upright(_ w: Double, _ h: Double) -> CGAffineTransform {
        switch self {
        case .up: return .identity
        case .upMirrored: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case .down: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .downMirrored: return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case .leftMirrored: return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .right: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        case .rightMirrored: return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)
        case .left: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        }
    }
}

private extension CGImage {
    var hasTransparency: Bool { ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) }
}

extension ConversionError {
    static let photoFailed = ConversionError("the picture couldn't be drawn")
}
