import ConverterCore
import CoreGraphics
import Foundation
import ImagePDF
import ImageIO

extension PhotoFormat {
    /// What a changed copy of this photo is saved as, with the photo: the same type if macOS or cwebp can write it.
    static func reading(_ file: URL) throws -> (photo: Photo, format: PhotoFormat) {
        let same: [String: PhotoFormat] = ["jpg": .jpg, "jpeg": .jpg, "jpe": .jpg, "png": .png, "heic": .heic, "heif": .heic, "webp": .webp]
        if let format = same[file.pathExtension.lowercased()] { return (try Photo(file, format: format), format) }
        let photo = try Photo(file, format: .png)
        return (photo, photo.image.hasTransparency ? .png : .jpg)
    }
}

/// An empty picture to draw others on. It starts see-through or white.
struct Canvas {
    private let context: CGContext
    let width: Int, height: Int

    init(width: Int, height: Int, space: CGColorSpace?, transparent: Bool) throws {
        let alpha: CGImageAlphaInfo = transparent ? .premultipliedLast : .noneSkipLast
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue) else { throw ConversionError.photoFailed }
        if !transparent {
            context.setFillColor(.white)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.interpolationQuality = .high
        self.context = context
        self.width = width
        self.height = height
    }

    /// Draws a picture in the middle of a box, whose place is counted from the top left. `filling` cuts off
    /// what sticks out; otherwise all of the picture is there, with room beside it.
    func draw(_ image: CGImage, in box: CGRect, filling: Bool) {
        let across = box.width / Double(image.width), down = box.height / Double(image.height)
        let scale = filling ? max(across, down) : min(across, down)
        // A side that fits exactly must not leave a pale line from rounding.
        let w = abs(across - scale) < 1e-9 ? box.width : Double(image.width) * scale, h = abs(down - scale) < 1e-9 ? box.height : Double(image.height) * scale
        let place = CGRect(x: box.midX - w / 2, y: Double(height) - box.midY - h / 2, width: w, height: h)
        context.saveGState()
        context.clip(to: CGRect(x: box.minX, y: Double(height) - box.maxY, width: box.width, height: box.height))
        context.draw(image, in: place)
        context.restoreGState()
    }

    func image() throws -> CGImage {
        guard let image = context.makeImage() else { throw ConversionError.photoFailed }
        return image
    }
}
