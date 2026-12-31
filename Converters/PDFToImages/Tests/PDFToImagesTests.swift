import ConverterCore
import TestKit
import ImageIO
import PDFKit
import XCTest
@testable import PDFToImagesConverter

final class PDFToImagesTests: ConverterTestCase {
    override var converters: [any Converter] { PDFToImagesConverter.converters }

    func testExportPagesAsPictures() throws {
        let source = try save(makePDF(pages: ["one", "two"]), "deck.pdf")
        for (operation, name, type) in [("jpg", "jpg", "public.jpeg"), ("png", "png", "public.png")] {
            let result = try output(source, option: operation)
            XCTAssertEqual(result.url.lastPathComponent, "deck \(name.uppercased())")
            XCTAssertEqual(try contents(result), ["deck page 1.\(name)", "deck page 2.\(name)"])
            let image = try XCTUnwrap(CGImageSourceCreateWithURL(result.url.appendingPathComponent("deck page 1.\(name)") as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(image) as String?, type)
            let picture = try XCTUnwrap(CGImageSourceCreateImageAtIndex(image, 0, nil))
            XCTAssertEqual([picture.width, picture.height], [1111, 833])  // 400×300 points at 200 dpi.
        }
    }

    func testSharpnessSetting() throws {
        let source = try save(makePDF(pages: ["one"]), "page.pdf")
        for type in ["jpg", "png"] {
            for (choice, width) in [("screen", 556), ("standard", 1111), ("print", 1667)] {  // 400 points wide.
                let result = try output(source, option: type, settings: ["pdf-to-\(type)/sharpness": choice])
                XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: result.url))?.pixelsWide, width, choice)
            }
        }
    }

    func testRotatedAndCroppedPageExportsUprightAndFull() throws {
        // Left half red, right half blue; turned a quarter clockwise, red must end up on top.
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 200)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        document.page(at: 0)!.rotation = 90
        document.page(at: 0)!.setBounds(CGRect(x: 100, y: 0, width: 200, height: 200), for: .cropBox)
        let result = try output(save(XCTUnwrap(document.dataRepresentation()), "turned.pdf"), option: "png")
        XCTAssertEqual(result.url.lastPathComponent, "turned.png")  // One page: no folder.
        let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: result.url)))
        let top = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 8))
        let bottom = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh * 7 / 8))
        XCTAssertGreaterThan(top.redComponent, 0.9); XCTAssertLessThan(top.blueComponent, 0.2)
        XCTAssertGreaterThan(bottom.blueComponent, 0.9); XCTAssertLessThan(bottom.redComponent, 0.2)
    }

    func testLockedAndDamagedPDFsFail() throws {
        for option in ["jpg", "png"] { try checkBadPDFsAreRejected(option: option) }
    }
}
