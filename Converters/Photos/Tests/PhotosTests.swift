import ConverterCore
import ImageIO
import TestKit
import UniformTypeIdentifiers
import XCTest
@testable import PhotosConverter

final class PhotosTests: ConverterTestCase {
    override var converters: [any Converter] { PhotosConverter.converters }

    /// Red on the left half and blue on the right, before any rotation.
    private func halves(_ width: Int, _ height: Int, transparent: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: (transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        if !transparent {
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        }
        return context.makeImage()!
    }

    private func photo(_ name: String, _ type: UTType, _ image: CGImage, quality: Double = 0.95, orientation: Int = 1) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality, kCGImagePropertyOrientation: orientation,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:03:14 15:30:00"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 50.9, kCGImagePropertyGPSLatitudeRef: "N"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private struct Read { let type: String, image: CGImage, properties: [CFString: Any] }

    private func read(_ url: URL) throws -> Read {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return Read(type: try XCTUnwrap(CGImageSourceGetType(source)) as String, image: try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)),
                    properties: CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:])
    }

    /// Red, green, blue, alpha at a point given as fractions from the top left.
    private func colour(_ image: CGImage, _ x: Double, _ y: Double) -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x * Double(image.width), y: -(1 - y) * Double(image.height), width: Double(image.width), height: Double(image.height)))
        return pixel.map(Int.init)
    }

    private func assertColour(_ image: CGImage, _ x: Double, _ y: Double, _ expected: [Int], line: UInt = #line) {
        let actual = colour(image, x, y)
        XCTAssertTrue(zip(actual, expected).allSatisfy { abs($0 - $1) <= 12 }, "\(actual) is not \(expected)", line: line)
    }

    func testHEICToJPGKeepsPictureAndDetails() throws {
        let result = try read(convert(photo("a.heic", .heic, halves(400, 200)), option: "jpg"))
        XCTAssertEqual(result.type, "public.jpeg")
        XCTAssertEqual([result.image.width, result.image.height], [400, 200])
        assertColour(result.image, 0.2, 0.5, [255, 0, 0, 255])
        assertColour(result.image, 0.8, 0.5, [0, 0, 255, 255])
        XCTAssertEqual((result.properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:03:14 15:30:00")
        XCTAssertEqual((result.properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])?[kCGImagePropertyGPSLatitude] as? Double ?? 0, 50.9, accuracy: 0.001)
    }

    func testHEICToPNG() throws {
        let result = try read(convert(photo("a.heic", .heic, halves(400, 200)), option: "png"))
        XCTAssertEqual(result.type, "public.png")
        assertColour(result.image, 0.2, 0.5, [255, 0, 0, 255])
    }

    /// Every way a camera can be held must come out as macOS itself would show it.
    func testAllOrientations() throws {
        for orientation in 1...8 {
            let file = try photo("o\(orientation).heic", .heic, halves(400, 200), orientation: orientation)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let expected = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 400,
            ] as CFDictionary))
            let result = try read(convert(file, option: "jpg"))
            XCTAssertEqual([result.image.width, result.image.height], [expected.width, expected.height], "orientation \(orientation)")
            XCTAssertEqual(result.properties[kCGImagePropertyOrientation] as? Int ?? 1, 1)
            for (x, y) in [(0.2, 0.2), (0.8, 0.2), (0.2, 0.8), (0.8, 0.8)] {
                XCTAssertTrue(zip(colour(result.image, x, y), colour(expected, x, y)).allSatisfy { abs($0 - $1) <= 12 }, "orientation \(orientation) at \(x),\(y)")
            }
        }
    }

    func testTransparencyBecomesWhiteOnlyInJPG() throws {
        let file = try photo("logo.png", .png, halves(200, 200, transparent: true))
        assertColour(try read(convert(file, option: "jpg")).image, 0.8, 0.5, [255, 255, 255, 255])
        // A flat picture is hard to make smaller, so give the shrinking formats something to do.
        for format in [PhotoFormat.webp, .heic] {
            let data = try Photo(file, format: format).encoded(as: format, quality: 0.8, job: Job())
            let result = try read(save(data, "clear.\(format.rawValue)"))
            assertColour(result.image, 0.8, 0.5, [0, 0, 0, 0])
            assertColour(result.image, 0.2, 0.5, [255, 0, 0, 255])
        }
    }

    func testSmallCopies() throws {
        let file = try photo("holiday.jpg", .jpeg, grainyPicture(1500), quality: 1)
        let before = try Data(contentsOf: file).count
        for (option, type) in [("small-jpg", "public.jpeg"), ("small-heic", "public.heic"), ("small-webp", "org.webmproject.webp")] {
            let output = try self.output(file, option: option)
            let result = try read(output.url)
            XCTAssertEqual(result.type, type)
            XCTAssertEqual(result.image.width, 1500)
            XCTAssertLessThan(try Data(contentsOf: output.url).count, before / 2)
            XCTAssertTrue(output.note?.contains("→") ?? false)
            XCTAssertTrue(output.url.lastPathComponent.hasPrefix("holiday compressed."))
            assertColour(result.image, 0.9, 0.5, [230, 128, 100, 255])
            XCTAssertNotNil((result.properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal], option)
        }
    }

    func testHugePhotosAreScaledDown() throws {
        let result = try read(convert(photo("big.jpg", .jpeg, halves(5000, 2500), quality: 1), option: "small-jpg"))
        XCTAssertEqual([result.image.width, result.image.height], [4000, 2000])
    }

    func testNothingIsSavedWhenItCannotShrink() throws {
        let small = try photo("s.jpg", .jpeg, grainyPicture(300), quality: 0.3)
        expectFailure(.photoAlreadySmall, small, option: "small-jpg")
        XCTAssertEqual(try names, ["s.jpg"])
    }

    func testSizeLimit() throws {
        let types: [(String, UTType)] = [("jpg", .jpeg), ("heic", .heic), ("png", .png)]
        for (ext, type) in types {
            let file = try photo("\(ext).\(ext)", type, grainyPicture(1200), quality: 1)
            for limit in [300_000, 40_000] {
                let output = try PhotoSizeLimit(limit: limit).convert(file, job: Job())
                let size = try Data(contentsOf: output.url).count
                XCTAssertLessThanOrEqual(size, limit)
                XCTAssertGreaterThan(size, limit / 2, "\(ext) at \(limit): needlessly small")
                XCTAssertEqual(output.url.pathExtension, ext == "png" ? "jpg" : ext)
                _ = try read(output.url)
            }
            XCTAssertThrowsError(try PhotoSizeLimit(limit: 50_000_000).convert(file, job: Job())) { XCTAssertEqual($0 as? ConversionError, .photoFits) }
            XCTAssertThrowsError(try PhotoSizeLimit(limit: 100).convert(file, job: Job())) { XCTAssertEqual($0 as? ConversionError, .photoLimitTooSmall) }
        }
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.jpg")
        XCTAssertEqual(try convert(photo("a.heic", .heic, halves(40, 20)), option: "jpg").lastPathComponent, "a 2.jpg")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        let whole = try Data(contentsOf: photo("whole.jpg", .jpeg, grainyPicture(300)))
        let cut = try save(whole.prefix(whole.count / 2), "cut.jpg"), junk = try write("not a photo", "junk.heic"), empty = try save(Data(), "empty.heic")
        let before = try names
        for option in ["small-jpg", "small-heic", "small-webp"] {
            expectFailure(.damaged, cut, option: option)
            expectFailure(.damaged, junk, option: option)
            expectFailure(.empty, empty, option: option)
        }
        XCTAssertEqual(try names, before)
    }

    func testStops() throws {
        let job = Job()
        job.cancel()
        let result = run([try photo("a.heic", .heic, halves(40, 20))], option: "jpg", job: job)
        XCTAssertThrowsError(try result[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
    }
}
