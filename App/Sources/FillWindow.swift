import AppKit
import ConverterCore

/// Shows a PDF to fill in: its own form fields, and words, ticks and crosses anywhere else.
final class FillWindow: MarkWindow, NSTextFieldDelegate {
    let form = FormFields()
    let kind = NSSegmentedControl(labels: ["Text", "✓", "✗"], trackingMode: .selectOne, target: nil, action: nil)
    /// Words that are being typed on a page.
    private(set) var writing: (field: NSTextField, page: Int, start: CGPoint, id: Int?)?
    /// In points. The next words get the size of the last ones.
    private var letters: CGFloat = 12
    private let help = MarkWindow.words("Click where something should go.")

    init(_ request: InputRequest, _ question: FillQuestion, finish: @escaping (AnyObject, InputAnswer?) -> Void) {
        super.init(request, file: question.file, finish: finish)
        canvas.style = .typed
        canvas.markName = "Text"
        canvas.onWrite = { [weak self] in self?.write(at: $0, on: $1) }
        canvas.onRewrite = { [weak self] in self?.rewrite($0) }
        canvas.onLayOut = { [weak self] in
            self?.endWriting()
            self?.form.layOut()
        }
        form.onChange = { [weak self] in self?.refresh() }
    }

    override var rowsAbove: [NSView] {
        kind.selectedSegment = 0
        kind.setToolTip("Type words", forSegment: 0)
        kind.setToolTip("Place ticks", forSegment: 1)
        kind.setToolTip("Place crosses", forSegment: 2)
        kind.setAccessibilityLabel("What a click places")
        let tools = NSStackView(views: [group([.add, .remove]), kind, Self.space(), group([.undo, .redo]), group([.smaller, .larger])])
        tools.spacing = 12
        return [help, tools]
    }

    override func pagesAreReady() {
        pictures.read({ document, _ in FormField.read(document) }) { [weak self] fields in
            guard let self else { return }
            self.form.open(fields, on: self.canvas)
            self.help.stringValue = fields.isEmpty
                ? "Click anywhere to type. Drag words to move them, drag a corner to change their size, or double-click to change them."
                : "Fill in the blue fields, and use Tab to get to the next one. Click anywhere else to type there."
            self.refresh()
        }
    }

    private var texts: [TypedText] { canvas.list.marks.compactMap { mark in mark.text.map { TypedText(area: mark.area, text: $0) } } }

    /// What is being typed counts, so that the button works; `handlesReturn` puts it on the page first.
    override var answer: InputAnswer? {
        let filling = Filling(texts: texts, fields: form.changed)
        return filling.problem() == nil || !(writing?.field.stringValue ?? "").isEmpty ? .filling(filling) : nil
    }

    override var summary: String {
        let fields = form.changed.count, texts = canvas.list.marks.count
        let parts = [fields == 0 ? nil : fields == 1 ? "1 field filled in" : "\(fields) fields filled in", texts == 0 ? nil : texts == 1 ? "1 text added" : "\(texts) texts added"]
        return parts.contains { $0 != nil } ? parts.compactMap { $0 }.joined(separator: ", ") : "Nothing filled in yet"
    }

    override func handlesReturn() -> Bool {
        endWriting()
        return false
    }

    // MARK: Typing on the page

    private func write(at point: CGPoint, on page: Int) {
        endWriting()
        guard kind.selectedSegment == 0 else {
            let sign = kind.selectedSegment == 1 ? "✓" : "✗", width = TypedText.size(sign, letters: letters * canvas.scale(of: page)).width
            return canvas.write(sign, letters: letters, at: CGPoint(x: point.x - width / 2, y: point.y), on: page)
        }
        open("", at: point, on: page, id: nil)
    }

    private func rewrite(_ mark: MarkList.Mark) {
        endWriting()
        let rect = canvas.frame(of: mark.area), text = mark.text ?? ""
        letters = rect.height / TypedText.size(text, letters: 1).height / canvas.scale(of: mark.area.index)
        open(text, at: CGPoint(x: rect.minX, y: rect.midY), on: mark.area.index, id: mark.id)
    }

    private func open(_ text: String, at point: CGPoint, on page: Int, id: Int?) {
        let field = FieldText(string: text), size = letters * canvas.scale(of: page), height = ceil(size * 1.35) + 2
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = NSFont(name: "Helvetica", size: size)
        field.delegate = self
        field.setAccessibilityLabel("Text on page \(page + 1)")
        // The field's words start 2 points in, so that they stay where they are when it closes.
        field.frame = NSRect(x: point.x - 2, y: point.y - height / 2, width: max(canvas.frames[page].maxX - point.x, 60), height: height)
        writing = (field, page, point, id)
        canvas.covered = id
        canvas.addSubview(field)
        canvas.isWriting = true
        window.makeFirstResponder(field)
        refresh()
    }

    /// Puts what was typed on the page; nothing typed means nothing there.
    func endWriting(keeping: Bool = true) {
        guard let (field, page, start, id) = writing else { return }
        writing = nil  // First, because taking the field away ends its editing, which comes here again.
        let text = (try? TextQuestion.text(from: field.stringValue).get()) ?? String(field.stringValue.prefix(TextQuestion.longest)).trimmingCharacters(in: .whitespacesAndNewlines)
        canvas.isWriting = false
        canvas.covered = nil
        if window.firstResponder === field.currentEditor() { window.makeFirstResponder(canvas) }
        field.removeFromSuperview()
        if keeping {
            if !text.isEmpty { canvas.write(text, letters: letters, at: start, on: page, instead: id) } else if let id { canvas.remove(id) }
        }
        refresh()
    }

    func controlTextDidChange(_ notification: Notification) { refresh() }
    func controlTextDidEndEditing(_ notification: Notification) { if notification.object as? NSTextField === writing?.field { endWriting() } }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): endWriting()
        case #selector(NSResponder.cancelOperation(_:)): endWriting(keeping: false)
        default: return false
        }
        return true
    }
}
