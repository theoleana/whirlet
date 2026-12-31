import ConverterCore
import TestKit
import XCTest
@testable import PDFToTextConverter

final class PDFToTextTests: ConverterTestCase {
    override var converters: [any Converter] { PDFToTextConverter.converters }

    func testExtractText() throws {
        let source = try save(makePDF(pages: ["Héllo there", "Second page"]), "a.pdf")
        let result = try output(source)
        XCTAssertEqual(result.url.lastPathComponent, "a.txt")
        XCTAssertEqual(try String(contentsOf: result.url, encoding: .utf8), "Héllo there\n\nSecond page\n")
        expectFailure(.noText, try save(makePDF(pages: [""], picture: grainyPicture(50)), "scan.pdf"))
    }

    func testMarkedPages() throws {
        let result = try output(save(makePDF(pages: ["One", "", "Three"]), "a.pdf"), option: "text", settings: ["pdf-to-text/pages": "marked"])
        XCTAssertEqual(try String(contentsOf: result.url, encoding: .utf8), "— Page 1 —\n\nOne\n\n— Page 3 —\n\nThree\n")
        XCTAssertThrowsError(try output(save(makePDF(pages: [""]), "b.pdf"), option: "text", settings: ["pdf-to-text/pages": "marked"]))
    }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected() }
}
