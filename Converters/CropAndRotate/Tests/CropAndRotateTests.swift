import AVFoundation
import ConverterCore
import ImageIO
import TestKit
import UniformTypeIdentifiers
import XCTest
@testable import CropAndRotateConverter

final class CropAndRotateTests: ConverterTestCase {
    override var converters: [any Converter] { CropAndRotateConverter.converters }

    // MARK: Samples

    /// Four colours: red, green on top, blue, yellow below.
    private func quarters(_ width: Int, _ height: Int, clear: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
        for (i, c) in [(1.0, 0.0, 0.0), (0, 1, 0), (0, 0, 1), (1, 1, 0)].enumerated() where !(clear && i == 3) {
            context.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
            context.fill(CGRect(x: i % 2 * width / 2, y: i < 2 ? height / 2 : 0, width: width / 2, height: height / 2))
        }
        return context.makeImage()!
    }

    private func photo(_ name: String, _ type: UTType, _ image: CGImage, _ details: [CFString: Any] = [:]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, details as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func picture(_ url: URL) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    /// One letter for the colour at a place, from the top left: r, g, b, y, w(hite), k (black), or - for see-through.
    private func colour(_ image: CGImage, _ x: Int, _ y: Int) -> String {
        var p = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        if p[3] < 128 { return "-" }
        return ["100": "r", "010": "g", "001": "b", "110": "y", "111": "w", "000": "k"][p[0..<3].map { $0 > 127 ? "1" : "0" }.joined()] ?? "?"
    }

    /// The colours near the four corners: top left, top right, bottom left, bottom right.
    private func corners(_ image: CGImage, _ edge: Int = 6) -> String {
        [(edge, edge), (image.width - 1 - edge, edge), (edge, image.height - 1 - edge), (image.width - 1 - edge, image.height - 1 - edge)].map { colour(image, $0.0, $0.1) }.joined()
    }

    private func still(_ url: URL, at seconds: Double = 0.5) throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url)), done = expectation(description: "picture")
        generator.appliesPreferredTrackTransform = true
        var image: CGImage?
        generator.generateCGImageAsynchronously(for: CMTime(seconds: seconds, preferredTimescale: 600)) { picture, _, _ in image = picture; done.fulfill() }
        wait(for: [done], timeout: 20)
        return try XCTUnwrap(image)
    }

    /// The same four colours, with a tone.
    private func video(_ name: String, _ size: (Int, Int) = (320, 240), seconds: Double = 1, _ options: [String] = ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac"]) throws -> URL {
        let url = folder.appendingPathComponent(name), still = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: still) }
        try XCTUnwrap(NSBitmapImageRep(cgImage: quarters(size.0, size.1)).representation(using: .png, properties: [:])).write(to: still)
        try tool(VideoFile.ffmpeg.locate().path, ["-v", "error", "-loop", "1", "-framerate", "30", "-t", "\(seconds)", "-i", still.path, "-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)"] + options + [url.path])
        return url
    }

    // MARK: Photos

    func testCutsExactPixels() throws {
        let file = try photo("a.png", .png, quarters(400, 200))
        let output = try output(file, crop: PictureCrop(rect: CGRect(x: 0.25, y: 0.1, width: 0.5, height: 0.8)))
        XCTAssertEqual(output.url.lastPathComponent, "a cropped.png")
        XCTAssertEqual(output.note, "400 × 200 → 200 × 160")
        let result = try picture(output.url)
        XCTAssertEqual([result.width, result.height], [200, 160])
        XCTAssertEqual(corners(result, 0), "rgby")
        // Not one pixel is mixed: the border between the colours is sharp.
        XCTAssertEqual([colour(result, 99, 79), colour(result, 100, 79), colour(result, 99, 80), colour(result, 100, 80)].joined(), "rgby")
    }

    func testTurns() throws {
        let file = try photo("a.png", .png, quarters(400, 200))
        for (turn, expected) in [(90, "bryg"), (180, "ybgr"), (270, "gyrb")] {
            let output = try output(file, crop: PictureCrop(turn: turn))
            XCTAssertTrue(output.url.lastPathComponent.hasPrefix("a turned"), output.url.lastPathComponent)
            let result = try picture(output.url)
            XCTAssertEqual([result.width, result.height], turn == 180 ? [400, 200] : [200, 400])
            XCTAssertEqual(corners(result, 0), expected, "\(turn)")
        }
        // The frame counts from the turned picture.
        XCTAssertEqual(corners(try picture(convert(file, crop: PictureCrop(turn: 90, rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)))), 0), "bbbb")
    }

    /// All eight ways a camera can store a photo look the same to people, so they must give the same result.
    func testSidewaysPhotos() throws {
        for (value, isHEIC) in (1...8).flatMap({ [($0, false), ($0, true)] }) {
            // Such as "bryg": what is stored where, if people see red, green, blue, yellow.
            let stored = ["rgby", "gryb", "ybgr", "byrg", "rbgy", "gyrb", "ygbr", "bryg"][value - 1], sideways = value > 4
            let context = CGContext(data: nil, width: sideways ? 200 : 400, height: sideways ? 400 : 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            for (i, letter) in stored.enumerated() {
                let c = ["r": (1.0, 0.0, 0.0), "g": (0, 1, 0), "b": (0, 0, 1), "y": (1, 1, 0)][letter]!
                context.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
                context.fill(CGRect(x: i % 2 * context.width / 2, y: i < 2 ? context.height / 2 : 0, width: context.width / 2, height: context.height / 2))
            }
            let file = try photo("s\(value).\(isHEIC ? "heic" : "jpg")", isHEIC ? .heic : .jpeg, context.makeImage()!, [kCGImagePropertyOrientation: value, kCGImageDestinationLossyCompressionQuality: 1])
            let question = try XCTUnwrap(question([file])?.crop)
            XCTAssertEqual(question.size, CGSize(width: 400, height: 200))
            XCTAssertNil(question.length)
            let preview = try question.picture(0, 100)
            XCTAssertEqual([preview.width, preview.height], [100, 50])
            XCTAssertEqual(corners(preview), "rgby", "preview of \(value)")
            let result = try convert(file, crop: PictureCrop(turn: 90, rect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)))
            XCTAssertEqual(corners(try picture(result)), "bryg", "\(value)")
            let details = CGImageSourceCopyPropertiesAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(result as CFURL, nil)), 0, nil) as? [CFString: Any]
            XCTAssertEqual(details?[kCGImagePropertyOrientation] as? Int ?? 1, 1, "no program may turn it again")
        }
    }

    func testStraightening() throws {
        let file = try photo("a.png", .png, quarters(400, 400))
        // Clockwise: the left end of the border between top and bottom goes up.
        let largest = CropGeometry(size: CGSize(width: 400, height: 400), angle: 10).largest()
        let result = try picture(convert(file, crop: PictureCrop(angle: 10, rect: CGRect(x: largest.minX / 400, y: largest.minY / 400, width: largest.width / 400, height: largest.height / 400))))
        XCTAssertEqual(result.width, Int(largest.width.rounded()))
        XCTAssertEqual(corners(result, 0), "rgby", "no empty corners")
        let middle = result.height / 2
        XCTAssertEqual(colour(result, 10, middle - 12), "b")
        XCTAssertEqual(colour(result, result.width - 10, middle + 12), "g")
        // The preview in the window turns the same way as the result, so this pins down what "clockwise" means.
        XCTAssertEqual(colour(result, middle + 12, 10), "r")
    }

    func testTypesAndDetails() throws {
        let half = PictureCrop(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)), image = quarters(200, 100)
        let taken: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:00:00"],
                                      kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.0, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 20.0, kCGImagePropertyGPSLongitudeRef: "E"]]
        for (name, type, expected) in [("a.jpg", UTType.jpeg, "a cropped.jpg"), ("b.heic", .heic, "b cropped.heic"), ("c.tiff", .tiff, "c cropped.jpg"), ("d.bmp", .bmp, "d cropped.jpg"), ("e.jpeg", .jpeg, "e cropped.jpg")] {
            let result = try convert(photo(name, type, image, taken), crop: half)
            XCTAssertEqual(result.lastPathComponent, expected)
            XCTAssertEqual(corners(try picture(result)), "rrbb", name)
            guard type != .bmp else { continue }
            let found = CGImageSourceCopyPropertiesAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(result as CFURL, nil)), 0, nil) as? [CFString: Any]
            XCTAssertEqual((found?[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:05:01 10:00:00", name)
        }
        // See-through parts stay see-through.
        let clear = try convert(photo("f.png", .png, quarters(200, 100, clear: true)), crop: PictureCrop(turn: 180))
        XCTAssertEqual(corners(try picture(clear)), "-bgr")
        // WebP goes in and out.
        let webp = folder.appendingPathComponent("g.webp")
        try tool(PhotoFile.cwebp.locate().path, ["-quiet", "-lossless", photo("h.png", .png, image).path, "-o", webp.path])
        let small = try convert(webp, crop: half)
        XCTAssertEqual(small.lastPathComponent, "g cropped.webp")
        XCTAssertEqual(corners(try picture(small)), "rrbb")
    }

    func testBadPhotos() throws {
        let good = try Data(contentsOf: photo("a.jpg", .jpeg, grainyPicture(300))), half = PictureCrop(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        for (name, data, error) in [("empty.jpg", Data(), ConversionError.empty), ("cut.jpg", good.prefix(good.count / 2), .damaged), ("junk.png", Data("no picture".utf8), .damaged)] {
            let file = try save(data, name)
            XCTAssertThrowsError(try question([file])) { XCTAssertEqual($0 as? ConversionError, error, name) }
            expectFailure(error, file, crop: half)
        }
        expectFailure(.nothingToCrop, folder.appendingPathComponent("a.jpg"), crop: PictureCrop())
        XCTAssertEqual(try names, ["a.jpg", "cut.jpg", "empty.jpg", "junk.png"])
    }

    func testNeverOverwrites() throws {
        let file = try photo("a.png", .png, quarters(40, 40)), mine = try write("mine", "a cropped.png")
        XCTAssertEqual(try convert(file, crop: PictureCrop(rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5))).lastPathComponent, "a cropped 2.png")
        XCTAssertEqual(try String(contentsOf: mine, encoding: .utf8), "mine")
    }

    func testOnlyOneFile() throws {
        let catalog = Catalog(converters), one = URL(fileURLWithPath: "/a.jpg"), other = URL(fileURLWithPath: "/b.mov")
        XCTAssertEqual(catalog.options(for: [one]).map(\.id), ["crop"])
        XCTAssertEqual(catalog.options(for: [other]).map(\.id), ["crop"])
        XCTAssertEqual(catalog.options(for: [one, other]).map(\.id), [])
    }

    // MARK: Videos

    func testVideo() throws {
        let file = try video("clip.mov")
        let question = try XCTUnwrap(question([file])?.crop)
        XCTAssertEqual(question.size, CGSize(width: 320, height: 240))
        XCTAssertEqual(try XCTUnwrap(question.length), 1, accuracy: 0.1)
        for time in [0, 0.5, 1, 30] { XCTAssertEqual(corners(try question.picture(time, 160)), "rgby", "at \(time)") }
        let output = try output(file, crop: PictureCrop(rect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.75)))
        XCTAssertEqual(output.url.lastPathComponent, "clip cropped.mp4")
        XCTAssertEqual(output.note, "320 × 240 → 160 × 180")
        let picture = try still(output.url)
        XCTAssertEqual([picture.width, picture.height], [160, 180])
        XCTAssertEqual([corners(picture), colour(picture, 70, 50), colour(picture, 90, 50), colour(picture, 70, 70)], ["rgby", "r", "g", "b"])
        XCTAssertTrue(progress.contains { ($0.fraction ?? 0) > 0 })
    }

    func testTurnedVideos() throws {
        let file = try video("clip.mp4")
        for (turn, expected) in [(90, "bryg"), (180, "ybgr"), (270, "gyrb")] {
            let result = try convert(file, crop: PictureCrop(turn: turn)), picture = try still(result)
            XCTAssertTrue(result.lastPathComponent.hasPrefix("clip turned"))
            XCTAssertEqual([picture.width, picture.height], turn == 180 ? [320, 240] : [240, 320])
            XCTAssertEqual(corners(picture), expected, "\(turn)")
        }
        // As a phone held upright records it: stored lying down, with a note that it must be turned.
        let phone = folder.appendingPathComponent("phone.mov")
        try tool(VideoFile.ffmpeg.locate().path, ["-v", "error", "-display_rotation", "90", "-i", file.path, "-c", "copy", phone.path])
        let seen = corners(try still(phone))
        let question = try XCTUnwrap(question([phone])?.crop)
        XCTAssertEqual(question.size, CGSize(width: 240, height: 320))
        XCTAssertEqual(corners(try question.picture(0, 320)), seen)
        XCTAssertEqual(corners(try still(convert(phone, crop: PictureCrop(rect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))))), seen)
    }

    func testStraightenedVideo() throws {
        let file = try video("clip.mp4", (400, 400)), size = CGSize(width: 400, height: 400), largest = CropGeometry(size: size, angle: 10).largest()
        let result = try still(convert(file, crop: PictureCrop(angle: 10, rect: CGRect(x: largest.minX / 400, y: largest.minY / 400, width: largest.width / 400, height: largest.height / 400))))
        XCTAssertEqual(Double(result.width), largest.width, accuracy: 2)
        XCTAssertEqual(corners(result, 1), "rgby", "no black corners")
        XCTAssertEqual(colour(result, 10, result.height / 2 - 12), "b", "the same way as for photos")
        XCTAssertEqual(colour(result, result.width - 10, result.height / 2 + 12), "g")
        // A frame away from the middle, on a turned video.
        let wide = try video("wide.mp4", (400, 200)), picture = CropGeometry(size: CGSize(width: 200, height: 400), angle: -8)
        let frame = picture.placed(CGRect(x: -60, y: 0, width: 80, height: 60))
        XCTAssertEqual(corners(try still(convert(wide, crop: PictureCrop(turn: 90, angle: -8, rect: CGRect(x: frame.minX / 200, y: frame.minY / 400, width: frame.width / 200, height: frame.height / 400)))), 2), "bbbb")
    }

    func testOddSizesOtherKindsAndNoSound() throws {
        let half = PictureCrop(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        for (name, options) in [("a.webm", ["-c:v", "libvpx-vp9", "-deadline", "realtime", "-c:a", "libopus"]), ("b.avi", ["-c:v", "mpeg4", "-c:a", "libmp3lame"]), ("c.mkv", ["-c:v", "libx264", "-pix_fmt", "yuv444p", "-an"])] {
            let picture = try still(convert(video(name, (322, 242), options), crop: half))
            XCTAssertEqual([picture.width, picture.height], [160, 242], name)
            XCTAssertEqual(corners(picture), "rrbb", name)
        }
        // Pixels that aren't square.
        let old = try video("d.mpg", (720, 576), ["-c:v", "mpeg2video", "-r", "25", "-aspect", "16:9", "-c:a", "mp2"])
        XCTAssertEqual(try XCTUnwrap(question([old])?.crop).size, CGSize(width: 1024, height: 576))
        let tiny = try still(convert(old, crop: PictureCrop(rect: CGRect(x: 0.4, y: 0.4, width: 0.001, height: 0.001))))
        XCTAssertEqual([tiny.width, tiny.height], [16, 16], "macOS can't play smaller ones")
    }

    func testHDR() throws {
        let hdr = try video("hdr.mov", (320, 240), ["-c:v", "libx265", "-pix_fmt", "yuv420p10le", "-tag:v", "hvc1", "-c:a", "aac", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc",
                                       "-x265-params", "colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc"])
        let question = try XCTUnwrap(question([hdr])?.crop)
        XCTAssertEqual(question.size, CGSize(width: 320, height: 240))
        XCTAssertEqual(try question.picture(0.5, 100).width, 100)
        XCTAssertEqual(try still(convert(hdr, crop: PictureCrop(angle: 3, rect: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)))).width, 160)
    }

    func testBadVideos() throws {
        let good = try video("a.mp4", seconds: 3), half = PictureCrop(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)), bytes = try Data(contentsOf: good)
        for (name, data, error) in [("empty.mp4", Data(), ConversionError.empty), ("cut.mp4", bytes.prefix(bytes.count / 2), .damaged), ("junk.mov", Data("no video".utf8), .damaged)] {
            let file = try save(data, name)
            XCTAssertThrowsError(try question([file])) { XCTAssertEqual($0 as? ConversionError, error, name) }
            expectFailure(error, file, crop: half)
        }
        let sound = folder.appendingPathComponent("sound.mp4")
        try tool(VideoFile.ffmpeg.locate().path, ["-v", "error", "-f", "lavfi", "-i", "sine=duration=1", sound.path])
        expectFailure(.noVideo, sound, crop: half)
        expectFailure(.nothingToCrop, good, crop: PictureCrop())
        XCTAssertEqual(try names, ["a.mp4", "cut.mp4", "empty.mp4", "junk.mov", "sound.mp4"])
    }

    func testStopping() throws {
        let file = folder.appendingPathComponent("long.mp4")
        try tool(VideoFile.ffmpeg.locate().path, ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=30:duration=40", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", file.path])
        try checkStoppingLeavesNothing([file], crop: PictureCrop(angle: 2, rect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)))
    }
}
