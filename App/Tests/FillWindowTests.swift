import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import FileConverter

/// The window is never put in front, and the clicks and keys go straight to it.
final class FillWindowTests: ConverterTestCase {
    private var answers: [Filling?] = []

    /// A made-up form with a field of each kind.
    static func form() -> Data {
        let made = PDFDocument(data: ConverterTestCase().makePDF(pages: ["", "Two"]))!, document = PDFDocument()
        for index in 0..<2 { document.insert(made.page(at: index)!.copy() as! PDFPage, at: index) }
        func add(_ rect: CGRect, _ type: PDFAnnotationWidgetSubtype, _ name: String, page: Int = 0, _ change: (PDFAnnotation) -> Void = { _ in }) {
            let field = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
            (field.widgetFieldType, field.fieldName, field.font) = (type, name, .systemFont(ofSize: 12))
            change(field)
            document.page(at: page)!.addAnnotation(field)
        }
        add(CGRect(x: 20, y: 250, width: 200, height: 22), .text, "Full name")
        add(CGRect(x: 20, y: 180, width: 200, height: 60), .text, "Notes") { $0.isMultiline = true }
        add(CGRect(x: 20, y: 150, width: 16, height: 16), .button, "Agree") { $0.widgetControlType = .checkBoxControl; $0.buttonWidgetStateString = "Yes" }
        for (index, state) in ["A", "B"].enumerated() {
            add(CGRect(x: 60 + 30 * index, y: 150, width: 16, height: 16), .button, "Pick") { $0.widgetControlType = .radioButtonControl; $0.buttonWidgetStateString = state }
        }
        add(CGRect(x: 20, y: 110, width: 120, height: 20), .choice, "Country") { $0.choices = ["UK", "France"]; $0.isListChoice = false }
        add(CGRect(x: 20, y: 80, width: 120, height: 20), .text, "Fixed") { $0.isReadOnly = true }
        add(CGRect(x: 20, y: 250, width: 200, height: 22), .text, "Full name", page: 1)
        return document.dataRepresentation()!
    }

    private func opened(_ data: Data, fields: Int) throws -> FillWindow {
        _ = NSApplication.shared
        answers = []
        let request = InputRequest.filling(of: try save(data, "a.pdf"))
        let one = FillWindow(request, request.filling!) { [weak self] _, answer in
            if case .filling(let filling) = answer { self?.answers.append(filling) } else { self?.answers.append(nil) }
        }
        let limit = Date().addingTimeInterval(20)
        while !one.isUsable || one.form.fields.count != fields, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(one.form.fields.count, fields)
        one.window.layoutIfNeeded()
        return one
    }

