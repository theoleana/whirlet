import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import BlackOutConverter

final class BlackOutTests: ConverterTestCase {
    override var converters: [any Converter] { BlackOutConverter.converters }

    private func blackOut(_ file: URL, _ areas: [PageArea]) throws -> Output {
        try output(file, areas: areas)
    }

    /// Everything in a PDF, with its streams unpacked: what someone could dig out with other tools.
    private func insides(_ data: Data) throws -> String {
        let document = try XCTUnwrap(CGPDFDocument(XCTUnwrap(CGDataProvider(data: data as CFData))))
        var found = String(decoding: data, as: UTF8.self), seen = Set<OpaquePointer>()
        func look(_ object: CGPDFObjectRef, _ depth: Int) {
            guard depth < 40 else { return }
            switch CGPDFObjectGetType(object) {
            case .dictionary:
                var value: CGPDFDictionaryRef?
                if CGPDFObjectGetValue(object, .dictionary, &value), let value { look(inside: value, depth) }
            case .array:
                var value: CGPDFArrayRef?
                guard CGPDFObjectGetValue(object, .array, &value), let value else { return }
                for index in 0..<CGPDFArrayGetCount(value) {
                    var item: CGPDFObjectRef?
                    if CGPDFArrayGetObject(value, index, &item), let item { look(item, depth + 1) }
                }
            case .stream:
                var value: CGPDFStreamRef?, format = CGPDFDataFormat.raw
                guard CGPDFObjectGetValue(object, .stream, &value), let value, seen.insert(value).inserted else { return }
                if let data = CGPDFStreamCopyData(value, &format) { found += "\n" + String(decoding: data as Data, as: UTF8.self) }
                if let dictionary = CGPDFStreamGetDictionary(value) { look(inside: dictionary, depth) }
            case .string:
                var value: CGPDFStringRef?
                if CGPDFObjectGetValue(object, .string, &value), let value, let text = CGPDFStringCopyTextString(value) { found += "\n" + (text as String) }
            default: break
            }
        }
        func look(inside dictionary: CGPDFDictionaryRef, _ depth: Int) {
            guard seen.insert(dictionary).inserted else { return }
            CGPDFDictionaryApplyBlock(dictionary, { _, value, _ in look(value, depth + 1); return true }, nil)
        }
        look(inside: try XCTUnwrap(document.catalog), 0)
        if let info = document.info { look(inside: info, 0) }
        withExtendedLifetime(document) {}
        return found
    }

    /// The colour at a place in fractions from the top left.
    private func shade(_ page: PDFPage, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let size = CoveredPage.shownSize(page)
        let picture = NSBitmapImageRep(data: page.thumbnail(of: CGSize(width: size.width * 2, height: size.height * 2), for: .cropBox).tiffRepresentation!)!
        return picture.colorAt(x: Int(x * CGFloat(picture.pixelsWide)), y: Int(y * CGFloat(picture.pixelsHigh)))!.usingColorSpace(.deviceGray)!.whiteComponent
    }

