import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import FileConverter

/// Everybody and every number in here is made up. The phone numbers are from the ranges kept free for films.
final class PrivateDetailsTests: ConverterTestCase {
    private func found(_ text: String, _ kind: PrivateDetails.Kind) -> [String] {
        PrivateDetails.find(in: text).filter { $0.kind == kind }.map { (text as NSString).substring(with: $0.range) }
    }

    func testNumbers() {
        XCTAssertEqual(found("Sort code 12-34-56, account number 12345678.", .sortCode), ["12-34-56"])
        XCTAssertEqual(found("Sort code 12-34-56, account number 12345678.", .account), ["12345678"])
        XCTAssertEqual(found("Sort code: 123456  Acc no: 1234 5678", .sortCode), ["123456"])
        XCTAssertEqual(found("Sort code: 123456  Acc no: 1234 5678", .account), ["1234 5678"])
        XCTAssertEqual(found("Sort Code   Account\n20 00 00   55779911", .sortCode), ["20 00 00"])
        XCTAssertEqual(found("Due on 12-05-24, order 20240512 of 01/02/2024.", .sortCode), [], "a day")
        XCTAssertEqual(found("Due on 12-05-24, order of 01/02/2024. Item 20240512 fits.", .account), [])
        XCTAssertEqual(found("NI number QQ123456C or AB 12 34 56 C.", .nationalInsurance), ["AB 12 34 56 C"], "QQ is never given out")
        XCTAssertEqual(found("Card 4111 1111 1111 1111 exp 01/30", .card), ["4111 1111 1111 1111"])
        XCTAssertEqual(found("Reference 4111 1111 1111 1112", .card), [], "fails the check")
        XCTAssertEqual(found("Card number 4111 1111 1111 1112", .card), ["4111 1111 1111 1112"], "but not where it says what it is")
        XCTAssertEqual(found("Pay to GB82 WEST 1234 5698 7654 32 BIC WESTGB2L", .iban), ["GB82 WEST 1234 5698 7654 32"])
        XCTAssertEqual(found("NL91ABNA0417164300 THANKS", .iban), ["NL91ABNA0417164300"])
        XCTAssertEqual(found("Send it to SW1A 1AA or M1 1AE, not to B2B 4YOU.", .postcode), ["SW1A 1AA", "M1 1AE"])
    }

    func testPhonesEmailsAndNames() {
        for number in ["07700 900123", "+44 7700 900123", "+44 (0)20 7946 0958", "(020) 7946 0958", "0113 496 0123", "01632960123"] {
            XCTAssertEqual(found("Call \(number) today.", .phone), [number])
        }
        XCTAssertEqual(found("Order 12 of 2024, 3,500.00 in total", .phone), [])
        XCTAssertEqual(found("Mail a.b+c@post.example.co.uk, please.", .email), ["a.b+c@post.example.co.uk"])
        XCTAssertEqual(found("Dear Zebulon Quarkle,", .name), ["Zebulon Quarkle"])
        XCTAssertEqual(found("Dear Sir or Madam,", .name), [])
        XCTAssertEqual(found("We saw Mrs O'Hare-Finch there.", .name), ["O'Hare-Finch"])
        XCTAssertEqual(found("Yesterday John Miller went to work with Sarah Johnson.", .name), ["John Miller", "Sarah Johnson"])
        XCTAssertEqual(PrivateDetails.places(of: "Ann Lee", in: "ANN  LEE\nJoann Lee, Ann\nLee, Ann Leeds").count, 2)
        for text in ["", " ", "🍊🍊", "\u{0}\n"] { XCTAssertEqual(PrivateDetails.find(in: text), []) }
    }

