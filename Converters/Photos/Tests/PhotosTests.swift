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

    private func assertColour(_ image: CGImage, _ x: Double, _ y: Double, _ expected: [Int], within: Int = 12, line: UInt = #line) {
        let actual = colour(image, x, y)
        XCTAssertTrue(zip(actual, expected).allSatisfy { abs($0 - $1) <= within }, "\(actual) is not \(expected)", line: line)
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

    func testQualitySetting() throws {
        let file = try photo("a.heic", .heic, grainyPicture(800), quality: 1)
        func size(_ settings: [String: String]) throws -> Int { try Data(contentsOf: output(file, option: "jpg", settings: settings).url).count }
        let usual = try size([:])
        XCTAssertEqual(try size(["photo-to-jpg/quality": "high"]), usual)
        XCTAssertLessThan(Double(try size(["photo-to-jpg/quality": "smaller"])), Double(usual) * 0.8)
        XCTAssertGreaterThan(Double(try size(["photo-to-jpg/quality": "best"])), Double(usual) * 1.2)
    }

    func testSizeSettingOfSmallCopies() throws {
        let file = try photo("big.jpg", .jpeg, halves(5000, 2500), quality: 1)
        for type in ["jpg", "heic", "webp"] {
            for (choice, width) in [("smaller", 2000), ("standard", 4000), ("full", 5000)] {
                XCTAssertEqual(try read(output(file, option: "small-\(type)", settings: ["small-\(type)/size": choice]).url).image.width, width, "\(type) \(choice)")
            }
        }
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
                let output = try output(file, option: "size-limit", sizeLimit: limit)
                let size = try Data(contentsOf: output.url).count
                XCTAssertLessThanOrEqual(size, limit)
                XCTAssertGreaterThan(size, limit / 2, "\(ext) at \(limit): needlessly small")
                XCTAssertEqual(output.url.pathExtension, ext == "png" ? "jpg" : ext)
                _ = try read(output.url)
            }
            expectFailure(.photoFits, file, option: "size-limit", sizeLimit: 50_000_000)
            expectFailure(.photoLimitTooSmall, file, option: "size-limit", sizeLimit: 100)
            XCTAssertNotNil(try question([file], option: "size-limit")?.size)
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
        for option in ["small-jpg", "small-heic", "small-webp", "cut-out", "no-location", "text", "app-icon"] {
            expectFailure(.damaged, cut, option: option)
            expectFailure(.damaged, junk, option: option)
            expectFailure(.empty, empty, option: option)
        }
        XCTAssertEqual(try names, before)
    }

    /// A shaded ball on a plain floor: something with a clear subject.
    private func ball() -> CGImage {
        let context = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.8, green: 0.85, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        let colours = [CGColor(srgbRed: 1, green: 0.6, blue: 0.5, alpha: 1), CGColor(srgbRed: 0.6, green: 0, blue: 0, alpha: 1)] as CFArray
        context.addEllipse(in: CGRect(x: 250, y: 150, width: 300, height: 300))
        context.clip()
        context.drawRadialGradient(CGGradient(colorsSpace: nil, colors: colours, locations: [0, 1])!, startCenter: CGPoint(x: 360, y: 360), startRadius: 0,
                                   endCenter: CGPoint(x: 400, y: 300), endRadius: 160, options: .drawsAfterEndLocation)
        return context.makeImage()!
    }

    func testCutOut() throws {
        let result = try convert(photo("ball.heic", .heic, ball()), option: "cut-out")
        XCTAssertEqual(result.lastPathComponent, "ball cut out.png")
        let image = try read(result).image
        XCTAssertEqual([image.width, image.height], [800, 600])
        assertColour(image, 0.05, 0.05, [0, 0, 0, 0])
        assertColour(image, 0.95, 0.9, [0, 0, 0, 0])
        XCTAssertGreaterThan(colour(image, 0.5, 0.5)[3], 240)
        XCTAssertGreaterThan(colour(image, 0.5, 0.5)[0], 120)
        let plain = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        plain.setFillColor(CGColor(srgbRed: 0.5, green: 0.6, blue: 0.7, alpha: 1))
        plain.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        expectFailure(.noSubject, try photo("wall.png", .png, plain.makeImage()!), option: "cut-out")
    }

    func testCutOutSettings() throws {
        let file = try photo("ball.heic", .heic, ball())
        func cut(_ background: String, _ edges: String) throws -> CGImage { try read(output(file, option: "cut-out", settings: ["cut-out/background": background, "cut-out/edges": edges]).url).image }
        let white = try cut("white", "whole")
        XCTAssertEqual([white.width, white.height], [800, 600])
        assertColour(white, 0.05, 0.05, [255, 255, 255, 255])
        XCTAssertLessThan(colour(white, 0.5, 0.5)[2], 200, "the ball is still there")
        let trimmed = try cut("clear", "trimmed"), box = try XCTUnwrap(CutOut.subject(in: cut("clear", "whole")))
        XCTAssertEqual([trimmed.width, trimmed.height], [Int(box.width), Int(box.height)])
        XCTAssertLessThan(trimmed.width, 700); XCTAssertGreaterThan(trimmed.width, 100)
        assertColour(trimmed, 0.01, 0.01, [0, 0, 0, 0])
        for (x, y) in [(0.5, 0.03), (0.5, 0.97), (0.03, 0.5), (0.97, 0.5)] { XCTAssertGreaterThan(colour(trimmed, x, y)[3], 100, "the ball touches every edge") }
        let both = try cut("white", "trimmed")
        XCTAssertEqual(both.width, trimmed.width)
        assertColour(both, 0.01, 0.01, [255, 255, 255, 255])
    }

    func testJoinGaps() throws {
        let files = [try photo("a.png", .png, plain(200, 100, 1, 0, 0)), try photo("b.png", .png, plain(200, 100, 0, 0, 1))]
        func joined(_ layout: String, _ gap: String) throws -> CGImage {
            let job = Job(choice: layout)
            job.settings = ["join-photos/gap": gap]
            return try read(XCTUnwrap(run(files, option: "join-photos", job: job).first).outcome.get().url).image
        }
        let long = try joined("long", "wide"), wide = try joined("wide", "small"), grid = try joined("grid", "wide")
        XCTAssertEqual([long.width, long.height], [200, 216])
        assertColour(long, 0.5, 0.5, [255, 255, 255, 255])
        assertColour(long, 0.5, 0.2, [255, 0, 0, 255]); assertColour(long, 0.5, 0.8, [0, 0, 255, 255])
        XCTAssertEqual([wide.width, wide.height], [403, 100])
        XCTAssertEqual([grid.width, grid.height], [416, 100])
        for layout in [JoinPhotos.Layout.long, .wide, .grid] {
            let plan = JoinPhotos.plan(Array(repeating: CGSize(width: 4032, height: 3024), count: 100), layout, gap: 0.08)
            XCTAssertLessThanOrEqual(max(plan.size.width, plan.size.height), 30_200)
            XCTAssertTrue(plan.boxes.allSatisfy { CGRect(origin: .zero, size: plan.size).contains($0) })
        }
    }

    func testNoLocationChangesNothingElse() throws {
        for (ext, type) in [("jpg", UTType.jpeg), ("heic", .heic), ("png", .png), ("tiff", .tiff)] {
            let file = try photo("trip.\(ext)", type, grainyPicture(200), orientation: 6)
            let before = try read(file)
            XCTAssertNotNil(before.properties[kCGImagePropertyGPSDictionary], ext)
            let result = try convert(file, option: "no-location"), after = try read(result)
            XCTAssertEqual(result.lastPathComponent, "trip no location.\(ext)")
            XCTAssertEqual(after.type, before.type)
            XCTAssertNil(after.properties[kCGImagePropertyGPSDictionary], ext)
            XCTAssertEqual((after.properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:03:14 15:30:00", ext)
            XCTAssertEqual(after.properties[kCGImagePropertyOrientation] as? Int, 6, ext)
            XCTAssertEqual(after.image.dataProvider?.data as Data?, before.image.dataProvider?.data as Data?, "\(ext): the picture changed")
            expectFailure(.noLocation, result, option: "no-location")
        }
        let webp = try convert(photo("web.jpg", .jpeg, grainyPicture(600), quality: 1), option: "small-webp")
        XCTAssertNotNil(try read(webp).properties[kCGImagePropertyGPSDictionary])
        XCTAssertNil(try read(convert(webp, option: "no-location")).properties[kCGImagePropertyGPSDictionary])
    }

    /// Editors such as Lightroom also write the place in words.
    func testPlaceNamesGoToo() throws {
        for (ext, type) in [("jpg", UTType.jpeg), ("heic", .heic), ("png", .png), ("tiff", .tiff)] {
            let url = folder.appendingPathComponent("named.\(ext)")
            let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, halves(200, 100), [kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCCity: "Rotterdam", kCGImagePropertyIPTCSubLocation: "Oldport", kCGImagePropertyIPTCCountryPrimaryLocationName: "Netherlands",
                kCGImagePropertyIPTCHeadline: "Graduation"]] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let data = try Data(contentsOf: convert(url, option: "no-location"))
            for word in ["Rotterdam", "Oldport", "Netherlands"] {
                XCTAssertNil(data.range(of: Data(word.utf8)), "\(word) is still in the \(ext)")
            }
            XCTAssertNotNil(data.range(of: Data("Graduation".utf8)), ext)
        }
    }

    func testTextFromScreenshot() throws {
        let context = CGContext(data: nil, width: 1000, height: 500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1000, height: 500))
        for (y, text) in [(420, "Coursework deadline"), (370, "Submit before 4 pm on Friday"), (180, "Room 42 is booked")] {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 36, nil)]))
            context.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(line, context)
        }
        let result = try convert(photo("screen.png", .png, context.makeImage()!), option: "text")
        XCTAssertEqual(result.lastPathComponent, "screen.txt")
        XCTAssertEqual(try String(contentsOf: result, encoding: .utf8), "Coursework deadline\nSubmit before 4 pm on Friday\n\nRoom 42 is booked\n")
        expectFailure(.noText, try photo("blank.png", .png, halves(300, 200)), option: "text")
    }

    // MARK: Resize

    func testResize() throws {
        let file = try photo("wide.heic", .heic, halves(800, 400))
        let cropped = try output(file, option: "resize", pictureSize: PictureSize(width: 200, height: 300))
        XCTAssertEqual(cropped.url.lastPathComponent, "wide 200x300.heic")
        XCTAssertEqual(cropped.note, "800 × 400 → 200 × 300")
        let filled = try read(cropped.url)
        XCTAssertEqual([filled.image.width, filled.image.height], [200, 300])
        assertColour(filled.image, 0.1, 0.02, [255, 0, 0, 255])
        assertColour(filled.image, 0.9, 0.98, [0, 0, 255, 255])
        XCTAssertNotNil((filled.properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])

        let bordered = try read(convert(file, option: "resize", pictureSize: PictureSize(width: 200, height: 300, fit: .border))).image
        XCTAssertEqual([bordered.width, bordered.height], [200, 300])
        assertColour(bordered, 0.5, 0.05, [255, 255, 255, 255])
        assertColour(bordered, 0.1, 0.5, [255, 0, 0, 255])

        for (size, expected) in [(PictureSize(width: 200), [200, 100]), (PictureSize(height: 600), [1200, 600])] {
            let image = try read(convert(file, option: "resize", pictureSize: size)).image
            XCTAssertEqual([image.width, image.height], expected)
        }
        expectFailure(.photoHasThatSize, file, option: "resize", pictureSize: PictureSize(width: 800))
        expectFailure(.photoTooBig, file, option: "resize", pictureSize: PictureSize(width: 20000))
    }

    func testResizeKeepsTypeAndTransparency() throws {
        for (name, type, ext) in [("a.jpg", UTType.jpeg, "jpg"), ("b.png", .png, "png"), ("c.tiff", .tiff, "jpg"), ("d.bmp", .bmp, "jpg")] {
            let result = try convert(photo(name, type, halves(100, 100)), option: "resize", pictureSize: PictureSize(width: 50))
            XCTAssertEqual(result.pathExtension, ext)
            XCTAssertEqual(try read(result).image.width, 50)
        }
        let logo = try photo("logo.png", .png, halves(200, 200, transparent: true))
        let result = try read(convert(logo, option: "resize", pictureSize: PictureSize(width: 400, height: 200, fit: .border))).image
        assertColour(result, 0.02, 0.5, [0, 0, 0, 0])
        assertColour(result, 0.35, 0.5, [255, 0, 0, 255])
    }

    func testResizeQuestion() throws {
        let file = try photo("a.jpg", .jpeg, halves(400, 200), orientation: 6)
        let asked = try XCTUnwrap(try question([file], option: "resize")?.picture)
        XCTAssertEqual(asked.original?.width, 200, "shown upright")
        XCTAssertTrue(asked.presets.contains(SizePreset(title: "Instagram portrait", width: 1080, height: 1350)))
        XCTAssertNil(asked.check(PictureSize(width: 1080, height: 1350)))
        XCTAssertNotNil(asked.check(PictureSize(width: 20000, height: 20000)))
    }

    // MARK: Enlarge

    func testEnlarge() throws {
        // The model shifts strong colours a little.
        let file = try photo("small.jpg", .jpeg, halves(120, 80))
        for (times, side) in [("2", 240), ("4", 480)] {
            let result = try output(file, option: "enlarge", choice: times)
            XCTAssertEqual(result.url.lastPathComponent, "small \(times)x.jpg")
            let image = try read(result.url).image
            XCTAssertEqual([image.width, image.height], [side, side * 2 / 3])
            assertColour(image, 0.2, 0.5, [255, 0, 0, 255], within: 30)
            assertColour(image, 0.8, 0.5, [0, 0, 255, 255], within: 30)
        }
        XCTAssertFalse(progress.isEmpty)
        let logo = try read(convert(photo("logo.png", .png, halves(100, 100, transparent: true)), option: "enlarge", choice: "2")).image
        assertColour(logo, 0.8, 0.5, [0, 0, 0, 0])
        assertColour(logo, 0.2, 0.5, [255, 0, 0, 255], within: 30)
    }

    func testEnlargeRefusesHugePhotos() throws {
        expectFailure(.tooLargeFor4x, try photo("a.jpg", .jpeg, halves(3000, 2000)), option: "enlarge", choice: "4")
        expectFailure(.largeAlready, try photo("b.jpg", .jpeg, halves(5000, 3000)), option: "enlarge", choice: "2")
    }

    // MARK: Join

    private func plain(_ width: Int, _ height: Int, _ red: Double, _ green: Double, _ blue: Double) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func joined(_ files: [URL], _ layout: String) throws -> URL { try XCTUnwrap(run(files, option: "join-photos", choice: layout).first).outcome.get().url }

    func testJoinLongAndWide() throws {
        // 10 comes after 2, as in Finder.
        let files = [try photo("p10.jpg", .jpeg, plain(200, 100, 0, 0, 1)), try photo("p2.jpg", .jpeg, plain(100, 100, 1, 0, 0))]
        let url = try joined(files, "long"), long = try read(url).image
        XCTAssertEqual(url.lastPathComponent, "Joined.jpg")
        XCTAssertEqual([long.width, long.height], [200, 300])
        assertColour(long, 0.5, 0.3, [255, 0, 0, 255])
        assertColour(long, 0.5, 0.9, [0, 0, 255, 255])
        let wide = try read(joined(files, "wide")).image
        XCTAssertEqual([wide.width, wide.height], [300, 100])
        assertColour(wide, 0.1, 0.5, [255, 0, 0, 255])
        assertColour(wide, 0.6, 0.5, [0, 0, 255, 255])
    }

    func testJoinGrid() throws {
        let colours = [(1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)]
        let files = try colours.enumerated().map { try photo("g\($0.offset).png", .png, plain(300, 200, $0.element.0, $0.element.1, $0.element.2)) }
        let url = try joined(files, "grid"), grid = try read(url).image
        XCTAssertEqual(url.pathExtension, "png")
        XCTAssertEqual([grid.width, grid.height], [605, 405])
        assertColour(grid, 0.25, 0.25, [255, 0, 0, 255])
        assertColour(grid, 0.75, 0.25, [0, 255, 0, 255])
        assertColour(grid, 0.5, 0.75, [0, 0, 255, 255])
        assertColour(grid, 0.05, 0.75, [255, 255, 255, 255])
        let mixed = try read(joined([files[0], try photo("tall.jpg", .jpeg, plain(100, 400, 0, 1, 1))], "grid")).image
        XCTAssertEqual([mixed.width, mixed.height], [807, 400], "squares")
    }

    func testJoinStaysWithinReason() {
        for layout in [JoinPhotos.Layout.long, .wide, .grid] {
            let plan = JoinPhotos.plan(Array(repeating: CGSize(width: 4032, height: 3024), count: 100), layout)
            XCTAssertLessThanOrEqual(max(plan.size.width, plan.size.height), 30_100)
            XCTAssertLessThanOrEqual(plan.size.width * plan.size.height, 101_000_000)
            XCTAssertEqual(plan.boxes.count, 100)
            XCTAssertTrue(plan.boxes.allSatisfy { CGRect(origin: .zero, size: plan.size).contains($0) })
        }
    }

    func testJoinLeavesOutDamagedPhotos() throws {
        let good = try [photo("a.jpg", .jpeg, plain(50, 50, 1, 0, 0)), photo("b.jpg", .jpeg, plain(50, 50, 1, 0, 0))]
        let results = run(good + [try write("junk", "c.jpg")], option: "join-photos", choice: "wide")
        XCTAssertEqual(results.count, 2)
        XCTAssertNoThrow(try results[0].outcome.get())
        XCTAssertThrowsError(try results[1].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .damaged) }
        let alone = run([good[0], try write("junk", "d.jpg")], option: "join-photos", choice: "wide")
        XCTAssertTrue(alone.allSatisfy { (try? $0.outcome.get()) == nil })
        XCTAssertEqual(try question(good, option: "join-photos")?.choice?.choices.map(\.id), ["long", "wide", "grid"])
    }

    // MARK: SVG

    private func svg(_ inside: String, _ name: String = "logo.svg", size: String = "viewBox=\"0 0 100 50\"", before: String = "") throws -> URL {
        try write("\(before)<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" \(size)>\(inside)</svg>", name)
    }

    func testSVGToPNG() throws {
        let style = "<style>.a { fill: #ff0000 }</style><defs><rect id=\"r\" width=\"50\" height=\"50\"/></defs>"
        let result = try convert(svg(style + "<use xlink:href=\"#r\" class=\"a\"/>"), option: "png")
        XCTAssertEqual(result.lastPathComponent, "logo.png")
        let image = try read(result).image
        XCTAssertEqual([image.width, image.height], [2048, 1024])
        assertColour(image, 0.25, 0.5, [255, 0, 0, 255])
        assertColour(image, 0.75, 0.5, [0, 0, 0, 0])
        for (size, expected) in [("width=\"3000\" height=\"1500\"", [3000, 1500]), ("width=\"24px\" height=\"48px\"", [1024, 2048])] {
            let image = try read(convert(svg("<circle r=\"9\"/>", "s.svg", size: size), option: "png")).image
            XCTAssertEqual([image.width, image.height], expected)
        }
        expectFailure(.damaged, try write("<svg", "bad.svg"), option: "png")
        expectFailure(.damaged, try write("<html/>", "page.svg"), option: "png")
        expectFailure(.empty, try save(Data(), "empty.svg"), option: "png")
    }

    /// Only pictures in the drawing's own folder may be used: nothing from elsewhere on the Mac, and nothing from the internet.
    func testSVGReachesNothingOutsideItsFolder() throws {
        let inner = folder.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: inner.appendingPathComponent("parts"), withIntermediateDirectories: true)
        let red = try Data(contentsOf: photo("secret.png", .png, plain(20, 20, 1, 0, 0)))
        try red.write(to: inner.appendingPathComponent("parts/my own.png"))
        try FileManager.default.createSymbolicLink(at: inner.appendingPathComponent("link.png"), withDestinationURL: folder.appendingPathComponent("secret.png"))
        let outside = folder.appendingPathComponent("secret.png").path
        func drawing(_ link: String, before: String = "", attribute: String = "href") throws -> URL {
            try svg("<image \(attribute)=\"\(link)\" width=\"100\" height=\"50\" preserveAspectRatio=\"none\"/>", "inner/d.svg", before: before)
        }
        for link in ["parts/my%20own.png", "parts/my own.png", "./parts/../parts/my%20own.png"] {
            let result = try output(drawing(link), option: "png")
            assertColour(try read(result.url).image, 0.5, 0.5, [255, 0, 0, 255])
            XCTAssertNil(result.note)
        }
        let nested = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"50\"><image href=\"\(outside)\" width=\"100\" height=\"50\"/></svg>".utf8).base64EncodedString()
        let entity = "<!DOCTYPE svg [<!ENTITY e \"\(outside)\">]>"
        var cases = [("../secret.png", "", "href"), (outside, "", "href"), (outside, "", "xlink:href"), ("file://\(outside)", "", "href"), ("link.png", "", "href"),
                     ("&e;", entity, "href"), ("data:image/svg+xml;base64,\(nested)", "", "href"), ("%2e%2e/secret.png", "", "href")]
        cases += [("http://127.0.0.1:9/a.png", "", "href"), ("//127.0.0.1/a.png", "", "href"), ("https://example.com/a.png", "", "xlink:href")]
        for (link, before, attribute) in cases {
            let result = try output(drawing(link, before: before, attribute: attribute), option: "png")
            assertColour(try read(result.url).image, 0.5, 0.5, [0, 0, 0, 0])
            if !link.hasPrefix("data:") {
                XCTAssertEqual(result.note, "1 linked picture was left out", link)
                let handed = String(decoding: try SVG(drawing(link, before: before, attribute: attribute)).data, as: UTF8.self)
                XCTAssertFalse(handed.contains("secret") || handed.contains("127.0.0.1") || handed.contains("example.com"), link)
            }
        }
    }

    // MARK: App icon

    func testAppIcon() throws {
        let result = try output(photo("cat.jpg", .jpeg, halves(1600, 1200)), option: "app-icon")
        XCTAssertEqual(result.url.lastPathComponent, "cat icon")
        XCTAssertEqual(try contents(result), (AppIcon.sides.map { "cat \($0).png" } + ["cat.icns"]).sorted())
        XCTAssertNil(result.note)
        let large = try read(result.url.appendingPathComponent("cat 1024.png")).image
        XCTAssertEqual([large.width, large.height], [1024, 1024])
        assertColour(large, 0.1, 0.02, [255, 0, 0, 255])
        assertColour(large, 0.9, 0.98, [0, 0, 255, 255])
        let icon = try XCTUnwrap(CGImageSourceCreateWithURL(result.url.appendingPathComponent("cat.icns") as CFURL, nil))
        let widths = (0..<CGImageSourceGetCount(icon)).compactMap { CGImageSourceCreateImageAtIndex(icon, $0, nil)?.width }
        XCTAssertTrue(Set(widths).isSuperset(of: [16, 32, 128, 256, 512, 1024]), "\(widths)")
    }

    func testAppIconFromLogos() throws {
        let logo = try output(photo("logo.png", .png, halves(400, 200, transparent: true)), option: "app-icon")
        XCTAssertNotNil(logo.note)
        let image = try read(logo.url.appendingPathComponent("logo 512.png")).image
        assertColour(image, 0.25, 0.05, [0, 0, 0, 0])
        assertColour(image, 0.25, 0.5, [255, 0, 0, 255])
        let drawn = try output(svg("<rect width=\"100\" height=\"50\" fill=\"#00f\"/>", "v.svg"), option: "app-icon")
        XCTAssertNil(drawn.note)
        assertColour(try read(drawn.url.appendingPathComponent("v 256.png")).image, 0.5, 0.5, [0, 0, 255, 255])
    }

    func testStops() throws {
        let job = Job()
        job.cancel()
        let result = run([try photo("a.heic", .heic, halves(40, 20))], option: "jpg", job: job)
        XCTAssertThrowsError(try result[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
    }
}
