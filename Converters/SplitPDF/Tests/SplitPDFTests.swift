import ConverterCore
import TestKit
import PDFKit
import XCTest
@testable import SplitPDFConverter

final class SplitPDFTests: ConverterTestCase {
    override var converters: [any Converter] { SplitPDFConverter.converters }

    func testSplitIntoANewFolder() throws {
        let source = try save(makePDF(pages: (1...11).map { "Page number \($0)" }), "report.pdf")
        let result = try output(source)
        XCTAssertEqual(result.url.lastPathComponent, "report pages")
        XCTAssertEqual(result.fileCount, 11)
        XCTAssertEqual(try contents(result).first, "report page 01.pdf")
        XCTAssertEqual(try contents(result).last, "report page 11.pdf")
        let second = result.url.appendingPathComponent("report page 02.pdf")
        XCTAssertEqual(PDFDocument(url: second)?.pageCount, 1)
        XCTAssertEqual(try text(second).trimmingCharacters(in: .whitespacesAndNewlines), "Page number 2")
        // Again: a second folder, the first left alone.
        XCTAssertEqual(try output(source).url.lastPathComponent, "report pages 2")
        XCTAssertEqual(try contents(result).count, 11)
    }

    func testOnePageCannotBeSplit() throws { expectFailure(.onlyOnePage, try save(makePDF(pages: ["one"]), "single.pdf")) }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected() }
}
