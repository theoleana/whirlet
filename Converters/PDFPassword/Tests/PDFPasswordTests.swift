import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import PDFPasswordConverter

final class PDFPasswordTests: ConverterTestCase {
    override var converters: [any Converter] { PDFPasswordConverter.converters }

    private let password = "tiger-42!Zq"

    func testAddThenRemove() throws {
        let source = try save(makePDF(pages: ["Private words", "Page two"], picture: grainyPicture(40)), "bank.pdf")
        let added = try output(source, password: password)
        XCTAssertEqual(added.url.lastPathComponent, "bank protected.pdf")
        let locked = try XCTUnwrap(PDFDocument(url: added.url))
        XCTAssertTrue(locked.isLocked)
        XCTAssertFalse(locked.unlock(withPassword: ""))
        XCTAssertFalse(locked.unlock(withPassword: "wrong"))
        XCTAssertNil(try Data(contentsOf: added.url).range(of: Data(password.utf8)))
        XCTAssertTrue(locked.unlock(withPassword: password))
        XCTAssertTrue(try XCTUnwrap(locked.string).contains("Private words"))

        let removed = try output(added.url, password: password)
        XCTAssertEqual(removed.url.lastPathComponent, "bank protected unlocked.pdf")
        let open = try XCTUnwrap(PDFDocument(url: removed.url))
        XCTAssertFalse(open.isLocked); XCTAssertFalse(open.isEncrypted)
        XCTAssertEqual(open.pageCount, 2)
        XCTAssertEqual(open.string, PDFDocument(url: source)?.string)
        // Again: a new name.
        XCTAssertEqual(try convert(source, password: password).lastPathComponent, "bank protected 2.pdf")
    }

    func testTheRightQuestionIsAsked() throws {
        let open = try save(makePDF(pages: ["a"]), "open.pdf"), locked = try save(makePDF(pages: ["b"], password: password), "locked.pdf")
        let other = try save(makePDF(pages: ["c"], password: "other"), "other.pdf"), junk = try write("junk", "junk.pdf")
        let add = try XCTUnwrap(question([open, junk]))
        XCTAssertEqual(add.title, "Add a password"); XCTAssertTrue(add.confirm)
        XCTAssertNil(add.check(Secret(password)))
        XCTAssertNotNil(add.check(Secret("pässword"))); XCTAssertNotNil(add.check(Secret("🔑")))
        XCTAssertNil(add.check(Secret(String(repeating: "x", count: 32)))); XCTAssertNotNil(add.check(Secret(String(repeating: "x", count: 33))))
        let remove = try XCTUnwrap(question([locked]))
        XCTAssertEqual(remove.title, "Remove the password"); XCTAssertFalse(remove.confirm)
        XCTAssertNil(remove.check(Secret(password)))
        XCTAssertEqual(remove.check(Secret("nope")), "That password isn't right.")
        XCTAssertEqual(try XCTUnwrap(question([locked, other])).check(Secret(password)), "That password opens only 1 of the 2 PDFs.")
        XCTAssertNil(try question([junk]))
        XCTAssertThrowsError(try question([open, locked])) { XCTAssertEqual($0 as? ConversionError, .mixed) }
    }

    /// macOS itself would save these without any protection.
    func testUnusablePasswordsNeverMakeAnUnprotectedFile() throws {
        let source = try save(makePDF(pages: ["a"]), "open.pdf")
        for bad in ["pässword-1", "a€b-long", String(repeating: "x", count: 33)] { expectFailure(.unusablePassword, source, password: bad) }
        XCTAssertEqual(try names, ["open.pdf"])
    }

    func testEveryPlainCharacterWorks() throws {
        let all = String(String.UnicodeScalarView((0x20...0x7E).compactMap(Unicode.Scalar.init)))
        let source = try save(makePDF(pages: ["a"]), "open.pdf")
        for start in stride(from: 0, to: all.count, by: 32) {
            let part = String(all.dropFirst(start).prefix(32))
            XCTAssertTrue(try XCTUnwrap(PDFDocument(url: convert(source, password: part))).unlock(withPassword: part))
        }
    }

    /// The same pages in a new document. (macOS loses links that are added to a PDF it has just drawn.)
    private func assembled(_ data: Data) throws -> PDFDocument {
        let drawn = try XCTUnwrap(PDFDocument(data: data)), document = PDFDocument()
        for index in 0..<drawn.pageCount { document.insert(try XCTUnwrap(drawn.page(at: index)?.copy() as? PDFPage), at: index) }
        return document
    }

    func testLinksAndContentsSurviveRemoval() throws {
        let document = try assembled(makePDF(pages: ["one", "two", "three"]))
        let root = PDFOutline(), item = PDFOutline()
        item.label = "Part three"
        item.destination = PDFDestination(page: document.page(at: 2)!, at: .zero)
        root.insertChild(item, at: 0)
        document.outlineRoot = root
        let link = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: document.page(at: 1)!, at: .zero))
        document.page(at: 0)?.addAnnotation(link)
        let source = folder.appendingPathComponent("book.pdf")
        XCTAssertTrue(document.write(to: source))
        let result = try convert(convert(source, password: password), password: password)
        let made = try XCTUnwrap(PDFDocument(url: result))
        XCTAssertEqual(made.index(for: try XCTUnwrap(made.outlineRoot?.child(at: 0)?.destination?.page)), 2)
        let copy = try XCTUnwrap(made.page(at: 0)?.annotations.first)
        XCTAssertEqual(made.index(for: try XCTUnwrap(((copy.action as? PDFActionGoTo)?.destination ?? copy.destination)?.page)), 1)
    }

    func testRestrictedPDFsAreLeftAlone() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, [kCGPDFContextOwnerPassword: "boss", kCGPDFContextAllowsCopying: false] as CFDictionary)!
        context.beginPDFPage(nil); context.endPDFPage(); context.closePDF()
        expectFailure(.restricted, try save(data as Data, "restricted.pdf"), password: password)
    }

    func testWrongPasswordAndBadFiles() throws {
        let locked = try save(makePDF(pages: ["b"], password: "other"), "locked.pdf")
        let whole = makePDF(pages: (1...20).map { "Page \($0)" }, picture: grainyPicture(60))
        let cut = try save(whole.prefix(whole.count / 2), "cut.pdf"), junk = try write("junk", "junk.pdf"), nothing = try save(Data(), "empty.pdf")
        let before = try names
        expectFailure(.wrongPassword, locked, password: password)
        expectFailure(.noPassword, locked)
        expectFailure(.damaged, cut, password: password)
        expectFailure(.damaged, junk, password: password)
        expectFailure(.empty, nothing, password: password)
        XCTAssertEqual(try names, before)
    }
}
