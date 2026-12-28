import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import CompressPDFConverter

final class SizeLimitTests: ConverterTestCase {
    override var converters: [any Converter] { CompressPDFConverter.converters }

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

    func testOnTheWheelWithItsQuestion() throws {
        let source = try save(makePDF(pages: ["Still real text"], picture: grainyPicture(1800)), "big.pdf"), option = "size-limit"
        XCTAssertNotNil(try question([source], option: option)?.size)
        let limit = try size(source) / 3
        let result = try output(source, option: option, sizeLimit: limit)
        XCTAssertTrue(try text(result.url).contains("Still real text"))
        XCTAssertNotNil(result.note)
        XCTAssertEqual(progress.last { $0.text != nil }?.text, "Making the PDF smaller")
        // Again: the name is taken, so the first result stays.
        XCTAssertNotEqual(try convert(source, option: option, sizeLimit: limit), result.url)
        expectFailure(.noSizeLimit, source, option: option)
    }

    func testStoppingLeavesNothing() throws {
        let source = try save(makePDF(pages: (1...6).map { "Page \($0)" }, picture: grainyPicture(1800)), "big.pdf")
        try checkStoppingLeavesNothing([source], option: "size-limit", sizeLimit: size(source) / 4)
    }

    func testLockedDamagedAndEmptyPDFsFail() throws {
        let files: [(URL, ConversionError)] = try [
            (save(makePDF(pages: ["Secret"], password: "tiger-42"), "locked.pdf"), .passwordProtected),
            (save(Data("not a PDF".utf8), "damaged.pdf"), .damaged), (save(Data(), "empty.pdf"), .empty)]
        let before = try names
        for (file, error) in files { expectFailure(error, file, option: "size-limit", sizeLimit: 1_000) }
        XCTAssertEqual(try names, before)
    }
}
