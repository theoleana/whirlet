import AppKit
import ConverterCore
import TestKit
import PDFKit
import XCTest
@testable import PDFPicturesConverter

final class PDFPicturesTests: ConverterTestCase {
    override var converters: [any Converter] { PDFPicturesConverter.converters }

    private func image(_ url: URL) throws -> NSBitmapImageRep { try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url))) }

    /// A PDF written by hand, so that pictures are stored exactly as the test says. `objects` start at number 4.
    private func pdf(_ objects: [(facts: String, data: Data)], shown: [Int]) -> Data {
        var out = Data("%PDF-1.7\n".utf8), offsets: [Int] = []
        func add(_ body: Data) { offsets.append(out.count); out += Data("\(offsets.count) 0 obj\n".utf8) + body + Data("\nendobj\n".utf8) }
        let names = shown.map { "/Im\($0) \($0) 0 R" }.joined(separator: " ")
        add(Data("<< /Type /Catalog /Pages 2 0 R >>".utf8))
        // The resources stand on the group of pages, and the page inherits them.
        add(Data("<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 300 300] /Resources << /XObject << \(names) >> >> >>".utf8))
        add(Data("<< /Type /Page /Parent 2 0 R >>".utf8))
        for object in objects { add(Data("<< \(object.facts) /Length \(object.data.count) >>\nstream\n".utf8) + object.data + Data("\nendstream".utf8)) }
        let table = out.count
        out += Data("xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n".utf8)
        for offset in offsets { out += Data(String(format: "%010d 00000 n \n", offset).utf8) }
        out += Data("trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n".utf8)
        return out
    }

    private func facts(_ width: Int, _ height: Int, _ rest: String) -> String { "/Type /XObject /Subtype /Image /Width \(width) /Height \(height) \(rest)" }

    private func colour(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        context.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: -x, y: y + 1 - rep.pixelsHigh, width: rep.pixelsWide, height: rep.pixelsHigh))
        return pixel.map { Int((Double($0) / 25.5).rounded()) }
    }

    func testOnePictureOnEveryPageIsSavedOnceAtFullSize() throws {
        let result = try output(save(makePDF(pages: ["One", "Two"], picture: grainyPicture(700)), "a.pdf"))
        XCTAssertEqual(result.fileCount, 1)
        let files = result.url.hasDirectoryPath || result.url.pathExtension.isEmpty ? try contents(result).map { result.url.appendingPathComponent($0) } : [result.url]
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try image(files[0]).pixelsWide, 700)
    }

    func testSmallOnesCanBeLeftOut() throws {
        func grey(_ side: Int, _ shade: UInt8) -> (String, Data) { (facts(side, side, "/ColorSpace /DeviceGray /BitsPerComponent 8"), Data(repeating: shade, count: side * side)) }
        let only = ["pdf-pictures/which": "large"]
        let both = try save(pdf([grey(120, 90), grey(200, 30)], shown: [4, 5]), "both.pdf")
        XCTAssertEqual(try output(both).fileCount, 2)
        let result = try output(both, option: "pictures", settings: only)
        XCTAssertEqual(result.fileCount, 1)
        XCTAssertEqual(try image(result.url).pixelsWide, 200)
        XCTAssertThrowsError(try output(save(pdf([grey(120, 90)], shown: [4]), "small.pdf"), option: "pictures", settings: only)) { XCTAssertEqual($0 as? ConversionError, .onlySmallPictures) }
    }

    func testJPEGsComeOutUntouched() throws {
        let jpeg = try XCTUnwrap(NSBitmapImageRep(cgImage: grainyPicture(300)).representation(using: .jpeg, properties: [.compressionFactor: 0.6]))
        let file = try save(pdf([(facts(300, 300, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode"), jpeg)], shown: [4]), "photo.pdf")
        let result = try convert(file)
        XCTAssertEqual(result.lastPathComponent, "photo picture.jpg")
        XCTAssertEqual(try Data(contentsOf: result), jpeg)
        XCTAssertEqual(try convert(file).lastPathComponent, "photo picture 2.jpg")
    }

    func testColoursMasksAndSizes() throws {
        let side = 64, all = side * side
        let red = Data((0..<all).flatMap { _ in [UInt8(255), 0, 0] })
        let half = Data((0..<all).map { UInt8($0 / side < side / 2 ? 255 : 0) })  // The top half shows.
        let palette = Data((0..<all).map { UInt8($0 % side < side / 2 ? 0 : 1) })
        let cyan = Data((0..<all).flatMap { _ in [UInt8(255), 0, 0, 0] })
        let stencil = Data((0..<side * side / 8).map { UInt8($0 % 8 < 4 ? 0 : 255) })  // The left half is painted.
        let file = try save(pdf([
            (facts(side, side, "/ColorSpace /DeviceRGB /BitsPerComponent 8 /SMask 5 0 R"), red),
            (facts(side, side, "/ColorSpace /DeviceGray /BitsPerComponent 8"), half),
            (facts(side, side, "/ColorSpace [/Indexed /DeviceRGB 1 <0000FF00FF00>] /BitsPerComponent 8"), palette),
            (facts(side, side, "/ColorSpace /DeviceCMYK /BitsPerComponent 8"), cyan),
            (facts(side, side, "/ImageMask true /BitsPerComponent 1"), stencil),
            (facts(8, 8, "/ColorSpace /DeviceGray /BitsPerComponent 8"), Data(count: 64)),  // Too small to matter.
            (facts(side, side, "/ColorSpace [/Separation /Gold /DeviceCMYK 3 0 R] /BitsPerComponent 8"), half),  // Not understood.
        ], shown: [4, 6, 7, 8, 9, 10]), "mixed.pdf")
        let result = try output(file)
        XCTAssertEqual(try contents(result), ["page 1 picture 1.png", "page 1 picture 2.png", "page 1 picture 3.png", "page 1 picture 4.png"])
        XCTAssertEqual(result.note, "1 picture couldn't be read")
        let pictures = try contents(result).map { try image(result.url.appendingPathComponent($0)) }
        XCTAssertEqual(try colour(pictures[0], 5, 5), [10, 0, 0, 10])
        XCTAssertEqual(try colour(pictures[0], 5, 60)[3], 0)
        XCTAssertEqual(try colour(pictures[1], 5, 5), [0, 0, 10, 10])
        XCTAssertEqual(try colour(pictures[1], 60, 5), [0, 10, 0, 10])
        let blue = try colour(pictures[2], 5, 5)
        XCTAssertLessThan(blue[0], 4); XCTAssertGreaterThan(blue[2], 7)
        XCTAssertEqual(try colour(pictures[3], 5, 5), [0, 0, 0, 10])
        XCTAssertEqual(try colour(pictures[3], 60, 5), [10, 10, 10, 10])
    }

    /// These come both ways round, and only the PDF says which: exactly one of the two is the red that was drawn.
    func testPhotosInPrintingColours() throws {
        let side = 200
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceCMYK(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(CGColor(genericCMYKCyan: 0, magenta: 0.9, yellow: 0.9, black: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let data = NSMutableData()
        let target = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        var seen: [[Int]] = []
        for (index, decode) in ["", "/Decode [1 0 1 0 1 0 1 0]"].enumerated() {
            let bytes = pdf([(facts(side, side, "/ColorSpace /DeviceCMYK /BitsPerComponent 8 /Filter /DCTDecode \(decode)"), data as Data)], shown: [4])
            let result = try convert(save(bytes, "print \(index).pdf"))
            XCTAssertEqual(result.pathExtension, "jpg")
            seen.append(try colour(image(result), 100, 100))
        }
        let red = seen.filter { $0[0] > 7 && $0[1] < 5 && $0[2] < 5 }
        XCTAssertEqual(red.count, 1, "\(seen)")
    }

    /// Scanners store black and white pages the way fax machines do.
    func testFaxCompressedScan() throws {
        let side = 256
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 1, samplesPerPixel: 1,
                                                 hasAlpha: false, isPlanar: false, colorSpaceName: .deviceWhite, bytesPerRow: side / 8, bitsPerPixel: 1))
        let pixels = try XCTUnwrap(rep.bitmapData)
        for index in 0..<side * side / 8 { pixels[index] = index % 32 < 8 ? 0 : 255 }  // A black stripe on the left.
        let tiff = [UInt8](try XCTUnwrap(rep.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.ccittfax4.rawValue])))
        func number(_ at: Int, _ count: Int) -> Int {
            let bytes = tiff[at..<at + count]
            return (tiff[0] == 0x4D ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }
        let start = number(4, 4)
        var tags: [Int: Int] = [:]
        for entry in 0..<number(start, 2) { let at = start + 2 + entry * 12; tags[number(at, 2)] = number(at + 2, 2) == 3 ? number(at + 8, 2) : number(at + 8, 4) }
        try XCTSkipUnless(tags[259] == 4 && tags[278] ?? 0 >= side, "macOS wrote the sample another way")
        let fax = Data(tiff[tags[273]!..<tags[273]! + tags[279]!])
        let blackIs1 = tags[262] == 1  // In the file 1 means white; the fax code itself has black runs.
        let file = try save(pdf([(facts(side, side, "/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode /DecodeParms << /K -1 /Columns \(side) /Rows \(side) >>"), fax)],
                                shown: [4]), "fax.pdf")
        let result = try image(convert(file))
        XCTAssertEqual(result.pixelsWide, side)
        XCTAssertNotEqual(try colour(result, 10, 10), try colour(result, 200, 10), "blackIs1 \(blackIs1)")
    }

    func testNothingToSave() throws {
        let file = try save(makePDF(pages: ["Only words"]), "words.pdf")
        expectFailure(.noPictures, file)
        XCTAssertEqual(try names, ["words.pdf"])
    }

    func testStoppingLeavesNothing() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for _ in 0..<8 { context.beginPDFPage(nil); context.draw(grainyPicture(900), in: box); context.endPDFPage() }
        context.closePDF()
        try checkStoppingLeavesNothing([save(data as Data, "many.pdf")])
    }

    func testBadFiles() throws { try checkBadPDFsAreRejected() }
}
