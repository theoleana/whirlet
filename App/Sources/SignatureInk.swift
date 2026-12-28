import AppKit
import ConverterCore
import ImageIO

/// Makes a signature's picture: transparent, trimmed to the ink, and sharp enough for print.
enum SignatureInk {
    static let width: CGFloat = 1200

    struct Stroke: Equatable { var points: [CGPoint] }

    /// `strokes` in the pad's own points, y pointing up. Nil if there is hardly anything.
    static func picture(of strokes: [Stroke], thickness: CGFloat = 2.6) -> Data? {
        let all = strokes.flatMap(\.points)
        guard let first = all.first else { return nil }
        let box = all.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -thickness, dy: -thickness)
        guard max(box.width, box.height) > 20 else { return nil }
        // A very tall one stays below 4000 pixels.
        let scale = min(width / box.width, 4000 / box.height)
        guard let context = context(Int((box.width * scale).rounded(.up)), Int((box.height * scale).rounded(.up))) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        draw(strokes, thickness, in: context)
        return context.makeImage().flatMap(png)
    }

    static func draw(_ strokes: [Stroke], _ thickness: CGFloat, in context: CGContext) {
        context.setStrokeColor(CGColor(srgbRed: 0.05, green: 0.08, blue: 0.3, alpha: 1))
        context.setLineWidth(thickness)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes {
            guard let first = stroke.points.first else { continue }
            context.move(to: first)
            if stroke.points.count == 1 { context.addLine(to: first) }
            // Through the middles of the points, which smooths the corners.
            for (a, b) in zip(stroke.points.dropFirst(), stroke.points.dropFirst(2)) { context.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }
            if stroke.points.count > 1 { context.addLine(to: stroke.points.last!) }
            context.strokePath()
        }
    }

    /// From a photo of dark ink on light paper. Shadows on the paper don't matter: each spot is compared with the paper around it.
    static func picture(fromPhoto file: URL) throws -> Data {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2600]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let context = context(photo.width, photo.height) else { throw ConversionError.signaturePhotoUnreadable }
        let w = photo.width, h = photo.height
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.draw(photo, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data else { throw ConversionError.signaturePhotoUnreadable }
        let row = context.bytesPerRow, pixels = data.bindMemory(to: UInt8.self, capacity: row * h)
        func light(_ x: Int, _ y: Int) -> Int { let p = y * row + x * 4; return (Int(pixels[p]) * 3 + Int(pixels[p + 1]) * 6 + Int(pixels[p + 2])) / 10 }

        // How bright the paper is in each tile: nearly its brightest pixels.
        let tile = max(max(w, h) / 40, 8), across = (w + tile - 1) / tile, down = (h + tile - 1) / tile
        var paper = [Double](repeating: 0, count: across * down)
        for ty in 0..<down {
            for tx in 0..<across {
                var values: [Int] = []
                for y in stride(from: ty * tile, to: min((ty + 1) * tile, h), by: 2) { for x in stride(from: tx * tile, to: min((tx + 1) * tile, w), by: 2) { values.append(light(x, y)) } }
                values.sort()
                paper[ty * across + tx] = Double(values[values.count * 9 / 10])
            }
        }
        func brightness(_ x: Int, _ y: Int) -> Double {
            let fx = min(max((Double(x) + 0.5) / Double(tile) - 0.5, 0), Double(across - 1)), fy = min(max((Double(y) + 0.5) / Double(tile) - 0.5, 0), Double(down - 1))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, across - 1), y1 = min(y0 + 1, down - 1), dx = fx - Double(x0), dy = fy - Double(y0)
            return (paper[y0 * across + x0] * (1 - dx) + paper[y0 * across + x1] * dx) * (1 - dy) + (paper[y1 * across + x0] * (1 - dx) + paper[y1 * across + x1] * dx) * dy
        }
        var ink = 0, columns = [Int](repeating: 0, count: w), rows = [Int](repeating: 0, count: h)
        for y in 0..<h {
            for x in 0..<w {
                let p = y * row + x * 4, background = max(brightness(x, y), 1)
                let alpha = min(max(((background - Double(light(x, y))) / background - 0.18) / 0.3, 0), 1)
                if alpha > 0.5 { ink += 1; columns[x] += 1; rows[y] += 1 }
                // The context wants colours multiplied by alpha.
                for c in 0..<3 { pixels[p + c] = UInt8(Double(pixels[p + c]) * alpha) }
                pixels[p + 3] = UInt8(alpha * 255)
            }
        }
        // Mostly paper, with something on it. Single specks of dust don't widen the picture.
        guard ink > w * h / 5000, ink < w * h / 3, let left = columns.firstIndex(where: { $0 > 2 }), let right = columns.lastIndex(where: { $0 > 2 }),
              let top = rows.firstIndex(where: { $0 > 2 }), let bottom = rows.lastIndex(where: { $0 > 2 }), right - left > 20 || bottom - top > 20 else { throw ConversionError.noSignatureInPhoto }
        let box = CGRect(x: left - 4, y: top - 4, width: right - left + 9, height: bottom - top + 9).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard let cut = context.makeImage()?.cropping(to: box), let result = png(cut) else { throw ConversionError.signaturePhotoUnreadable }
        return result
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: max(width, 1), height: max(height, 1), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func png(_ picture: CGImage) -> Data? { NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) }
}

extension ConversionError {
    static let signaturePhotoUnreadable = ConversionError("That picture can't be read.")
    static let noSignatureInPhoto = ConversionError("I can't find a signature in that photo. Use dark ink on plain white paper, and fill the photo with it.")
}

/// The remembered signature, if the owner asked for that. One file that only this user can read.
/// Tests must pass a folder of their own.
struct SignatureStore {
    let folder: URL

    /// Beside other apps' own files. The development app has another folder.
    static var own: SignatureStore {
        precondition(NSClassFromString("XCTestCase") == nil, "tests must not touch the real signature")
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SignatureStore(folder: support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.personal.file-converter", isDirectory: true))
    }

    private var file: URL { folder.appendingPathComponent("signature.png") }

    var isThere: Bool { FileManager.default.fileExists(atPath: file.path) }
    var picture: Data? { (try? Data(contentsOf: file)).flatMap { NSImage(data: $0) == nil ? nil : $0 } }

    func save(_ picture: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Private from its first moment, and swapped in whole.
        let new = folder.appendingPathComponent(".signature-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: new.path, contents: picture, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(new.path, file.path) == 0 else {
            try? FileManager.default.removeItem(at: new)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func delete() throws { if isThere { try FileManager.default.removeItem(at: file) } }
}
