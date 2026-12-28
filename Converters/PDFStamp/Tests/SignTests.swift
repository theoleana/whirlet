import ConverterCore
import ImageIO
import PDFKit
import TestKit
import UniformTypeIdentifiers
import XCTest
@testable import PDFStampConverter

final class SignTests: ConverterTestCase {
    override var converters: [any Converter] { PDFStampConverter.converters }

    /// A black bar on a see-through background, in the left half.
    private func picture() throws -> Data {
        let context = CGContext(data: nil, width: 400, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let data = NSMutableData(), target = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return data as Data
    }

    /// Grey at a place in fractions of the page as shown, from the top left. 0 is black.
    private func shade(_ page: PDFPage, _ x: CGFloat, _ y: CGFloat) -> UInt8 {
        var pixel: [UInt8] = [255]
        let size = PageView(page).size
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.translateBy(x: -x * size.width, y: -(1 - y) * size.height)
        page.draw(with: .cropBox, to: context)
        return pixel[0]
    }

    func testSignsWherePlaced() throws {
        for turned in [0, 90, 180, 270] {
            let source = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["One", "Two", "Three"])))
            source.page(at: 1)!.rotation = turned
            let file = try save(XCTUnwrap(source.dataRepresentation()), "a\(turned).pdf"), before = try Data(contentsOf: file)
            let signature = Signature(picture: try picture(), places: [PageArea(index: 1, rect: CGRect(x: 0.5, y: 0.6, width: 0.4, height: 0.1))])
            let output = try output(file, option: "sign", signature: signature)
            XCTAssertEqual(output.url.lastPathComponent, "a\(turned) signed.pdf")
            XCTAssertEqual(try Data(contentsOf: file), before)
            let result = try XCTUnwrap(PDFDocument(url: output.url))
            XCTAssertEqual((0..<3).map { result.page(at: $0)!.string!.trimmingCharacters(in: .whitespacesAndNewlines) }, ["One", "Two", "Three"])
            XCTAssertLessThan(shade(result.page(at: 1)!, 0.6, 0.65), 40, "\(turned)")
            for (page, x, y) in [(1, 0.8, 0.65), (1, 0.6, 0.55), (1, 0.6, 0.75), (0, 0.6, 0.65), (2, 0.6, 0.65)] { XCTAssertGreaterThan(shade(result.page(at: page)!, x, y), 240, "\(turned) \(page) \(x) \(y)") }
            XCTAssertTrue(result.page(at: 1)!.annotations.isEmpty)
        }
    }

    func testSignatureFromTheWindow() throws {
        let file = try save(makePDF(pages: ["One", "Two", "Three"]), "a.pdf")
        let result = try XCTUnwrap(PDFDocument(url: convert(file, option: "sign", signature: makeSignature(on: file, pages: [0, 2]))))
        XCTAssertEqual(result.pageCount, 3)
        keep(folder.appendingPathComponent("a signed.pdf"), "signed")
    }

    func testRefused() throws {
        let file = try save(makePDF(pages: ["One"]), "a.pdf"), locked = try save(makePDF(pages: ["A"], password: "hunter"), "locked.pdf")
        XCTAssertNotNil(try Sign().input(for: [file])?.signature)
        for (files, error) in [([file, file], ConversionError.onePDFToSign), ([locked], .passwordProtected)] {
            XCTAssertThrowsError(try Sign().input(for: files)) { XCTAssertEqual($0 as? ConversionError, error) }
        }
        let place = CGRect(x: 0, y: 0, width: 0.2, height: 0.1)
        for (signature, error) in [(Signature(picture: try picture(), places: [PageArea(index: 1, rect: place)]), ConversionError.badPlaces), (Signature(picture: Data("x".utf8), places: [PageArea(index: 0, rect: place)]), .noSignature)] {
            XCTAssertThrowsError(try Sign().convert(file, job: Job(signature: signature))) { XCTAssertEqual($0 as? ConversionError, error) }
        }
        XCTAssertEqual(try names, ["a.pdf", "locked.pdf"])
    }
}
