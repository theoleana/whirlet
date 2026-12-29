import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import PDFStampConverter

final class FillTests: ConverterTestCase {
    override var converters: [any Converter] { PDFStampConverter.converters }

    /// One page with a field of each kind, and one plain page.
    static func form(_ plain: Data) -> Data {
        let made = PDFDocument(data: plain)!, document = PDFDocument()
        for index in 0..<made.pageCount { document.insert(made.page(at: index)!.copy() as! PDFPage, at: index) }
        func add(_ rect: CGRect, _ type: PDFAnnotationWidgetSubtype, _ name: String, _ change: (PDFAnnotation) -> Void = { _ in }) {
            let field = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
            (field.widgetFieldType, field.fieldName, field.font) = (type, name, .systemFont(ofSize: 12))
            change(field)
            document.page(at: 0)!.addAnnotation(field)
        }
        add(CGRect(x: 20, y: 250, width: 200, height: 22), .text, "name")
        add(CGRect(x: 20, y: 180, width: 200, height: 60), .text, "notes") { $0.isMultiline = true }
        add(CGRect(x: 20, y: 150, width: 16, height: 16), .button, "agree") { $0.widgetControlType = .checkBoxControl; $0.buttonWidgetStateString = "Yes" }
        for (index, state) in ["A", "B"].enumerated() {
            add(CGRect(x: 60 + 30 * index, y: 150, width: 16, height: 16), .button, "pick") { $0.widgetControlType = .radioButtonControl; $0.buttonWidgetStateString = state }
        }
        add(CGRect(x: 20, y: 110, width: 120, height: 20), .choice, "country") { $0.choices = ["UK", "France"]; $0.isListChoice = false }
        return document.dataRepresentation()!
    }

    private func dark(_ page: PDFPage, _ rect: CGRect) -> Int {
        let width = Int(rect.width), height = Int(rect.height)
        var pixels = [UInt8](repeating: 255, count: width * height)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.translateBy(x: -rect.minX, y: -rect.minY)
        page.draw(with: .cropBox, to: context)
        return pixels.filter { $0 < 110 }.count
    }

    func testFormFields() throws {
        let file = try save(Self.form(makePDF(pages: ["", "Two"])), "form.pdf")
        XCTAssertNotNil(try question([file], option: "fill")?.filling)
        let filling = Filling(fields: [.init(page: 0, place: 0, value: .text("Zoë Quarkle")), .init(page: 0, place: 1, value: .text("One\nTwo")), .init(page: 0, place: 2, value: .isOn(true)),
                                       .init(page: 0, place: 4, value: .isOn(true)), .init(page: 0, place: 5, value: .text("France"))])
        let url = try convert(file, option: "fill", filling: filling)
        XCTAssertEqual(url.lastPathComponent, "form filled in.pdf")
        let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)), notes = page.annotations
        XCTAssertEqual(notes.map(\.fieldName), ["name", "notes", "agree", "pick", "pick", "country"], "they stay fields")
        XCTAssertEqual([notes[0], notes[1], notes[5]].map(\.widgetStringValue), ["Zoë Quarkle", "One\nTwo", "France"])
        XCTAssertEqual(notes[2...4].map(\.buttonWidgetState), [.onState, .offState, .onState])
        for (place, most) in [(0, 40), (1, 20), (2, 5), (5, 20)] { XCTAssertGreaterThan(dark(page, notes[place].bounds), most, "\(place)") }
        keep(url, "form")
    }

    func testTypedAnywhereOnTurnedPages() throws {
        for turned in [0, 90, 180, 270] {
            let source = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["One", "Two"])))
            source.page(at: 1)!.rotation = turned
            source.page(at: 1)!.setBounds(CGRect(x: 40, y: 20, width: 300, height: 260), for: .cropBox)
            let file = try save(XCTUnwrap(source.dataRepresentation()), "t\(turned).pdf"), shown = PageView(source.page(at: 1)!).size, size = TypedText.size("Quarkle ✓", letters: 14)
            let area = PageArea(index: 1, rect: CGRect(x: 0.3, y: 0.6, width: size.width / shown.width, height: size.height / shown.height))
            let result = try XCTUnwrap(PDFDocument(url: convert(file, option: "fill", filling: Filling(texts: [TypedText(area: area, text: "Quarkle ✓")])))), page = result.page(at: 1)!
            XCTAssertTrue(page.string!.contains("Quarkle")); XCTAssertFalse(result.page(at: 0)!.string!.contains("Quarkle"))
            let place = CGRect(x: 0.3 * shown.width, y: (1 - area.rect.maxY) * shown.height, width: size.width, height: size.height)
            XCTAssertGreaterThan(dark(page, place), 60, "\(turned)")
            XCTAssertLessThan(dark(page, place.offsetBy(dx: 0, dy: -30)), 5)
        }
    }

    func testWhatCannotWork() throws {
        let file = try save(Self.form(makePDF(pages: [""])), "form.pdf")
        expectFailure(.noFilling, file, option: "fill")
        expectFailure(.badFields, file, option: "fill", filling: Filling(fields: [.init(page: 0, place: 99, value: .text("x"))]))
        XCTAssertThrowsError(try question([file, file], option: "fill"))
        XCTAssertEqual("\(Filling(fields: [.init(page: 0, place: 0, value: .text("secret"))]))", "Filling")
        for bad in [Data(), Data("junk".utf8), makePDF(pages: ["Locked"], password: "tiger-42")] { XCTAssertThrowsError(try question([save(bad, "bad.pdf")], option: "fill")) }
    }
}
