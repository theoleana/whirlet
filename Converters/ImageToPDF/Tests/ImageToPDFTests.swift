import CoreGraphics
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import ConverterCore
import TestKit
import XCTest
@testable import ImageToPDFConverter

final class ImageToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { ImageToPDFConverter.converters }

    // MARK: Samples

    private enum Corner: String { case red, green, blue, white, other }

    /// Upright picture: red top-left, green top-right, blue bottom-left, white bottom-right.
    private func picture(width: Int = 120, height: Int = 80) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let w = CGFloat(width) / 2, h = CGFloat(height) / 2
        for (color, x, y) in [((1.0, 0.0, 0.0), 0.0, h), ((0, 1, 0), w, h), ((0, 0, 1), 0, 0), ((1, 1, 1), w, 0)] {
            c.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            c.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        return c.makeImage()!
    }

    @discardableResult
    private func sample(_ name: String, _ type: UTType, orientation: Int = 1, image: CGImage? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image ?? picture(), [
            kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.95,
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    /// Colours at the page's corners, in reading order.
    private func corners(of pdf: URL) throws -> [Corner] {
        let document = try XCTUnwrap(CGPDFDocument(pdf as CFURL))
        let page = try XCTUnwrap(document.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let w = Int(box.width.rounded()), h = Int(box.height.rounded())
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let c = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.drawPDFPage(page)
        return [(w / 4, h / 4), (3 * w / 4, h / 4), (w / 4, 3 * h / 4), (3 * w / 4, 3 * h / 4)].map { x, y in
            let i = (y * w + x) * 4  // Row 0 is the top row.
            guard pixels[i + 3] == 255 else { return .other }
            switch (pixels[i] > 200, pixels[i + 1] > 200, pixels[i + 2] > 200) {
            case (true, false, false): return .red
            case (false, true, false): return .green
            case (false, false, true): return .blue
            case (true, true, true): return .white
            default: return .other
            }
        }
    }

    // MARK: Tests

    func testEachFormatBecomesAValidOnePagePDFAndOriginalIsUntouched() throws {
        for (name, type) in [("a photo.jpg", UTType.jpeg), ("b.JPEG", .jpeg), ("c.png", .png), ("d.heic", .heic),
                             ("e.tiff", .tiff), ("f.gif", .gif), ("g.bmp", .bmp), ("h.avif", UTType("public.avif")!)] {
            let source = try sample(name, type)
            let before = try Data(contentsOf: source)
            let datesBefore = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date
            let pdf = try convert(source)

            XCTAssertEqual(pdf.lastPathComponent, source.deletingPathExtension().lastPathComponent + ".pdf")
            XCTAssertEqual(pdf.deletingLastPathComponent().path, folder.path)
            XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 1, name)
            XCTAssertEqual(try corners(of: pdf), [.red, .green, .blue, .white], name)
            XCTAssertEqual(try Data(contentsOf: source), before, name)
            let datesAfter = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date
            XCTAssertEqual(datesBefore, datesAfter)
        }
    }

    func testAllEightOrientations() throws {
        // Expected corners when the stored picture (R G / B W) is shown as the EXIF tag asks.
        let expected: [[Corner]] = [
            [.red, .green, .blue, .white], [.green, .red, .white, .blue],
            [.white, .blue, .green, .red], [.blue, .white, .red, .green],
            [.red, .blue, .green, .white], [.blue, .red, .white, .green],
            [.white, .green, .blue, .red], [.green, .white, .red, .blue],
        ]
        for (index, corners) in expected.enumerated() {
            let source = try sample("o\(index + 1).jpg", .jpeg, orientation: index + 1)
            let pdf = try convert(source)
            XCTAssertEqual(try self.corners(of: pdf), corners, "orientation \(index + 1)")
            let box = try XCTUnwrap(CGPDFDocument(pdf as CFURL)?.page(at: 1)).getBoxRect(.mediaBox)
            XCTAssertEqual(box.width > box.height, index < 4, "orientation \(index + 1)")
        }
    }

    func testPageSize() throws {
        let sizes: [(String, CGSize)] = [("a4", CGSize(width: 595.28, height: 841.89)), ("letter", CGSize(width: 612, height: 792))]
        for (choice, paper) in sizes {
            for orientation in 1...8 {
                let wide = orientation < 5  // The picture is 120 x 80, and four of these turn it upright.
                let result = try output(sample("p\(orientation).jpg", .jpeg, orientation: orientation), option: "pdf", settings: ["image-to-pdf/paper": choice]).url
                let page = try XCTUnwrap(PDFDocument(url: result)?.page(at: 0)), box = page.bounds(for: .mediaBox).size
                XCTAssertEqual(box.width, wide ? paper.height : paper.width, accuracy: 0.1); XCTAssertEqual(box.height, wide ? paper.width : paper.height, accuracy: 0.1)
                // As large as fits, in the middle: the long sides touch the edges, or the short ones.
                let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(page.thumbnail(of: box, for: .mediaBox).tiffRepresentation)))
                func colour(_ x: Double, _ y: Double) -> [Int] {
                    let found = rep.colorAt(x: Int(x * Double(rep.pixelsWide)), y: Int(y * Double(rep.pixelsHigh)))?.usingColorSpace(.sRGB)
                    return [found?.redComponent, found?.greenComponent, found?.blueComponent].map { Int((($0 ?? 0.5) * 1).rounded()) }
                }
                let usual = try XCTUnwrap(PDFDocument(url: convert(sample("p\(orientation).jpg", .jpeg, orientation: orientation)))?.page(at: 0)), size = usual.bounds(for: .mediaBox).size
                let before = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(usual.thumbnail(of: CGSize(width: size.width * 4, height: size.height * 4), for: .mediaBox).tiffRepresentation)))
                for (x, y) in [(0.3, 0.3), (0.7, 0.3), (0.3, 0.7), (0.7, 0.7)] {
                    let old = before.colorAt(x: Int(x * Double(before.pixelsWide)), y: Int(y * Double(before.pixelsHigh)))?.usingColorSpace(.sRGB)
                    XCTAssertEqual(colour(x, y), [old?.redComponent, old?.greenComponent, old?.blueComponent].map { Int(($0 ?? 0.5).rounded()) }, "\(choice) \(orientation) \(x) \(y)")
                }
            }
        }
    }

    func testRotatedHEIC() throws {
        let pdf = try convert(sample("r.heic", .heic, orientation: 6))
        XCTAssertEqual(try corners(of: pdf), [.blue, .red, .white, .green])
    }

    func testFullResolutionIsKeptInTheFile() throws {
        for (name, type) in [("big.jpg", UTType.jpeg), ("big.png", .png), ("big.heic", .heic)] {
            let pdf = try convert(sample(name, type, orientation: 6, image: picture(width: 2400, height: 1600)))
            let page = try XCTUnwrap(CGPDFDocument(pdf as CFURL)?.page(at: 1))
            var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
            XCTAssertTrue(CGPDFDictionaryGetDictionary(page.dictionary!, "Resources", &resources))
            XCTAssertTrue(CGPDFDictionaryGetDictionary(resources!, "XObject", &objects))
            var widths: [Int] = []
            CGPDFDictionaryApplyBlock(objects!, { _, object, _ in
                var stream: CGPDFStreamRef?, width: CGPDFInteger = 0
                if CGPDFObjectGetValue(object, .stream, &stream),
                   CGPDFDictionaryGetInteger(CGPDFStreamGetDictionary(stream!)!, "Width", &width) {
                    widths.append(width)
                }
                return true
            }, nil)
            XCTAssertEqual(widths, [2400], name)
            XCTAssertEqual(page.getBoxRect(.mediaBox).height, 842, accuracy: 0.5)
        }
    }

    func testNameCollisionsNeverOverwrite() throws {
        let existing = folder.appendingPathComponent("photo.pdf")
        try Data("precious".utf8).write(to: existing)
        let jpg = try sample("photo.jpg", .jpeg), png = try sample("photo.png", .png)

        let results = run([jpg, png, jpg])
        let saved = results.compactMap { try? $0.outcome.get().url.lastPathComponent }
        XCTAssertEqual(saved, ["photo 2.pdf", "photo 3.pdf", "photo 4.pdf"])
        XCTAssertEqual(try Data(contentsOf: existing), Data("precious".utf8))
    }

    func testBadFilesFailCleanlyWithoutStoppingTheRest() throws {
        let garbage = folder.appendingPathComponent("garbage.jpg")
        try Data("not an image".utf8).write(to: garbage)
        let empty = folder.appendingPathComponent("empty.png")
        try Data().write(to: empty)
        let text = folder.appendingPathComponent("archive.zip")
        try Data("hello".utf8).write(to: text)
        let disguised = folder.appendingPathComponent("really-a-pdf.jpg")
        try makePDF(pages: ["x"]).write(to: disguised)
        let subfolder = folder.appendingPathComponent("folder.jpg")
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let missing = folder.appendingPathComponent("missing.jpg")
        let good = try sample("good.png", .png)

        expectFailure(.damaged, garbage)
        expectFailure(.damaged, empty)
        expectFailure(.unsupported, text)
        expectFailure(.unsupported, disguised)
        expectFailure(.isFolder, subfolder)
        expectFailure(.missing, missing)

        let results = run([garbage, text, good])
        let feedback = Feedback(.pdf, files: 3, results: results)
        XCTAssertEqual(feedback.title, "Converted 1 of 3 files")
        XCTAssertEqual(feedback.details, [
            "garbage.jpg: the file is damaged or incomplete", "archive.zip: this type of file isn't supported",
        ])
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, ["good.pdf"])
    }

    func testTruncatedImagesAreRejected() throws {
        // Noise, so that the picture data is large and really gets cut.
        var pixels = [UInt8]((0..<(400 * 400 * 4)).map { _ in UInt8.random(in: 0...255) })
        let noise = CGContext(data: &pixels, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 1600,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        for (name, type) in [("t.jpg", UTType.jpeg), ("t.png", .png), ("t.heic", .heic),
                             ("t.gif", .gif), ("t.bmp", .bmp), ("t.tiff", .tiff), ("t.avif", UTType("public.avif")!)] {
            let url = try sample(name, type, image: noise)
            let whole = try Data(contentsOf: url)
            for fraction in [0.1, 0.5, 0.95] {
                try whole.prefix(Int(Double(whole.count) * fraction)).write(to: url)
                expectFailure(.damaged, url)
            }
        }
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, [])
    }

    func testReadOnlyFolderReportsAFailure() throws {
        let source = try sample("a.png", .png)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        expectFailure(.cannotWrite("Permission denied"), source)
    }

    func testWebP() throws {
        // A 1×1 red lossless WebP; macOS can read this format but not write it.
        let bytes = try XCTUnwrap(Data(base64Encoded: "UklGRhwAAABXRUJQVlA4TA8AAAAvAAAAAAcQ/Y/+ByKi/wEA"))
        let good = folder.appendingPathComponent("w.webp")
        try bytes.write(to: good)
        XCTAssertEqual(PDFDocument(url: try convert(good))?.pageCount, 1)
        let cut = folder.appendingPathComponent("cut.webp")
        try bytes.prefix(28).write(to: cut)
        expectFailure(.damaged, cut)
    }

    func testEveryPageOfATIFFIsKeptButOnlyTheFirstFrameOfAGIF() throws {
        for (name, type, pages) in [("scan.tiff", UTType.tiff, 3), ("moving.gif", .gif, 1)] {
            let url = folder.appendingPathComponent(name)
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 3, nil))
            for _ in 0..<3 { CGImageDestinationAddImage(destination, picture(), nil) }
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            XCTAssertEqual(PDFDocument(url: try convert(url))?.pageCount, pages, name)
        }
    }

    func testHEICPhotosDoNotBalloon() throws {
        // Smooth picture with a little grain, like a photo.
        let side = 1500
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side { for x in 0..<side {
            let i = (y * side + x) * 4, grain = Int.random(in: -6...6)
            pixels[i] = UInt8(clamping: x * 255 / side + grain)
            pixels[i + 1] = UInt8(clamping: y * 255 / side + grain)
            pixels[i + 2] = UInt8(clamping: 128 + grain)
        } }
        let photo = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                              space: CGColorSpace(name: CGColorSpace.displayP3)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        let pdf = try Data(contentsOf: convert(sample("photo.heic", .heic, image: photo)))
        XCTAssertLessThan(pdf.count, side * side * 3 / 3, "should be far below the raw size")
        XCTAssertNotNil(pdf.range(of: Data("DCTDecode".utf8)), "should hold a JPEG")
    }
}
