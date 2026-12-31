import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import DarkPDFConverter

final class DarkPDFTests: ConverterTestCase {
    override var converters: [any Converter] { DarkPDFConverter.converters }

    private func open(_ url: URL) throws -> PDFDocument { try XCTUnwrap(PDFDocument(url: url)) }

    /// The average colour of a part of the page as shown, from 0 to 1.
    private func colour(_ page: PDFPage, _ x: CGFloat, _ y: CGFloat, _ side: CGFloat = 6) -> (red: Double, green: Double, blue: Double) {
        let size = Int(side)
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        let context = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.translateBy(x: -x, y: -y)
        page.draw(with: .cropBox, to: context)
        func average(_ offset: Int) -> Double { stride(from: offset, to: pixels.count, by: 4).reduce(0) { $0 + Double(pixels[$1]) } / 255 / Double(size * size) }
        return (average(0), average(1), average(2))
    }

    private func draw(_ size: CGSize = CGSize(width: 400, height: 300), _ drawing: (CGContext) -> Void) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil); drawing(context); context.endPDFPage(); context.closePDF()
        return data as Data
    }

    private func fill(_ context: CGContext, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ rect: CGRect) {
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)); context.fill(rect)
    }

    func testDarkPageWithLightWordsThatCanBeSearched() throws {
        let result = try convert(save(makePDF(pages: ["Real words", "More"]), "a.pdf"))
        XCTAssertEqual(result.lastPathComponent, "a dark.pdf")
        let words = try text(result)
        XCTAssertEqual(words.components(separatedBy: "Real words").count, 2, "the words are there once")
        let paper = colour(try open(result).page(at: 1)!, 380, 5)
        XCTAssertEqual(paper.red, 0.11, accuracy: 0.03); XCTAssertEqual(paper.blue, 0.11, accuracy: 0.03)
        keep(result, "dark")
    }

    func testColourOfThePages() throws {
        let file = try save(makePDF(pages: ["Real words"]), "a.pdf")
        for (choice, shade) in [("black", 0.0), ("dark", 0.11), ("grey", 0.2)] {
            let result = try output(file, option: "dark", settings: ["dark-pdf/paper": choice]).url, paper = colour(try open(result).page(at: 0)!, 380, 5)
            XCTAssertEqual(paper.red, shade, accuracy: 0.03, choice); XCTAssertEqual(paper.blue, shade, accuracy: 0.03, choice)
            keep(result, "dark-\(choice)")
        }
    }

    func testColoursStayAndOnlyTheBrightnessTurns() throws {
        let file = try save(draw { context in
            self.fill(context, 0, 0, 0, CGRect(x: 20, y: 20, width: 50, height: 50))
            self.fill(context, 0.1, 0.3, 0.9, CGRect(x: 120, y: 20, width: 50, height: 50))
            self.fill(context, 1, 1, 0.6, CGRect(x: 220, y: 20, width: 50, height: 50))
        }, "c.pdf")
        let page = try open(convert(file)).page(at: 0)!
        let black = colour(page, 40, 40), blue = colour(page, 140, 40), yellow = colour(page, 240, 40)
        XCTAssertGreaterThan(black.green, 0.85)
        XCTAssertGreaterThan(blue.blue, blue.red + 0.1); XCTAssertGreaterThan(blue.green, 0.6)
        XCTAssertLessThan(yellow.green, 0.35); XCTAssertGreaterThan(yellow.green, yellow.blue)
    }

    func testPhotosKeepTheirColoursAndDrawingsDont() throws {
        let photo = grainyPicture(200)
        let drawing = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        fill(drawing, 1, 1, 1, CGRect(x: 0, y: 0, width: 200, height: 200)); fill(drawing, 0, 0, 0, CGRect(x: 80, y: 0, width: 40, height: 200))
        for turned in [0, 90] {
            let source = PDFDocument(data: draw { context in
                context.draw(photo, in: CGRect(x: 20, y: 100, width: 150, height: 150))
                context.draw(drawing.makeImage()!, in: CGRect(x: 220, y: 100, width: 150, height: 150))
                // Only a small part of this one can be seen.
                context.saveGState(); context.clip(to: CGRect(x: 20, y: 20, width: 40, height: 40)); context.draw(photo, in: CGRect(x: 0, y: 0, width: 400, height: 90)); context.restoreGState()
            })!
            source.page(at: 0)!.rotation = turned
            let file = try save(XCTUnwrap(source.dataRepresentation()), "p\(turned).pdf")
            let before = source.page(at: 0)!, after = try open(convert(file)).page(at: 0)!
            func place(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat) { turned == 0 ? (x, y) : (y, 400 - x - 6) }
            for (x, y) in [(CGFloat(60), CGFloat(140)), (120, 200), (35, 35)] {
                let (x, y) = place(x, y), old = colour(before, x, y), new = colour(after, x, y)
                XCTAssertEqual(old.red, new.red, accuracy: 0.05); XCTAssertEqual(old.green, new.green, accuracy: 0.05); XCTAssertEqual(old.blue, new.blue, accuracy: 0.05)
            }
            for (x, y) in [(CGFloat(230), CGFloat(150)), (300, 40)] { let (x, y) = place(x, y); XCTAssertLessThan(colour(after, x, y).red, 0.2, "\(turned): \(x), \(y)") }
        }
    }

    func testDarkPagesStay() throws {
        let dark = draw { self.fill($0, 0.1, 0.1, 0.15, CGRect(x: 0, y: 0, width: 400, height: 300)) }
        expectFailure(.nothingToDarken, try save(dark, "night.pdf"))
        let both = PDFDocument(data: dark)!
        both.insert(PDFDocument(data: makePDF(pages: ["Light"]))!.page(at: 0)!, at: 1)
        let output = try output(save(XCTUnwrap(both.dataRepresentation()), "both.pdf"))
        XCTAssertTrue(try XCTUnwrap(output.note).hasPrefix("1 page was dark already"))
        let result = try open(output.url)
        XCTAssertLessThan(colour(result.page(at: 0)!, 200, 100).red, 0.15)
        XCTAssertLessThan(colour(result.page(at: 1)!, 380, 5).red, 0.15)
    }

    func testScannedPage() throws {
        let sheet = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        fill(sheet, 0.95, 0.94, 0.9, CGRect(x: 0, y: 0, width: 400, height: 300)); fill(sheet, 0.1, 0.1, 0.1, CGRect(x: 50, y: 50, width: 100, height: 20))
        let output = try output(save(draw { $0.draw(sheet.makeImage()!, in: CGRect(x: 0, y: 0, width: 400, height: 300)) }, "scan.pdf"))
        XCTAssertTrue(try XCTUnwrap(output.note).contains("scanned"))
        let page = try open(output.url).page(at: 0)!
        XCTAssertLessThan(colour(page, 300, 200).red, 0.3); XCTAssertGreaterThan(colour(page, 90, 56).red, 0.7)
    }

    func testLinksNotesAndContentsStay() throws {
        let made = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["One", "Two", "Three"]))), source = PDFDocument()
        for index in 0..<3 { source.insert(made.page(at: index)!.copy() as! PDFPage, at: index) }
        let link = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 80, height: 20), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: source.page(at: 2)!, at: CGPoint(x: 0, y: 200)))
        let web = PDFAnnotation(bounds: CGRect(x: 120, y: 20, width: 80, height: 20), forType: .link, withProperties: nil)
        web.url = URL(string: "https://example.com/a")
        let note = PDFAnnotation(bounds: CGRect(x: 20, y: 60, width: 150, height: 30), forType: .freeText, withProperties: nil)
        note.contents = "Remember this"; note.fontColor = .black; note.color = .clear
        [link, web, note].forEach { source.page(at: 0)!.addAnnotation($0) }
        let root = PDFOutline(), chapter = PDFOutline()
        chapter.label = "Third"; chapter.destination = PDFDestination(page: source.page(at: 2)!, at: .zero)
        root.insertChild(chapter, at: 0); source.outlineRoot = root
        let result = try open(convert(save(XCTUnwrap(source.dataRepresentation()), "linked.pdf")))
        let page = result.page(at: 0)!, notes = page.annotations
        XCTAssertEqual(notes.filter { $0.type == "Link" }.compactMap { ($0.action as? PDFActionGoTo)?.destination.page }.map { result.index(for: $0) }, [2])
        XCTAssertEqual(notes.compactMap { ($0.action as? PDFActionURL)?.url ?? $0.url }.map(\.absoluteString), ["https://example.com/a"])
        XCTAssertEqual(notes.filter { $0.type == "FreeText" }.count, 1)
        XCTAssertGreaterThan(colour(page, 160, 64).red, 0.9, "black words of a note need light behind them")
        XCTAssertEqual(result.outlineRoot?.child(at: 0)?.destination?.page.map { result.index(for: $0) }, 2)
    }

    func testStoppingLeavesNothing() throws {
        try checkStoppingLeavesNothing([save(makePDF(pages: (1...300).map { "Page \($0)" }), "long.pdf")])
    }

    func testBadFiles() throws { try checkBadPDFsAreRejected() }
}
