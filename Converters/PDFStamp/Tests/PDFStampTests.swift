import ConverterCore
import TestKit
import PDFKit
import XCTest
@testable import PDFStampConverter

final class PDFStampTests: ConverterTestCase {
    override var converters: [any Converter] { PDFStampConverter.converters }

    private func open(_ url: URL) throws -> PDFDocument { try XCTUnwrap(PDFDocument(url: url)) }

    /// Darkness of a part of the page as shown, from 0 to 1.
    private func ink(_ page: PDFPage, _ area: CGRect) -> CGFloat {
        let width = Int(area.width), height = Int(area.height)
        var pixels = [UInt8](repeating: 255, count: width * height)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.translateBy(x: -area.minX, y: -area.minY)
        page.draw(with: .cropBox, to: context)
        return pixels.reduce(0) { $0 + CGFloat(255 - Int($1)) } / 255 / CGFloat(pixels.count)
    }

    func testNumbersOnEveryPage() throws {
        let result = try convert(save(makePDF(pages: (1...12).map { "Words \($0)a" }), "a.pdf"), option: "page-numbers")
        XCTAssertEqual(result.lastPathComponent, "a numbered.pdf")
        let document = try open(result)
        for index in 0..<12 {
            let page = document.page(at: index)!, lines = page.string!.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            XCTAssertTrue(lines.contains("\(index + 1)"), "\(lines)")
            XCTAssertTrue(lines.contains("Words \(index + 1)a"), "\(lines)")
            XCTAssertGreaterThan(ink(page, CGRect(x: 190, y: 5, width: 20, height: 20)), 0.003)
        }
    }

    func testNumberSettings() throws {
        let file = try save(makePDF(pages: (1...12).map { "Words \($0)a" }), "a.pdf")
        func numbered(_ settings: [String: String]) throws -> PDFDocument {
            try open(output(file, option: "page-numbers", settings: Dictionary(uniqueKeysWithValues: settings.map { ("pdf-page-numbers/\($0)", $1) })).url)
        }
        let spots = ["centre": CGRect(x: 190, y: 5, width: 20, height: 20), "right": CGRect(x: 350, y: 5, width: 40, height: 20), "top": CGRect(x: 350, y: 275, width: 40, height: 20)]
        for choice in spots.keys {
            let page = try numbered(["place": choice]).page(at: 3)!
            for (name, area) in spots { XCTAssertEqual(ink(page, area) > 0.002, name == choice, "\(choice): \(name)") }
        }
        let cover = try numbered(["first": "off", "style": "total", "place": "right"])
        XCTAssertFalse(cover.page(at: 0)!.string!.contains("of 12"))
        XCTAssertTrue(cover.page(at: 1)!.string!.contains("2 of 12")); XCTAssertTrue(cover.page(at: 11)!.string!.contains("12 of 12"))
        XCTAssertLessThan(ink(cover.page(at: 11)!, CGRect(x: 396, y: 0, width: 4, height: 30)), 0.001, "it reaches the edge")
        let single = try save(makePDF(pages: ["Alone"]), "b.pdf")
        XCTAssertTrue(try text(output(single, option: "page-numbers", settings: ["pdf-page-numbers/first": "off"]).url).contains("1"), "there is nothing but the first page")
    }