    static func letter(rotation: Int = 0) -> Data {
        let lines = ["Dear Sarah Johnson,", "Your new card is 4111 1111 1111 1111.", "Sort code 12-34-56, account number 12345678",
                     "Call 07700 900123 or write to", "sarah@post.example.co.uk", "National Insurance: AB 12 34 56 C", "Kind regards", "SARAH JOHNSON"]
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        for (index, text) in lines.enumerated() {
            context.textPosition = CGPoint(x: 30, y: 260 - index * 26)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: 15)!])), context)
        }
        context.endPDFPage()
        context.closePDF()
        let document = PDFDocument(data: data as Data)!
        document.page(at: 0)!.rotation = rotation
        return document.dataRepresentation()!
    }

    /// The same page as a picture, as from a scanner.
    static func scan() -> Data {
        let page = PDFDocument(data: letter())!.page(at: 0)!, context = CGContext(data: nil, width: 1260, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.setFillColor(gray: 1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 1260, height: 900))
        context.scaleBy(x: 3, y: 3)
        page.draw(with: .cropBox, to: context)
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 300)
        let pdf = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        pdf.beginPDFPage(nil); pdf.draw(context.makeImage()!, in: box); pdf.endPDFPage(); pdf.closePDF()
        return data as Data
    }

    /// As macOS recognises them beside Arabic and Hebrew.
    func testTakesInTheWholeNumber() {
        for (line, part, whole) in [("Phone 4567 123 50 971+ call me", "4567 123 50", "4567 123 50 971+"), ("Tel +44 20 7946 0958.", "20 7946 0958", "+44 20 7946 0958."),
                                    ("Call 020 7946 0958 now", "020 7946 0958", "020 7946 0958"),
                                    ("020 7946 0958 12 450 3 1250 88", "020 7946 0958", "020 7946 0958 12 450"), ("4111 1111 1111 1111 04/29", "4111 1111 1111 1111", "4111 1111 1111 1111")] {
            let text = "12 34\n\(line)\n56 78" as NSString
            XCTAssertEqual(text.substring(with: PrivateSearch.wholeNumber(text.range(of: part), in: text)), whole)
        }
    }

    func testPlacesOnThePage() throws {
        for rotation in [0, 90, 180, 270] {
            let document = PDFDocument(data: Self.letter(rotation: rotation))!, page = document.page(at: 0)!
            let result = PrivateSearch.run(in: document) { false }
            XCTAssertEqual(result.items.first?.text, "Sarah Johnson")
            XCTAssertEqual(result.items.first?.areas.count, 2, "also in capitals")
            XCTAssertEqual(Set(result.items.map(\.kind)), [.name, .email, .phone, .sortCode, .account, .card, .nationalInsurance])
            XCTAssertNil(PageArea.problem(result.items.flatMap(\.areas), pageCount: 1))
            for item in result.items where item.kind != .name {
                let under = item.areas.map { page.selection(for: $0.pageRect(box: page.bounds(for: .cropBox), rotation: rotation))?.string ?? "" }.joined()
                XCTAssertTrue(under.contains(item.text), "\(rotation): \(under) for \(item.text)")
            }
        }
    }

    func testScans() throws {
        let real = PrivateSearch.run(in: PDFDocument(data: Self.letter())!) { false }
        let read = PrivateSearch.run(in: PDFDocument(data: Self.scan())!) { false }
        XCTAssertEqual(read.recognised, 1); XCTAssertEqual(read.unreadable, 0)
        for kind in [PrivateDetails.Kind.email, .phone, .card, .sortCode, .account] {
            let there = try XCTUnwrap(real.items.first { $0.kind == kind }?.areas.first?.rect), seen = try XCTUnwrap(read.items.first { $0.kind == kind }?.areas.first?.rect, "\(kind)")
            XCTAssertEqual(there.midX, seen.midX, accuracy: 0.03); XCTAssertEqual(there.midY, seen.midY, accuracy: 0.03); XCTAssertEqual(there.width, seen.width, accuracy: 0.06)
        }
        let empty = PrivateSearch.run(in: PDFDocument(data: PagesWindowTests.pdf(pages: 1, sizes: [CGSize(width: 0.4, height: 0.4)]))!) { false }
        XCTAssertLessThanOrEqual(empty.unreadable, 1)
        XCTAssertEqual(PrivateSearch.run(in: PDFDocument(data: Self.letter())!) { true }.searched, 0)
    }

    func testItNeverPromisesToHaveFoundEverything() {
        let item = PrivateSearch.Item(kind: .name, text: "A", areas: [])
        for result in [PrivateSearch.Result(searched: 2, pageCount: 2), .init(items: [item], searched: 2, pageCount: 2), .init(unreadable: 2, searched: 2, pageCount: 2),
                       .init(items: [item], recognised: 1, unreadable: 1, searched: 3, pageCount: 9)] {
            XCTAssertTrue(AreasWindow.explain(result).hasSuffix(AreasWindow.caution))
        }
        XCTAssertTrue(AreasWindow.explain(.init(unreadable: 2, searched: 2, pageCount: 2)).contains("nothing was searched"))
        XCTAssertTrue(AreasWindow.explain(.init(searched: 3, pageCount: 9)).contains("6 pages weren't searched"))
    }

    func testTheWindow() throws {
        _ = NSApplication.shared
        var answers: [InputAnswer?] = []
        let request = InputRequest.areas(of: try save(Self.letter(), "a.pdf"), title: "Black out")
        let one = AreasWindow(request, request.areas!) { answers.append($1) }
        func wait(_ done: () -> Bool) {
            let limit = Date().addingTimeInterval(30)
            while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertTrue(done())
        }
        wait { one.isUsable }
        one.window.layoutIfNeeded()
        one.canvas.add([PageArea(index: 0, rect: CGRect(x: 0.8, y: 0.8, width: 0.1, height: 0.1))])
        one.suggestChosen()
        wait { !one.isSearching }
        XCTAssertFalse(one.suggestions.isHidden)
        XCTAssertFalse(one.action.isEnabled, "they must be looked at first")
        XCTAssertEqual(one.canvas.list.marks.count, 1, "nothing is covered by itself")
        let kinds = one.suggestions.items.map(\.kind)
        one.suggestions.tick(try XCTUnwrap(kinds.firstIndex(of: .phone)), false)
        one.suggestions.table.selectRowIndexes([0], byExtendingSelection: false)
        XCTAssertEqual(one.canvas.strong, one.suggestions.items[0].areas)
        one.suggestions.cover.performClick(nil)
        XCTAssertTrue(one.suggestions.isHidden); XCTAssertTrue(one.canvas.suggestions.isEmpty)
        XCTAssertEqual(one.canvas.list.marks.count, 1 + one.suggestions.items.filter { $0.kind != .phone }.flatMap(\.areas).count)
        XCTAssertEqual(one.found.stringValue, AreasWindow.caution)
        one.perform(.undo)
        XCTAssertEqual(one.canvas.list.marks.count, 1, "one step")
        one.suggestChosen()
        wait { !one.isSearching }
        one.suggestions.skip.performClick(nil)
        XCTAssertEqual(one.canvas.list.marks.count, 1)
        XCTAssertTrue(one.action.isEnabled)
        one.action.performClick(nil)
        XCTAssertEqual(answers.count, 1)
    }
}
