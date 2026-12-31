import ConverterCore
import TestKit
import ImageIO
import PDFKit
import XCTest
@testable import MergeToPDFConverter

final class MergeToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { MergeToPDFConverter.converters }

    func testMergeUsesNameOrderAndMixesPicturesWithPDFs() throws {
        let ten = try save(makePDF(pages: ["ten"]), "page 10.pdf")
        let two = try save(makePDF(pages: ["two-a", "two-b"]), "page 2.pdf")
        let bad = try write("junk", "page 3.pdf")
        let image = folder.appendingPathComponent("page 1.png")
        let destination = CGImageDestinationCreateWithURL(image as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, grainyPicture(40), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        try Data("mine".utf8).write(to: folder.appendingPathComponent("Merged.pdf"))

        let results = run([ten, bad, two, image])
        let merged = try results[0].outcome.get().url
        XCTAssertEqual(merged.lastPathComponent, "Merged 2.pdf")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Merged.pdf"), encoding: .utf8), "mine")
        let document = try XCTUnwrap(PDFDocument(url: merged))
        let pages = (0..<document.pageCount).map { document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        XCTAssertEqual(pages, ["", "two-a", "two-b", "ten"])
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(Feedback(converters[0].info.option, combines: true, files: 4, results: results).title, "Merged 3 of 4 files into Merged 2.pdf")

        let few = run([bad, two])
        XCTAssertEqual(few.compactMap { try? $0.outcome.get() }, [])
        XCTAssertEqual(few.count, 2)
    }

    func testPageSizeForPhotos() throws {
        let image = folder.appendingPathComponent("a.png"), destination = CGImageDestinationCreateWithURL(image as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, grainyPicture(40), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let job = Job()
        job.settings = ["merge-to-pdf/paper": "a4"]
        let merged = try run([image, save(makePDF(pages: ["b"]), "b.pdf")], job: job)[0].outcome.get().url, document = try XCTUnwrap(PDFDocument(url: merged))
        XCTAssertEqual(document.page(at: 0)!.bounds(for: .mediaBox).height, 841.89, accuracy: 0.1)
        XCTAssertEqual(document.page(at: 1)!.bounds(for: .mediaBox).size, CGSize(width: 400, height: 300), "pages of PDFs stay as they are")
    }

    func testMergeOrderIsByNameLikeFinder() {
        let files = ["page 10.pdf", "Page 2.pdf", "page 1.pdf"].map { URL(fileURLWithPath: "/x/\($0)") }
        XCTAssertEqual(MergeToPDF.order(files).map(\.lastPathComponent), ["page 1.pdf", "Page 2.pdf", "page 10.pdf"])
    }

    func testLockedPDFIsLeftOut() throws {
        let locked = try save(makePDF(pages: ["secret"], password: "x"), "c.pdf")
        let files = [try save(makePDF(pages: ["a"]), "a.pdf"), try save(makePDF(pages: ["b"]), "b.pdf"), locked]
        let results = run(files)
        XCTAssertEqual(PDFDocument(url: try results[0].outcome.get().url)?.pageCount, 2)
        XCTAssertThrowsError(try results[1].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .passwordProtected) }
    }
}
