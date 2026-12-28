import CoreGraphics
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import ConverterCore

final class ImageToPDFTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileConverterTests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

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

    private func expectFailure(_ expected: ConversionError, _ url: URL, line: UInt = #line) {
        XCTAssertThrowsError(try ImageToPDF.convert(url), line: line) {
            XCTAssertEqual($0 as? ConversionError, expected, line: line)
        }
    }

    private var names: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    }

    // MARK: Tests

    func testEachFormatBecomesAValidOnePagePDFAndOriginalIsUntouched() throws {
        for (name, type) in [("a photo.jpg", UTType.jpeg), ("b.JPEG", .jpeg), ("c.png", .png), ("d.heic", .heic)] {
            let source = try sample(name, type)
            let before = try Data(contentsOf: source)
            let datesBefore = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date
            let pdf = try ImageToPDF.convert(source)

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
            let pdf = try ImageToPDF.convert(source)
            XCTAssertEqual(try self.corners(of: pdf), corners, "orientation \(index + 1)")
            let box = try XCTUnwrap(CGPDFDocument(pdf as CFURL)?.page(at: 1)).getBoxRect(.mediaBox)
            XCTAssertEqual(box.width > box.height, index < 4, "orientation \(index + 1)")
        }
    }

    func testRotatedHEIC() throws {
        let pdf = try ImageToPDF.convert(sample("r.heic", .heic, orientation: 6))
        XCTAssertEqual(try corners(of: pdf), [.blue, .red, .white, .green])
    }

    func testFullResolutionIsKeptInTheFile() throws {
        for (name, type) in [("big.jpg", UTType.jpeg), ("big.png", .png), ("big.heic", .heic)] {
            let pdf = try ImageToPDF.convert(sample(name, type, orientation: 6, image: picture(width: 2400, height: 1600)))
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

        let results = Batch.run([jpg, png, jpg], using: ImageToPDF.convert)
        let saved = results.compactMap { try? $0.outcome.get().lastPathComponent }
        XCTAssertEqual(saved, ["photo 2.pdf", "photo 3.pdf", "photo 4.pdf"])
        XCTAssertEqual(try Data(contentsOf: existing), Data("precious".utf8))
    }

    func testBadFilesFailCleanlyWithoutStoppingTheRest() throws {
        let garbage = folder.appendingPathComponent("garbage.jpg")
        try Data("not an image".utf8).write(to: garbage)
        let empty = folder.appendingPathComponent("empty.png")
        try Data().write(to: empty)
        let text = folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: text)
        let disguised = try sample("really-a-gif.jpg", .gif)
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

        let results = Batch.run([garbage, text, good], using: ImageToPDF.convert)
        let feedback = Feedback(results: results, format: "PDF")
        XCTAssertEqual(feedback.title, "Saved 1 of 3 files")
        XCTAssertEqual(feedback.details, [
            "garbage.jpg: the image is damaged or incomplete", "notes.txt: not a JPG, PNG or HEIC image",
        ])
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, ["good.pdf"])
    }

    func testTruncatedImagesAreRejected() throws {
        // Noise, so that the picture data is large and really gets cut.
        var pixels = [UInt8]((0..<(400 * 400 * 4)).map { _ in UInt8.random(in: 0...255) })
        let noise = CGContext(data: &pixels, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 1600,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        for (name, type) in [("t.jpg", UTType.jpeg), ("t.png", .png), ("t.heic", .heic)] {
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
}
