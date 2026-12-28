import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import ComparePDFConverter

final class ComparePDFTests: ConverterTestCase {
    override var converters: [any Converter] { ComparePDFConverter.converters }

    private func pair(_ old: Data, _ new: Data) throws -> [URL] {
        let files = [try save(new, "new.pdf"), try save(old, "old.pdf")]
        for (file, age) in zip(files, [0.0, 90000]) { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: file.path) }
        return files
    }

    private func compare(_ old: [String], _ new: [String]) throws -> Comparison {
        try Comparison(old: XCTUnwrap(PDFDocument(data: makePDF(pages: old))), new: XCTUnwrap(PDFDocument(data: makePDF(pages: new))), job: Job())
    }

    func testMarksChangedWords() throws {
        let result = try compare(["The cat sat here", "Same page"], ["The dog sat here", "Same page"])
        XCTAssertEqual(result.changed.count, 1)
        let page = try XCTUnwrap(result.changed.first)
        XCTAssertEqual([page.old, page.new], [0, 0])
        XCTAssertEqual(page.gone.count, 1)
        XCTAssertEqual(result.old.page(at: 0)?.selection(for: page.gone[0])?.string?.trimmingCharacters(in: .whitespaces), "cat")
        XCTAssertEqual(result.new.page(at: 0)?.selection(for: page.came[0])?.string?.trimmingCharacters(in: .whitespaces), "dog")
    }

    func testAnAddedPageDoesNotDisturbTheRest() throws {
        let pages = ["One apple", "Two pears", "Three plums"]
        let result = try compare(pages, [pages[0], "Brand new words", pages[1], pages[2]])
        XCTAssertEqual(result.changed.map(\.new), [1])
        XCTAssertEqual(result.changed.map(\.old), [nil])
    }

    func testMovedTextAndPageNumbersAreNotChanges() throws {
        let result = try compare(["One apple", "Two pears 1", "3"], ["One apple Two", "pears 1", "4"])
        XCTAssertTrue(result.changed.allSatisfy { $0.gone.isEmpty && $0.came.isEmpty })
    }

    func testPictures() throws {
        let plain = makePDF(pages: ["Same"], picture: grainyPicture(40)), other = makePDF(pages: ["Same"])
        let result = try Comparison(old: XCTUnwrap(PDFDocument(data: plain)), new: XCTUnwrap(PDFDocument(data: other)), job: Job())
        XCTAssertEqual(result.changed.count, 1)
        XCTAssertTrue(try XCTUnwrap(result.changed.first?.looks.first).insetBy(dx: -20, dy: -20).contains(CGRect(x: 30, y: 30, width: 180, height: 180)))
    }

    func testResult() throws {
        let results = run(try pair(makePDF(pages: ["Old words", "Kept"]), makePDF(pages: ["New words", "Kept"])))
        XCTAssertEqual(results.count, 1)
        let output = try results[0].outcome.get()
        XCTAssertEqual(output.url.lastPathComponent, "new changes.pdf")
        XCTAssertEqual(output.note, "1 page changed since old.pdf")
        let words = try text(output.url)
        for part in ["Old words", "New words", "Older: old.pdf, page 1", "Newer: new.pdf, page 1"] { XCTAssertTrue(words.contains(part), words) }
        XCTAssertFalse(words.contains("Kept"))
    }

    func testNothingToShow() throws {
        let same = makePDF(pages: ["Same", "Words"])
        XCTAssertThrowsError(try run(pair(same, same))[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .noDifference) }
        let locked = try save(makePDF(pages: ["A"], password: "hunter"), "locked.pdf"), good = try save(same, "good.pdf")
        XCTAssertThrowsError(try run([good, locked])[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .passwordProtected) }
        XCTAssertThrowsError(try ComparePDF().input(for: [good, good, good])) { XCTAssertEqual($0 as? ConversionError, .needsTwo) }
        XCTAssertEqual(try names, ["good.pdf", "locked.pdf", "new.pdf", "old.pdf"])
    }

    func testMatchingLongTexts() {
        var seed: UInt64 = 7
        var old = (0..<60000).map { _ -> String in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return "w\((seed >> 33) % 5000)" }
        let new = old.enumerated().filter { $0.offset % 1000 != 5 }.map(\.element)
        let start = Date(), pairs = Matching.pairs(old, new)
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
        XCTAssertGreaterThan(pairs.count, new.count - 200)
        XCTAssertTrue(pairs.allSatisfy { old[$0.0] == new[$0.1] })
        XCTAssertTrue(zip(pairs, pairs.dropFirst()).allSatisfy { $0.0 < $1.0 && $0.1 < $1.1 })
        old.reverse()
        _ = Matching.pairs(old, new)
    }

    func testStopping() throws {
        let files = try pair(makePDF(pages: ["A"]), makePDF(pages: ["B"])), job = Job(), before = try names
        job.cancel()
        XCTAssertThrowsError(try ComparePDF().combine(files, job: job)[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertEqual(try names, before)
    }
}
