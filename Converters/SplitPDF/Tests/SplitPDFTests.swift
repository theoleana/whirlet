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

    func testSeveralPagesInEachFile() throws {
        let source = try save(makePDF(pages: (1...11).map { "Page number \($0)" }), "report.pdf")
        for (every, names) in [("2", ["01-02", "03-04", "05-06", "07-08", "09-10"]), ("5", ["01-05", "06-10"]), ("10", ["01-10"])] {
            let result = try output(source, option: "split", settings: ["split-pdf/every": every]), files = try contents(result)
            XCTAssertEqual(files, ["report page 11.pdf"] + names.map { "report pages \($0).pdf" }, every)
            let all = try (files.dropFirst() + files.prefix(1)).map { try text(result.url.appendingPathComponent($0)) }.joined(separator: "\n")
            XCTAssertEqual(all.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }, (1...11).map { "Page number \($0)" }, every)
        }
        let short = try save(makePDF(pages: ["a", "b", "c", "d", "e"]), "short.pdf")
        XCTAssertThrowsError(try output(short, option: "split", settings: ["split-pdf/every": "5"])) { XCTAssertEqual($0 as? ConversionError, .fitsInOne(5)) }
    }

    func testOnePageCannotBeSplit() throws { expectFailure(.onlyOnePage, try save(makePDF(pages: ["one"]), "single.pdf")) }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected() }
}