    func testWatermarkSettings() throws {
        let file = try save(makePDF(pages: [""]), "a.pdf")
        func mark(_ strength: String, _ colour: String) throws -> PDFPage {
            let job = Job(text: "Draft")
            job.settings = ["pdf-watermark/strength": strength, "pdf-watermark/colour": colour]
            return try open(run([file], option: "watermark", job: job)[0].outcome.get().url).page(at: 0)!
        }
        let middle = CGRect(x: 100, y: 75, width: 200, height: 150)
        let inks = try ["light", "standard", "strong"].map { ink(try mark($0, "grey"), middle) }
        XCTAssertGreaterThan(inks[0], 0.002); XCTAssertGreaterThan(inks[1], inks[0] * 1.5); XCTAssertGreaterThan(inks[2], inks[1] * 1.4)
        for colour in ["red", "blue"] {
            let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(mark("strong", colour).thumbnail(of: CGSize(width: 400, height: 300), for: .mediaBox).tiffRepresentation)))
            var red = 0.0, blue = 0.0
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) { for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                let found = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                red += found.redComponent; blue += found.blueComponent
            } }
            XCTAssertEqual(red > blue, colour == "red", colour)
        }
    }

    func testTurnedAndCroppedPages() throws {
        for turned in [0, 90, 180, 270] {
            let source = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["Words"])))
            let page = source.page(at: 0)!
            page.setBounds(CGRect(x: 50, y: 30, width: 300, height: 260), for: .cropBox)
            page.rotation = turned
            let file = try save(XCTUnwrap(source.dataRepresentation()), "t\(turned).pdf")
            let new = try open(convert(file, option: "page-numbers")).page(at: 0)!
            XCTAssertEqual(new.rotation, turned)
            XCTAssertEqual(new.bounds(for: .cropBox), page.bounds(for: .cropBox))
            let size = PageView(new).size, middle = CGRect(x: size.width / 2 - 12, y: 4, width: 24, height: 18)
            XCTAssertGreaterThan(ink(new, middle), ink(page, middle) + 0.002, "turned \(turned)")
        }
    }

    func testAvoidsWhatIsThereAndShowsOnDark() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(gray: 0.1, alpha: 1); context.fill(box)
        context.setFillColor(gray: 0.9, alpha: 1); context.fill(CGRect(x: 195, y: 0, width: 10, height: 30))
        context.endPDFPage(); context.closePDF()
        let page = try open(convert(save(data as Data, "dark.pdf"), option: "page-numbers")).page(at: 0)!
        XCTAssertLessThan(ink(page, CGRect(x: 360, y: 5, width: 30, height: 20)), 0.895)  // White digits, bottom right.
    }

    func testLinksNotesAndContentsStay() throws {
        let source = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["One", "Two", "Three"])))
        let copy = PDFDocument()
        for index in 0..<3 { copy.insert(source.page(at: index)!.copy() as! PDFPage, at: index) }
        let link = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 80, height: 20), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: copy.page(at: 2)!, at: CGPoint(x: 0, y: 200)))
        let note = PDFAnnotation(bounds: CGRect(x: 20, y: 60, width: 150, height: 30), forType: .freeText, withProperties: nil)
        note.contents = "Remember this"
        copy.page(at: 0)!.addAnnotation(link); copy.page(at: 0)!.addAnnotation(note)
        let root = PDFOutline(), chapter = PDFOutline()
        chapter.label = "Third"; chapter.destination = PDFDestination(page: copy.page(at: 2)!, at: .zero)
        root.insertChild(chapter, at: 0); copy.outlineRoot = root
        let file = try save(XCTUnwrap(copy.dataRepresentation()), "linked.pdf")
        for option in ["page-numbers", "watermark"] {
            let result = try open(convert(file, option: option, text: option == "watermark" ? "Draft" : nil))
            let notes = result.page(at: 0)!.annotations
            XCTAssertEqual(notes.filter { $0.type == "Link" }.compactMap { ($0.action as? PDFActionGoTo)?.destination.page ?? $0.destination?.page }.map { result.index(for: $0) }, [2])
            XCTAssertEqual(notes.filter { $0.type == "FreeText" }.count, 1)
            // It is still a note, not also printed into the page underneath.
            notes.forEach { result.page(at: 0)!.removeAnnotation($0) }
            XCTAssertLessThan(ink(result.page(at: 0)!, CGRect(x: 20, y: 60, width: 60, height: 30)), option == "watermark" ? 0.15 : 0.001)
            XCTAssertEqual(result.outlineRoot?.child(at: 0)?.label, "Third")
            XCTAssertEqual(result.outlineRoot?.child(at: 0)?.destination?.page.map { result.index(for: $0) }, 2)
        }
    }

    func testWatermark() throws {
        let file = try save(makePDF(pages: ["Real words", "More"]), "a.pdf")
        XCTAssertNotNil(try question([file], option: "watermark")?.text)
        let result = try convert(file, option: "watermark", text: "Do not copy 🍊")
        XCTAssertEqual(result.lastPathComponent, "a watermarked.pdf")
        let document = try open(result)
        for index in 0..<2 {
            let darkness = ink(document.page(at: index)!, CGRect(x: 100, y: 75, width: 200, height: 150))
            XCTAssertGreaterThan(darkness, 0.005); XCTAssertLessThan(darkness, 0.2)
        }
        XCTAssertTrue(try text(result).contains("Real words"))
        XCTAssertFalse(try text(result).contains("copy"), "the watermark gets in the way of searching")
        keep(result, "watermark")
        expectFailure(.noTextTyped, file, option: "watermark")
        // The longest text allowed still fits on the page.
        let long = try open(convert(file, option: "watermark", text: String(repeating: "word ", count: 39) + "end")).page(at: 0)!
        XCTAssertLessThan(ink(long, CGRect(x: 0, y: 0, width: 20, height: 20)), 0.001)
    }

    func testStoppingLeavesNothing() throws {
        let file = try save(makePDF(pages: (1...300).map { "Page \($0)" }), "long.pdf")
        try checkStoppingLeavesNothing([file], option: "page-numbers")
    }

    func testBadFiles() throws {
        try checkBadPDFsAreRejected(option: "page-numbers")
    }
}
