import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import SearchablePDFConverter

final class SearchablePDFTests: ConverterTestCase {
    override var converters: [any Converter] { SearchablePDFConverter.converters }

    private let letter = ["Dear Anna, your invoice", "Total payable: £1,250.00", "The quick brown fox jumps", "over seven lazy dogs."]
    private let a4 = CGSize(width: 595, height: 842)

    /// A picture of a page of text, as a scanner makes it.
    private func scan(_ lines: [String]) -> CGImage {
        let context = CGContext(data: nil, width: 1240, height: 1754, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 0.97, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1240, height: 1754))
        for (index, line) in lines.enumerated() {
            let text = NSAttributedString(string: line, attributes: [.font: NSFont(name: "Times New Roman", size: 50)!])
            context.textPosition = CGPoint(x: 130, y: 1500 - CGFloat(index) * 110)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return context.makeImage()!
    }

    private func pdf(_ pictures: [CGImage?], turned: CGFloat = 0) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: a4)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for picture in pictures {
            context.beginPDFPage(nil)
            if let picture {
                context.translateBy(x: a4.width / 2, y: a4.height / 2)
                context.rotate(by: turned)
                context.draw(picture, in: CGRect(x: -a4.width / 2, y: -a4.height / 2, width: a4.width, height: a4.height))
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func pixels(_ page: PDFPage) -> [UInt8] {
        let context = CGContext(data: nil, width: 298, height: 421, bitsPerComponent: 8, bytesPerRow: 298 * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 298, height: 421))
        context.scaleBy(x: 0.5, y: 0.5)
        page.draw(with: .mediaBox, to: context)
        return Array(UnsafeRawBufferPointer(start: context.data!, count: 298 * 4 * 421))
    }

    func testScanBecomesSearchableAndLooksTheSame() throws {
        let source = try save(pdf([scan(letter), nil]), "scan.pdf")
        let before = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual((before.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines), "")
        let result = try output(source)
        keep(result.url, "searchable")
        XCTAssertEqual(result.url.lastPathComponent, "scan searchable.pdf")
        XCTAssertEqual(result.note, "Read the text on 1 page")
        let after = try XCTUnwrap(PDFDocument(url: result.url)), page = try XCTUnwrap(after.page(at: 0))
        XCTAssertEqual(after.pageCount, 2)
        for line in letter { XCTAssertTrue(page.string!.contains(line), "\(line) not in \(page.string!)") }

        // Each word can be selected where it is printed: "fox" is on the third line, right of the middle.
        let fox = try XCTUnwrap(after.findString("fox", withOptions: []).first).bounds(for: page)
        let expected = (1500 - 2 * 110) / 1754 * a4.height
        XCTAssertEqual(fox.minY, expected, accuracy: 10)
        XCTAssertGreaterThan(fox.minX, a4.width * 0.35); XCTAssertLessThan(fox.maxX, a4.width * 0.55)

        let old = pixels(try XCTUnwrap(before.page(at: 0))), new = pixels(page)
        XCTAssertLessThan(zip(old, new).filter { abs(Int($0) - Int($1)) > 8 }.count, old.count / 1000, "the page looks different")
        XCTAssertLessThan(try Data(contentsOf: result.url).count, try Data(contentsOf: source).count + 60_000)

        // Again: a new name. And the result itself needs nothing more.
        XCTAssertEqual(try convert(source).lastPathComponent, "scan searchable 2.pdf")
        expectFailure(.alreadySearchable, result.url)
    }

    func testSidewaysScansAreRead() throws {
        let flagged = try XCTUnwrap(PDFDocument(data: pdf([scan(letter)])))
        flagged.page(at: 0)?.rotation = 90
        let turned = folder.appendingPathComponent("turned.pdf")
        XCTAssertTrue(flagged.write(to: turned))
        XCTAssertTrue(try text(convert(turned)).contains("quick"))
        XCTAssertEqual(PDFDocument(url: folder.appendingPathComponent("turned searchable.pdf"))?.page(at: 0)?.rotation, 90)
        // The picture itself lies upside down, with nothing in the PDF saying so.
        XCTAssertTrue(try text(convert(save(pdf([scan(letter)], turned: .pi), "upside.pdf"))).contains("quick"))
    }

    func testRealTextIsKeptAndNotDoubled() throws {
        // A real page, a scan, and a scan with a little real text on it.
        let real = String(repeating: "Real words. ", count: 12)
        let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: [real], size: CGSize(width: 2200, height: 300))))
        for data in [pdf([scan(letter)]), makePDF(pages: ["Scanned with an app"], picture: nil, size: a4)] {
            document.insert(try XCTUnwrap(PDFDocument(data: data)?.page(at: 0)?.copy() as? PDFPage), at: document.pageCount)
        }
        let source = folder.appendingPathComponent("mixed.pdf")
        XCTAssertTrue(document.write(to: source))
        let result = try output(source)
        XCTAssertEqual(result.note, "Read the text on 1 page")
        let made = try XCTUnwrap(PDFDocument(url: result.url))
        XCTAssertEqual(made.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), real.trimmingCharacters(in: .whitespaces))
        XCTAssertTrue(made.page(at: 1)!.string!.contains("quick"))
        XCTAssertEqual(made.findString("Scanned with", withOptions: []).count, 1)
    }

    /// The same pages in a new document. (macOS loses links that are added to a PDF it has just drawn.)
    private func assembled(_ data: Data) throws -> PDFDocument {
        let drawn = try XCTUnwrap(PDFDocument(data: data)), document = PDFDocument()
        for index in 0..<drawn.pageCount { document.insert(try XCTUnwrap(drawn.page(at: index)?.copy() as? PDFPage), at: index) }
        return document
    }

    func testContentsListStillPointsAtTheRightPages() throws {
        let document = try assembled(pdf([scan(letter), scan(["Second page here"])]))
        let root = PDFOutline(), item = PDFOutline()
        item.label = "Part two"
        item.destination = PDFDestination(page: document.page(at: 1)!, at: CGPoint(x: 0, y: 800))
        root.insertChild(item, at: 0)
        document.outlineRoot = root
        let link = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 60, height: 20), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: document.page(at: 1)!, at: .zero))
        document.page(at: 0)?.addAnnotation(link)
        let source = folder.appendingPathComponent("book.pdf")
        XCTAssertTrue(document.write(to: source))
        let sample = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual(sample.index(for: try XCTUnwrap(sample.outlineRoot?.child(at: 0)?.destination?.page)), 1)
        let made = try XCTUnwrap(PDFDocument(url: convert(source)))
        let target = try XCTUnwrap(made.outlineRoot?.child(at: 0)?.destination?.page)
        XCTAssertEqual(made.index(for: target), 1)
        let links = try XCTUnwrap(made.page(at: 0)).annotations.filter { $0.type == "Link" }
        XCTAssertEqual(links.count, 1)
        let page = try XCTUnwrap(((links[0].action as? PDFActionGoTo)?.destination ?? links[0].destination)?.page)
        XCTAssertEqual(made.index(for: page), 1)
    }

    func testNothingToRead() throws {
        expectFailure(.noTextFound, try save(pdf([nil]), "blank.pdf"))
        expectFailure(.alreadySearchable, try save(makePDF(pages: ["Real text already"]), "real.pdf"))
    }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected() }
}
