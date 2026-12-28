import ConverterCore
import TestKit
import XCTest
@testable import PDFToDocumentConverter

final class PDFToDocumentTests: ConverterTestCase {
    override var converters: [any Converter] { PDFToDocumentConverter.converters }

    // `convert` also checks that the original stays byte-identical.
    func testConverts() throws {
        let result = try convert(write("hello", "a.pdf-to-document-input"))
        XCTAssertEqual(try String(contentsOf: result, encoding: .utf8), "hello")
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.txt")
        XCTAssertEqual(try convert(write("hello", "a.pdf-to-document-input")).lastPathComponent, "a 2.txt")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        expectFailure(.empty, try save(Data(), "empty.pdf-to-document-input"))
        XCTAssertEqual(try names, ["empty.pdf-to-document-input"])
    }
}