    func testWhatIsCoveredIsGone() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["Account 99887766", "Public page"])))
        let page = document.page(at: 0)!
        let note = PDFAnnotation(bounds: CGRect(x: 20, y: 100, width: 30, height: 30), forType: .text, withProperties: nil)
        note.contents = "note 99887766"
        let field = PDFAnnotation(bounds: CGRect(x: 20, y: 150, width: 200, height: 30), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text; field.fieldName = "account"; field.widgetStringValue = "field 99887766"
        let link = PDFAnnotation(bounds: CGRect(x: 20, y: 50, width: 90, height: 20), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.com/99887766")
        for item in [note, field, link] { page.addAnnotation(item) }
        let second = PDFAnnotation(bounds: CGRect(x: 20, y: 50, width: 90, height: 20), forType: .link, withProperties: nil)
        second.url = URL(string: "https://example.com/account%2099887766")
        let good = PDFAnnotation(bounds: CGRect(x: 120, y: 50, width: 90, height: 20), forType: .link, withProperties: nil)
        good.url = URL(string: "https://example.com/fine")
        [second, good].forEach(document.page(at: 1)!.addAnnotation)
        let root = PDFOutline(), chapter = PDFOutline()
        chapter.label = "Chapter 99887766"; chapter.destination = PDFDestination(page: page, at: .zero)
        root.insertChild(chapter, at: 0); document.outlineRoot = root
        document.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Title 99887766", PDFDocumentAttribute.keywordsAttribute: ["99887766"]]
        let file = try save(XCTUnwrap(document.dataRepresentation()), "a.pdf")
        XCTAssertTrue(try insides(Data(contentsOf: file)).contains("99887766"))

        let output = try blackOut(file, [PageArea(index: 0, rect: CGRect(x: 0, y: 0, width: 0.8, height: 0.2))])
        XCTAssertEqual(output.url.lastPathComponent, "a blacked out.pdf")
        XCTAssertEqual(output.note, "Page 1 is now a picture")
        let data = try Data(contentsOf: output.url), inside = try insides(data), result = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertFalse(inside.contains("99887766"))
        XCTAssertFalse(inside.contains("Account"))
        XCTAssertEqual(result.page(at: 0)?.string ?? "", "")
        XCTAssertEqual(result.page(at: 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), "Public page")
        XCTAssertEqual(result.page(at: 1)?.annotations.compactMap { ($0.action as? PDFActionURL)?.url?.absoluteString }, ["https://example.com/fine"])
        XCTAssertNil(result.outlineRoot)
        XCTAssertEqual(result.page(at: 0)!.bounds(for: .mediaBox).size, CGSize(width: 400, height: 300))
        XCTAssertLessThan(shade(result.page(at: 0)!, 0.4, 0.1), 0.1)
        XCTAssertGreaterThan(shade(result.page(at: 0)!, 0.9, 0.1), 0.9)
        XCTAssertGreaterThan(shade(result.page(at: 0)!, 0.4, 0.25), 0.9)
    }

    /// Pages often share one list of fonts and pictures. The other page must not bring along what the covered one used.
    func testNothingComesBackThroughSharedParts() throws {
        func stream(_ entries: String, _ text: String) -> String { "<<\(entries)/Length \(text.utf8.count)>>\nstream\n\(text)\nendstream" }
        let objects = ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R 4 0 R]/Count 2>>",
            "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Resources 7 0 R/Contents 5 0 R>>", "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Resources 7 0 R/Contents 6 0 R>>",
            stream("", "/Fm1 Do"), stream("", "BT /F1 20 Tf 20 20 Td (Public) Tj ET"), "<</Font<</F1 8 0 R>>/XObject<</Fm1 9 0 R>>>>", "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
            stream("/Type/XObject/Subtype/Form/BBox[0 0 300 300]/Resources<</Font<</F1 8 0 R>>>>", "BT /F1 20 Tf 20 200 Td (HIDEME) Tj ET")]
        let file = try save(rawPDF(objects), "shared.pdf")
        XCTAssertTrue(try insides(Data(contentsOf: file)).contains("HIDEME"))
        let inside = try insides(Data(contentsOf: blackOut(file, [PageArea(index: 0, rect: CGRect(x: 0, y: 0, width: 1, height: 0.5))]).url))
        XCTAssertFalse(inside.contains("HIDEME"))
        XCTAssertTrue(inside.contains("Public"))
    }

    func testTurnedAndCroppedPages() throws {
        for turn in [90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["A secret"]))), page = document.page(at: 0)!
            page.setBounds(CGRect(x: 10, y: 50, width: 380, height: 240), for: .cropBox)
            page.rotation = turn
            let file = try save(XCTUnwrap(document.dataRepresentation()), "turned \(turn).pdf")
            let result = try XCTUnwrap(PDFDocument(url: blackOut(file, [PageArea(index: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.25))]).url)).page(at: 0)!
            XCTAssertEqual(result.bounds(for: .mediaBox).size, turn == 180 ? CGSize(width: 380, height: 240) : CGSize(width: 240, height: 380))
            XCTAssertLessThan(shade(result, 0.25, 0.12), 0.1, "\(turn)")
            XCTAssertGreaterThan(shade(result, 0.6, 0.6), 0.9, "\(turn)")
        }
    }

    func testSaysWhereElseTheWordsAre() throws {
        let file = try save(makePDF(pages: ["Jane Example", "Nothing", "Dear jane example"]), "Jane Example.pdf")
        let note = try XCTUnwrap(blackOut(file, [PageArea(index: 0, rect: CGRect(x: 0, y: 0, width: 1, height: 0.2))]).note)
        XCTAssertEqual(note, "Page 1 is now a picture. Covered words are still on page 3. Covered words are still in the file's name")
    }

    func testSaysWhenTheSamePageStillHasThem() throws {
        let file = try save(makePDF(pages: ["Peter Example and Peter"], size: CGSize(width: 600, height: 300)), "a.pdf")
        let note = try XCTUnwrap(blackOut(file, [PageArea(index: 0, rect: CGRect(x: 0, y: 0, width: 0.13, height: 0.2))]).note)
        XCTAssertEqual(note, "Page 1 is now a picture. Covered words are still on page 1")
    }

    func testTheCheckNoticesLeftovers() throws {
        let box = [0: [CGRect(x: 0, y: 0, width: 1, height: 0.2)]]
        XCTAssertThrowsError(try Check.isClean(makePDF(pages: ["Secret"]), boxes: box, pageCount: 1)) { XCTAssertEqual($0 as? ConversionError, .notClean) }
        XCTAssertThrowsError(try Check.isClean(makePDF(pages: [""]), boxes: box, pageCount: 1)) { XCTAssertEqual($0 as? ConversionError, .notClean) }
    }

    func testAttachmentsAreGone() throws {
        func stream(_ entries: String, _ text: String) -> String { "<<\(entries)/Length \(text.utf8.count)>>\nstream\n\(text)\nendstream" }
        let file = try save(rawPDF(["<</Type/Catalog/Pages 2 0 R/Names<</EmbeddedFiles<</Names[(list) 6 0 R]>>>>>>", "<</Type/Pages/Kids[3 0 R 8 0 R]/Count 2>>",
            "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>/Annots[9 0 R]>>", stream("", "BT /F1 20 Tf 20 250 Td (Cover) Tj ET"),
            "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>", "<</Type/Filespec/F(HIDENAME.txt)/EF<</F 7 0 R>>>>", stream("/Type/EmbeddedFile", "HIDEFILE"),
            "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Annots[10 0 R]>>", "<</Type/Annot/Subtype/FileAttachment/Rect[20 20 40 40]/FS 6 0 R/Contents(HIDENOTE)>>",
            "<</Type/Annot/Subtype/FileAttachment/Rect[20 20 40 40]/FS 6 0 R/Contents(HIDENOTE)>>"]), "attached.pdf")
        let before = try insides(Data(contentsOf: file))
        let after = try insides(Data(contentsOf: blackOut(file, [PageArea(index: 0, rect: CGRect(x: 0, y: 0, width: 1, height: 0.3))]).url))
        for word in ["HIDENAME", "HIDEFILE", "HIDENOTE"] {
            XCTAssertTrue(before.contains(word), word)
            XCTAssertFalse(after.contains(word), word)
        }
    }

    /// The hidden outline for screen readers, here with one part that spans both pages.
    func testHiddenTagsAreGone() throws {
        func stream(_ text: String) -> String { "<</Length \(text.utf8.count)>>\nstream\n\(text)\nendstream" }
        let page = "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/StructParents 0/Resources<</Font<</F1 5 0 R>>>>/Contents"
        let file = try save(rawPDF(["<</Type/Catalog/Pages 2 0 R/MarkInfo<</Marked true>>/StructTreeRoot 8 0 R>>", "<</Type/Pages/Kids[3 0 R 6 0 R]/Count 2>>",
            page + " 4 0 R>>", stream("/P <</MCID 0>> BDC BT /F1 20 Tf 20 250 Td (Cover) Tj ET EMC"), "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
            page.replacingOccurrences(of: "StructParents 0", with: "StructParents 1") + " 7 0 R>>", stream("/P <</MCID 0>> BDC BT /F1 20 Tf 20 250 Td (Public) Tj ET EMC"),
            "<</Type/StructTreeRoot/K 9 0 R/ParentTree<</Nums[0 [9 0 R] 1 [9 0 R]]>>>>",
            "<</Type/StructElem/S/P/P 8 0 R/ActualText(HIDETAG)/Alt(HIDEALT)/K[<</Type/MCR/Pg 3 0 R/MCID 0>> <</Type/MCR/Pg 6 0 R/MCID 0>>]>>"]), "tagged.pdf")
        XCTAssertTrue(try insides(Data(contentsOf: file)).contains("HIDETAG"))
        let url = try blackOut(file, [PageArea(index: 0, rect: CGRect(x: 0, y: 0, width: 1, height: 0.3))]).url, inside = try insides(Data(contentsOf: url))
        for word in ["HIDETAG", "HIDEALT", "StructElem"] { XCTAssertFalse(inside.contains(word), word) }
        XCTAssertEqual(try text(url).trimmingCharacters(in: .whitespacesAndNewlines), "Public")
    }

    func testRefusedBeforeTheWindowOpens() throws {
        let good = try save(makePDF(pages: ["A"]), "a.pdf"), locked = try save(makePDF(pages: ["A"], password: "hunter"), "locked.pdf")
        XCTAssertEqual(try BlackOut().input(for: [good])?.areas?.file, good)
        for (files, error) in [([good, good], ConversionError.oneAtATime), ([locked], .passwordProtected)] {
            XCTAssertThrowsError(try BlackOut().input(for: files)) { XCTAssertEqual($0 as? ConversionError, error) }
        }
    }

    func testChangedFileAndStopping() throws {
        let file = try save(makePDF(pages: ["A"]), "a.pdf"), whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertThrowsError(try BlackOut().convert(file, job: Job(areas: [PageArea(index: 1, rect: whole)]))) { XCTAssertEqual($0 as? ConversionError, .badAreas) }
        let job = Job(areas: [PageArea(index: 0, rect: whole)])
        job.cancel()
        XCTAssertThrowsError(try BlackOut().convert(file, job: job)) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertEqual(try names, ["a.pdf"])
    }

    /// A PDF written by hand. The first object is the catalog.
    private func rawPDF(_ objects: [String]) -> Data {
        var pdf = "%PDF-1.4\n", places: [Int] = []
        for (index, object) in objects.enumerated() { places.append(pdf.utf8.count); pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n" }
        let table = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + places.map { String(format: "%010d 00000 n \n", $0) }.joined() + "trailer\n<</Size \(objects.count + 1)/Root 1 0 R>>\nstartxref\n\(table)\n%%EOF\n"
        return Data(pdf.utf8)
    }
}
