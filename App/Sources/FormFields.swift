import AppKit
import ConverterCore
import PDFKit

/// One field of a PDF form that can be filled in.
struct FormField {
    enum Kind: Equatable {
        /// `longest` is 0 for no limit.
        case text(isMultiline: Bool, longest: Int)
        case box
        /// One of several with the same name, where only one can be on.
        case round
        case choice([String])
    }

    let page: Int
    /// Among all annotations of the page.
    let place: Int
    let area: PageArea
    let kind: Kind
    let name: String
    /// In points, or 0 if the form leaves it open.
    let letters: CGFloat
    var text = ""
    var isOn = false

    /// Fields that can't be changed, buttons that do something and places for certificates are left out.
    static func read(_ document: PDFDocument) -> [FormField] {
        (0..<document.pageCount).flatMap { index -> [FormField] in
            guard let page = document.page(at: index) else { return [] }
            let box = page.bounds(for: .cropBox)
            return page.annotations.enumerated().compactMap { place, note in
                guard note.type == "Widget", !note.isReadOnly, note.shouldDisplay, note.bounds.width > 1, note.bounds.height > 1,
                      let area = PageArea(index: index, pageRect: note.bounds, box: box, rotation: page.rotation).onPage else { return nil }
                let kind: Kind
                switch note.widgetFieldType {
                case .text: kind = .text(isMultiline: note.isMultiline, longest: max(note.maximumLength, 0))
                case .choice: kind = .choice(note.choices ?? [])
                case .button where note.widgetControlType == .checkBoxControl: kind = .box
                case .button where note.widgetControlType == .radioButtonControl: kind = .round
                default: return nil
                }
                return FormField(page: index, place: place, area: area, kind: kind, name: note.fieldName ?? "", letters: note.font?.pointSize ?? 0,
                                 text: note.widgetStringValue ?? "", isOn: note.buttonWidgetState == .onState)
            }
        }
    }
}

/// Real controls on top of the page, one for each form field, so that Tab, VoiceOver and copy and paste work as everywhere.
final class FormFields: NSObject, NSTextFieldDelegate {
    private(set) var fields: [FormField] = []
    private var first: [FormField] = []
    private(set) var controls: [NSControl] = []
    var onChange: () -> Void = {}
    private weak var canvas: PageCanvas?

    /// Only the ones that differ from the PDF.
    var changed: [Filling.Field] {
        zip(fields, first).compactMap { now, before in
            switch now.kind {
            case .text, .choice: now.text == before.text ? nil : Filling.Field(page: now.page, place: now.place, value: .text(now.text))
            case .box, .round: now.isOn == before.isOn ? nil : Filling.Field(page: now.page, place: now.place, value: .isOn(now.isOn))
            }
        }
    }

    func open(_ fields: [FormField], on canvas: PageCanvas) {
        (self.fields, first, self.canvas) = (fields, fields, canvas)
        controls = fields.enumerated().map { index, field in
            let control: NSControl
            switch field.kind {
            case .text(let isMultiline, _):
                let text = FieldText(string: field.text)
                text.usesSingleLineMode = !isMultiline
                text.cell?.wraps = isMultiline
                text.cell?.isScrollable = !isMultiline
                text.delegate = self
                control = text
            case .choice(let choices):
                let list = NSPopUpButton()
                list.isBordered = false
                list.wantsLayer = true
                list.layer?.backgroundColor = FieldText.paper.cgColor
                // Not addItems(withTitles:), which drops the ones that are there twice.
                for choice in (choices.contains(field.text) ? [] : [field.text]) + choices { list.menu?.addItem(NSMenuItem(title: choice, action: nil, keyEquivalent: "")) }
                list.selectItem(withTitle: field.text)
                list.appearance = NSAppearance(named: .aqua)
                control = list
            case .box, .round:
                let box = FieldBox(isRound: field.kind == .round)
                box.state = field.isOn ? .on : .off
                control = box
            }
            if !(control is NSTextField) {
                control.target = self
                control.action = #selector(chosen)
            }
            control.tag = index
            control.setAccessibilityLabel(field.name.isEmpty ? "Form field" : field.name)
            control.toolTip = field.name.isEmpty ? nil : field.name
            canvas.addSubview(control)
            return control
        }
        for (control, next) in zip(controls, controls.dropFirst()) { control.nextKeyView = next }
        layOut()
    }

    func layOut() {
        guard let canvas else { return }
        for (field, control) in zip(fields, controls) where canvas.frames.indices.contains(field.page) {
            let rect = canvas.frame(of: field.area), scale = canvas.scale(of: field.page)
            control.frame = rect
            var letters = field.letters > 3 ? field.letters * scale : 12 * scale
            if case .text(true, _) = field.kind {} else { letters = min(letters, rect.height * 0.72) }
            control.font = NSFont(name: "Helvetica", size: max(letters, 2))
        }
    }

