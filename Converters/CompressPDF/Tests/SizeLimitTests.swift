import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import CompressPDFConverter

final class SizeLimitTests: ConverterTestCase {
    private func size(_ url: URL) throws -> Int { try Data(contentsOf: url).count }

    func testFitsUnderTheLimitWithTheBestQuality() throws {
        let data = makePDF(pages: ["Still real text", "Page two"], picture: grainyPicture(1800))
        let source = try save(data, "big.pdf")
        let document = try XCTUnwrap(PDFDocument(data: data))
        let sizes = try SizeLimit.steps.map { try $0.applied(to: document, job: Job()).count }
        print("steps: \(data.count) -> \(sizes)")
        for (before, after) in zip(sizes, sizes.dropFirst()) { XCTAssertLessThanOrEqual(after, before, "a later step made it bigger: \(sizes)") }
        // For a limit just above each step's size, that step or a better one is used.
        for index in [0, 3, 7] {
            let limit = sizes[index] + 500
            let result = try SizeLimit.convert(source, limit: limit, job: Job())
            XCTAssertLessThanOrEqual(try size(result.url), limit)
            XCTAssertGreaterThan(try size(result.url), sizes[index] - 500)
            XCTAssertTrue(try text(result.url).contains("Still real text"))
            XCTAssertTrue(result.url.lastPathComponent.hasPrefix("big under "))
        }
        XCTAssertEqual(try Data(contentsOf: source), data)
    }

    func testSaysWhenItCannot() throws {
        let source = try save(makePDF(pages: ["Words"], picture: grainyPicture(900)), "a.pdf")
        let before = try names
        XCTAssertThrowsError(try SizeLimit.convert(source, limit: 2_000, job: Job())) {
            XCTAssertTrue(($0 as? ConversionError)?.message.hasPrefix("the smallest I can make it is ") == true, "\($0)")
        }
        XCTAssertThrowsError(try SizeLimit.convert(source, limit: 90_000_000, job: Job())) { XCTAssertEqual($0 as? ConversionError, .alreadyUnder(90_000_000)) }
        XCTAssertEqual(try names, before)
        XCTAssertEqual(SizeLimit.words(10_000_000), "10 MB")
    }

    func testStopsWhenCancelled() throws {
        let source = try save(makePDF(pages: ["Words"], picture: grainyPicture(900)), "a.pdf"), job = Job()
        job.cancel()
        XCTAssertThrowsError(try SizeLimit.convert(source, limit: 2_000, job: job)) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
    }
}
