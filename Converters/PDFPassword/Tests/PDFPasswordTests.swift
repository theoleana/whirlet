import ConverterCore
import TestKit
import XCTest
@testable import PDFPasswordConverter

final class PDFPasswordTests: ConverterTestCase {
    override var converters: [any Converter] { PDFPasswordConverter.converters }

    // `convert` also checks that the original stays byte-identical.
    func testConverts() throws {
        let result = try convert(write("hello", "a.pdf-password-input"))
        XCTAssertEqual(try String(contentsOf: result, encoding: .utf8), "hello")
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.txt")
        XCTAssertEqual(try convert(write("hello", "a.pdf-password-input")).lastPathComponent, "a 2.txt")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        expectFailure(.empty, try save(Data(), "empty.pdf-password-input"))
        XCTAssertEqual(try names, ["empty.pdf-password-input"])
    }
}
