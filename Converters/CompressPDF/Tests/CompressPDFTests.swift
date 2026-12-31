import ConverterCore
import TestKit
import PDFKit
import XCTest
@testable import CompressPDFConverter

final class CompressPDFTests: ConverterTestCase {
    override var converters: [any Converter] { CompressPDFConverter.converters }

    func testCompressShrinksPicturesAndKeepsText() throws {
        let source = try save(makePDF(pages: ["Still real text"], picture: grainyPicture(1800)), "big.pdf")
        let result = try output(source)
        let before = try Data(contentsOf: source).count, after = try Data(contentsOf: result.url).count
        print("compress: \(before) -> \(after)")
        XCTAssertLessThan(after, before / 2)
        XCTAssertEqual(result.url.lastPathComponent, "big compressed.pdf")
        XCTAssertNotNil(result.note)
        XCTAssertTrue(try text(result.url).contains("Still real text"))
    }

    func testQualitySetting() throws {
        let source = try save(makePDF(pages: ["Still real text"], picture: grainyPicture(1800)), "big.pdf")
        func size(_ settings: [String: String]) throws -> Int { try Data(contentsOf: output(source, option: "compress", settings: settings).url).count }
        let usual = try size([:]), smallest = try size(["compress-pdf/quality": "smallest"]), sharper = try size(["compress-pdf/quality": "sharper"])
        XCTAssertEqual(try size(["compress-pdf/quality": "balanced"]), usual, accuracy: 100)
        XCTAssertLessThan(Double(smallest), Double(usual) * 0.8)
        XCTAssertGreaterThan(Double(sharper), Double(usual) * 1.2)
    }

    func testCompressKeepsSeeThroughPictures() throws {
        // A see-through green picture on a red page: around its circle the page must stay red.
        let side = 1200
        let art = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<400 {
            art.setFillColor(red: 0, green: .random(in: 0.7...1), blue: 0, alpha: 1)
            art.fillEllipse(in: CGRect(x: 300 + i / 2, y: 300 + i / 2, width: 600 - i, height: 600 - i))
        }
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(box)
        context.draw(art.makeImage()!, in: box)
        context.draw(grainyPicture(900), in: CGRect(x: 0, y: 0, width: 60, height: 60))
        context.endPDFPage()
        context.closePDF()
        let page = try XCTUnwrap(PDFDocument(url: convert(save(data as Data, "glass.pdf")))?.page(at: 0))
        let tiff = try XCTUnwrap(page.thumbnail(of: NSSize(width: 600, height: 600), for: .mediaBox).tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let edge = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 20, y: 20)), middle = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2))
        XCTAssertGreaterThan(edge.redComponent, 0.9); XCTAssertLessThan(edge.greenComponent, 0.2)
        XCTAssertGreaterThan(middle.greenComponent, 0.6); XCTAssertLessThan(middle.redComponent, 0.3)
    }

    func testCompressNeverSavesSomethingBigger() throws {
        let source = try save(makePDF(pages: ["Only text"]), "small.pdf")
        // Compress until it says that there is nothing left to gain.
        var file = source, rounds = 0
        while rounds < 4, let next = try? output(file) {
            XCTAssertLessThan(try Data(contentsOf: next.url).count, try Data(contentsOf: file).count)
            file = next.url
            rounds += 1
        }
        let before = try names
        expectFailure(.alreadySmall, file)
        XCTAssertEqual(try names, before)
    }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected() }
}