    private func click(_ one: FillWindow, _ point: CGPoint, count: Int = 1) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: one.canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
        }
        one.canvas.mouseDown(with: event(.leftMouseDown))
        one.canvas.mouseUp(with: event(.leftMouseUp))
    }

    func testFormFields() throws {
        let one = try opened(Self.form(), fields: 7), form = one.form
        XCTAssertFalse(one.action.isEnabled)
        XCTAssertEqual(form.fields.map(\.kind), [.text(isMultiline: false, longest: 0), .text(isMultiline: true, longest: 0), .box, .round, .round, .choice(["UK", "France"]), .text(isMultiline: false, longest: 0)])
        for (field, control) in zip(form.fields, form.controls) { XCTAssertEqual(control.frame, one.canvas.frame(of: field.area)) }
        let name = form.controls[0] as! NSTextField
        name.stringValue = "Zoë"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: name))
        XCTAssertEqual((form.controls[6] as! NSTextField).stringValue, "Zoë", "the same field on another page")
        for index in [2, 3, 4] { (form.controls[index] as! NSButton).performClick(nil) }
        XCTAssertEqual(form.fields[2...4].map(\.isOn), [true, false, true], "only one round button at a time")
        let country = form.controls[5] as! NSPopUpButton
        country.selectItem(withTitle: "France")
        form.chosen(country)
        XCTAssertEqual(one.status.stringValue, "5 fields filled in")
        one.canvas.setZoom(2)
        XCTAssertEqual(name.frame, one.canvas.frame(of: form.fields[0].area))
        one.action.performClick(nil)
        let filling = try XCTUnwrap(answers.first ?? nil)
        XCTAssertTrue(filling.texts.isEmpty)
        XCTAssertEqual(Set(filling.fields.map { "\($0.page) \($0.place)" }), ["0 0", "0 2", "0 4", "0 5", "1 0"])
    }

    func testTypingAnywhere() throws {
        let one = try opened(makePDF(pages: ["One", "Two"]), fields: 0), page = one.canvas.frames[0]
        let place = CGPoint(x: page.minX + page.width * 0.3, y: page.minY + page.height * 0.5)
        click(one, place)
        XCTAssertNotNil(one.writing)
        XCTAssertFalse(one.action.isEnabled)
        one.writing!.field.stringValue = "Quarkle"
        one.refresh()
        XCTAssertTrue(one.action.isEnabled, "what is being typed counts")
        click(one, CGPoint(x: place.x, y: place.y + 80))
        XCTAssertNil(one.writing, "a click elsewhere only ends the typing")
        XCTAssertEqual(one.canvas.list.marks.map(\.text), ["Quarkle"])
        let area = one.canvas.list.areas[0].rect
        XCTAssertEqual(area.minX, 0.3, accuracy: 0.01); XCTAssertEqual(area.midY, 0.5, accuracy: 0.01)
        XCTAssertEqual(area.height * 300, TypedText.size("Quarkle", letters: 12).height, accuracy: 0.1)

        click(one, place, count: 2)
        XCTAssertEqual(one.writing?.field.stringValue, "Quarkle")
        one.writing!.field.stringValue = "Zebulon Quarkle"
        one.endWriting()
        XCTAssertEqual(one.canvas.list.marks.map(\.text), ["Zebulon Quarkle"])
        XCTAssertEqual(one.canvas.list.areas[0].rect.height, area.height, accuracy: 0.001)
        one.perform(.undo)
        XCTAssertEqual(one.canvas.list.marks.map(\.text), ["Quarkle"])
        one.perform(.undo)
        XCTAssertTrue(one.canvas.list.marks.isEmpty)
        one.perform(.redo)

        click(one, CGPoint(x: page.maxX - 4, y: page.minY + 2))
        one.writing!.field.stringValue = String(repeating: "wide words ", count: 40)
        one.endWriting()
        one.kind.selectedSegment = 1
        click(one, CGPoint(x: page.midX, y: page.maxY - 40))
        XCTAssertEqual(one.canvas.list.marks.last?.text, "✓")
        one.kind.selectedSegment = 0
        one.perform(.add)
        one.endWriting()
        XCTAssertEqual(one.canvas.list.marks.count, 3, "nothing typed, nothing there")
        one.perform(.add)
        one.writing!.field.stringValue = "Last"
        one.refresh()
        one.action.performClick(nil)
        let filling = try XCTUnwrap(answers.first ?? nil)
        XCTAssertEqual(filling.texts.count, 4); XCTAssertEqual(filling.texts.last?.text, "Last")
        XCTAssertNil(filling.problem(pageCount: 2))
    }

    func testResizingKeepsTheShapeAndClosingLetsGo() throws {
        weak var gone: FillWindow?
        try autoreleasepool {
            let one = try opened(Self.form(), fields: 7), canvas = one.canvas
            gone = one
            canvas.write("Words", letters: 12, at: CGPoint(x: canvas.frames[0].midX, y: canvas.frames[0].midY), on: 0)
            let before = canvas.frame(of: canvas.list.areas[0])
            let down = String(UnicodeScalar(NSRightArrowFunctionKey)!)
            canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .shift], timestamp: 0, windowNumber: 0, context: nil, characters: down, charactersIgnoringModifiers: down, isARepeat: false, keyCode: 0)!)
            let after = canvas.frame(of: canvas.list.areas[0])
            XCTAssertGreaterThan(after.width, before.width + 5)
            XCTAssertEqual(after.width / after.height, before.width / before.height, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(canvas.accessibilityChildren()?.count ?? 0, 8, "VoiceOver finds the fields and the words")
            one.window.close()
        }
        XCTAssertEqual(answers, [nil])
        let limit = Date().addingTimeInterval(5)
        while gone != nil, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertNil(gone)
    }
}