    private func set(_ index: Int, text: String) {
        fields[index].text = text
        // The same name means the same field, shown in several places.
        for other in fields.indices where other != index && !fields[index].name.isEmpty && fields[other].name == fields[index].name {
            switch fields[other].kind {
            case .text: (controls[other] as? NSTextField)?.stringValue = text
            case .choice: (controls[other] as? NSPopUpButton)?.selectItem(withTitle: text)
            default: continue
            }
            fields[other].text = text
        }
        onChange()
    }

    @objc func chosen(_ sender: NSControl) {
        let index = sender.tag
        if let list = sender as? NSPopUpButton { return set(index, text: list.titleOfSelectedItem ?? "") }
        guard let box = sender as? NSButton else { return }
        fields[index].isOn = box.state == .on
        if fields[index].kind == .round, box.state == .on, !fields[index].name.isEmpty {
            for other in fields.indices where other != index && fields[other].kind == .round && fields[other].name == fields[index].name {
                fields[other].isOn = false
                (controls[other] as? NSButton)?.state = .off
            }
        }
        onChange()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let control = notification.object as? NSTextField, fields.indices.contains(control.tag) else { return }
        if case .text(_, let longest) = fields[control.tag].kind, longest > 0, control.stringValue.count > longest {
            control.stringValue = String(control.stringValue.prefix(longest))
            NSSound.beep()
        }
        set(control.tag, text: control.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            // Return must not finish the whole form.
            if case .text(true, _) = fields[control.tag].kind { textView.insertNewlineIgnoringFieldEditor(nil) } else { control.window?.selectNextKeyView(control) }
        case #selector(NSResponder.cancelOperation(_:)): control.window?.makeFirstResponder(canvas)
        default: return false
        }
        return true
    }
}

/// One line stands in the middle of its field, not at the top.
private final class MiddleCell: NSTextFieldCell {
    private func middle(_ rect: NSRect) -> NSRect {
        guard usesSingleLineMode, let font else { return rect }
        let height = ceil(font.ascender - font.descender + font.leading)
        return NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
    }
    override func drawInterior(withFrame rect: NSRect, in view: NSView) {
        guard usesSingleLineMode else { return super.drawInterior(withFrame: rect, in: view) }
        FieldText.paper.setFill()
        rect.fill()
        // The editor starts its line 2 points in.
        attributedStringValue.draw(with: middle(rect).insetBy(dx: 2, dy: 0), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) { super.edit(withFrame: middle(rect), in: view, editor: editor, delegate: delegate, event: event) }
    override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
        super.select(withFrame: middle(rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
    }
}

/// Always dark on light blue, like the paper around it, also in dark mode.
final class FieldText: NSTextField {
    override class var cellClass: AnyClass? { get { MiddleCell.self } set {} }
    static let paper = NSColor(srgbRed: 0.89, green: 0.94, blue: 1, alpha: 1)

    convenience init(string: String) {
        self.init(frame: .zero)
        stringValue = string
        isEditable = true
        isSelectable = true
        isBordered = false
        drawsBackground = true
        backgroundColor = Self.paper
        textColor = .black
        focusRingType = .exterior
        appearance = NSAppearance(named: .aqua)
    }

    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds.insetBy(dx: -30, dy: -60))
        return super.becomeFirstResponder()
    }
}

/// A tick box or round button in the size that the form gives it.
final class FieldBox: NSButton {
    private var isRound = false

    convenience init(isRound: Bool) {
        self.init(frame: .zero)
        self.isRound = isRound
        // Round ones can't be switched off by a click, as everywhere.
        setButtonType(isRound ? .radio : .switch)
        title = ""
    }

    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds.insetBy(dx: -30, dy: -60))
        return super.becomeFirstResponder()
    }

    private var shape: NSBezierPath {
        let area = bounds.insetBy(dx: 0.5, dy: 0.5), side = min(area.width, area.height), square = NSRect(x: area.midX - side / 2, y: area.midY - side / 2, width: side, height: side)
        return isRound ? NSBezierPath(ovalIn: square) : NSBezierPath(rect: square)
    }

    override func drawFocusRingMask() { shape.fill() }
    override var focusRingMaskBounds: NSRect { bounds }

    override func draw(_ dirtyRect: NSRect) {
        let shape = shape, area = shape.bounds
        FieldText.paper.setFill()
        shape.fill()
        NSColor(white: 0.3, alpha: 1).setStroke()
        shape.stroke()
        guard state == .on else { return }
        NSColor.black.set()
        if isRound { return NSBezierPath(ovalIn: area.insetBy(dx: area.width * 0.27, dy: area.height * 0.27)).fill() }
        let tick = NSBezierPath(), up: CGFloat = isFlipped ? -1 : 1
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: area.midX + x * area.width, y: area.midY + y * area.height * up) }
        tick.move(to: point(-0.28, 0))
        tick.line(to: point(-0.08, -0.22))
        tick.line(to: point(0.3, 0.26))
        tick.lineWidth = max(area.width * 0.12, 1)
        tick.stroke()
    }
}
