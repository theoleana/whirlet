import AppKit
import ConverterCore
import UniformTypeIdentifiers

/// White paper to sign on with the mouse or trackpad, or to choose a photo for.
final class SignaturePad: NSStackView {
    let paper = SignaturePaper()
    let use = NSButton(title: "Use This", target: nil, action: nil)
    let clear = NSButton(title: "Clear", target: nil, action: nil)
    let photo = NSButton(title: "Choose Photo…", target: nil, action: nil)
    let problem = NSTextField(labelWithString: "")
    /// Gets the finished picture.
    var onPicture: (Data) -> Void = { _ in }
    /// Replaced in tests.
    var pickPhoto: () -> URL? = SignaturePad.askForPhoto

    init() {
        super.init(frame: .zero)
        problem.textColor = .systemRed
        problem.lineBreakMode = .byWordWrapping
        problem.maximumNumberOfLines = 2
        problem.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for (button, action) in [(use, #selector(useChosen)), (clear, #selector(clearChosen)), (photo, #selector(photoChosen))] {
            button.target = self
            button.action = action
        }
        paper.heightAnchor.constraint(equalToConstant: 170).isActive = true
        let buttons = NSStackView(views: [photo, MarkWindow.space(), clear, use])
        orientation = .vertical
        alignment = .leading
        spacing = 8
        for view in [paper, buttons, problem] as [NSView] {
            addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        paper.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        use.isEnabled = !paper.strokes.isEmpty
        clear.isEnabled = !paper.strokes.isEmpty
        if !paper.strokes.isEmpty { problem.stringValue = "" }
    }

    @objc private func clearChosen() { paper.strokes = [] }

    @objc private func useChosen() {
        guard let picture = SignatureInk.picture(of: paper.strokes) else { return problem.stringValue = "That's very small. Sign a little larger." }
        paper.strokes = []
        onPicture(picture)
    }

    @objc private func photoChosen() {
        guard let file = pickPhoto() else { return }
        photo.isEnabled = false
        problem.stringValue = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try SignatureInk.picture(fromPhoto: file) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.photo.isEnabled = true
                switch result {
                case .success(let picture): self.onPicture(picture)
                case .failure(let error): self.problem.stringValue = (error as? ConversionError)?.message ?? "That picture can't be read."
                }
            }
        }
    }

    private static func askForPhoto() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Choose"
        panel.message = "Choose a photo of your signature in dark ink on white paper."
        panel.level = .modalPanel
        return panel.runModal() == .OK ? panel.url : nil
    }
}

final class SignaturePaper: NSView {
    var strokes: [SignatureInk.Stroke] = [] {
        didSet {
            needsDisplay = true
            onChange()
        }
    }
    var onChange = {}

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 170) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityLabel() -> String? { "Paper to sign on with the mouse. You can choose a photo of your signature instead." }

    override func draw(_ dirtyRect: NSRect) {
        // Paper is white in dark mode too, as the page is.
        let sheet = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.white.setFill()
        sheet.fill()
        NSColor.separatorColor.setStroke()
        sheet.stroke()
        NSColor(white: 0.8, alpha: 1).setStroke()
        NSBezierPath.strokeLine(from: CGPoint(x: 30, y: 45), to: CGPoint(x: bounds.maxX - 30, y: 45))
        if strokes.isEmpty {
            NSAttributedString(string: "Sign here: press, and draw with the mouse or trackpad", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor(white: 0.45, alpha: 1)]).draw(at: CGPoint(x: 32, y: 22))
        }
        if let context = NSGraphicsContext.current?.cgContext { SignatureInk.draw(strokes, 2.6, in: context) }
    }

    private func point(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(point.x, 2), bounds.maxX - 2), y: min(max(point.y, 2), bounds.maxY - 2))
    }

    override func mouseDown(with event: NSEvent) { strokes.append(.init(points: [point(event)])) }
    override func mouseDragged(with event: NSEvent) { if !strokes.isEmpty { strokes[strokes.count - 1].points.append(point(event)) } }
}

/// Settings uses this to replace the remembered signature.
final class SignaturePadWindow: NSWindow {
    let pad = SignaturePad()

    init(_ done: @escaping (Data) -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 270), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        title = "Your Signature"
        isReleasedWhenClosed = false
        let content = NSStackView(views: [pad])
        content.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 12, right: 20)
        contentView = content
        pad.onPicture = { [weak self] picture in
            done(picture)
            self?.close()
        }
        center()
    }

    override func cancelOperation(_ sender: Any?) { close() }
}
