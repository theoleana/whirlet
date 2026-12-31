import AppKit
import ConverterCore

/// Shows a photo or a moment of a video, to choose which part stays and to turn it. Escape, Cancel and the close button all cancel.
final class CropWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    let canvas: CropCanvas
    let ruler = AngleRuler()
    let shapes = ShapeButton(CropShape.any.rawValue)
    let moment = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    let time = NSTextField(labelWithString: "")
    let status = NSTextField(labelWithString: "Opening…")
    let problem = NSTextField(labelWithString: "")
    let action: NSButton
    private(set) var buttons: [Command: NSButton] = [:]
    private let question: CropQuestion
    private let stamp: FileStamp?
    private var previousApp: NSRunningApplication?
    private var finish: ((AnyObject, InputAnswer?) -> Void)?
    private var isUsable: Bool { canvas.picture != nil && problem.stringValue.isEmpty }
    private var kind: String { question.length == nil ? "photo" : "video" }

    enum Command: String, CaseIterable {
        case left = "Turn Left", right = "Turn Right", undo = "Undo", redo = "Redo"

        var look: (symbol: String, keys: String) {
            switch self {
            case .left: ("rotate.left", "⌘L")
            case .right: ("rotate.right", "⌘R")
            case .undo: ("arrow.uturn.backward", "⌘Z")
            case .redo: ("arrow.uturn.forward", "⇧⌘Z")
            }
        }
    }

    /// `finish` is called once, with nil if the user cancelled.
    init(_ request: InputRequest, _ question: CropQuestion, finish: @escaping (AnyObject, InputAnswer?) -> Void) {
        self.question = question
        self.finish = finish
        stamp = FileStamp(question.file)
        canvas = CropCanvas(CropModel(question.size))
        action = LookButton(request.button, .main)
        window = CropNSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 740), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        build(request)
        look(at: 0)
    }

    private func build(_ request: InputRequest) {
        for command in Command.allCases {
            let button = LookButton(symbol: command.look.symbol, command.rawValue, target: self, action: #selector(pressed))
            button.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            button.toolTip = "\(command.rawValue) (\(command.look.keys))"
            button.setAccessibilityLabel(command.rawValue)
            buttons[command] = button
        }
        func group(_ commands: [Command]) -> NSView { Panel.bar(commands.compactMap { buttons[$0] }, spacing: 0, inset: 4, height: 36) }
        shapes.onPick = { [weak self] shape in self?.change { $0.setShape(shape) } }
        let tools = NSStackView(views: [group([.left, .right]), shapes, MarkWindow.space(), group([.undo, .redo])])
        tools.spacing = 12
        canvas.onChange = { [weak self] in self?.refresh() }
        canvas.setContentHuggingPriority(.init(1), for: .vertical)
        canvas.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        ruler.onTurn = { [weak self] angle, isGoingOn in
            self?.change { model in
                model.begin()
                model.setAngle(angle)
                if !isGoingOn { model.end() }
            }
        }
        status.textColor = .secondaryLabelColor
        status.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        problem.textColor = .systemRed
        problem.lineBreakMode = .byTruncatingTail
        problem.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cancel = LookButton("Cancel", target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        action.target = self
        action.action = #selector(accepted)
        action.keyEquivalent = "\r"
        var rows: [NSView] = [Look.title(request.title)]
        if let hint = request.hint { rows.append(MarkWindow.words(hint)) }
        rows += [tools, canvas]
        if let length = question.length, length > 0 { rows.append(momentRow(length)) }
        rows += [ruler, Panel.bar([status, problem, MarkWindow.space(), cancel, action], spacing: 8, inset: 10, height: 48)]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 38, left: 20, bottom: 16, right: 20)
        stack.setCustomSpacing(16, after: rows[rows.firstIndex(of: tools)! - 1])  // Room for the edge of the darker part.
        for row in rows.dropFirst() { row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true }
        Look.dress(window, MarkWindow.shaded(stack, from: tools))
        window.setContentSize(NSSize(width: 760, height: 740))
        window.contentMinSize = NSSize(width: 520, height: 480)
        window.title = question.file.lastPathComponent
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.initialFirstResponder = canvas
        (window as? CropNSWindow)?.owner = self
        refresh()
    }

    private func momentRow(_ length: Double) -> NSView {
        moment.maxValue = length
        moment.target = self
        moment.action = #selector(momentChosen)
        moment.trackFillColor = Look.accent
        moment.setAccessibilityLabel("The moment that is shown")
        moment.toolTip = "Look at another moment. The whole video gets the same frame."
        let label = NSTextField(labelWithString: "Showing")
        label.textColor = .secondaryLabelColor
        time.textColor = .secondaryLabelColor
        time.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let row = NSStackView(views: [label, moment, time])
        row.spacing = 12
        return row
    }

    func ask(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        window.setContentSize(NSSize(width: min(760, area.width - 40), height: min(740, area.height - 60)))
        window.setFrameOrigin(WheelGeometry.frame(size: window.frame.size, near: point, inside: area).origin)
        previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // MARK: The picture

    private let queue = DispatchQueue(label: "crop.picture", qos: .userInitiated)
    private var isLooking = false
    private var wanted: Double?

    /// One picture at a time. While the slider moves, only the latest place counts.
    private func look(at seconds: Double) {
        guard !isLooking else { return wanted = seconds }
        isLooking = true
        let picture = question.picture
        queue.async { [weak self] in
            let found = Result { try picture(seconds, 1600) }
            DispatchQueue.main.async { self?.show(found) }
        }
    }

    private func show(_ found: Result<CGImage, Error>) {
        isLooking = false
        guard finish != nil else { return }
        if case .success(let image) = found { canvas.picture = image } else if canvas.picture == nil { problem.stringValue = "This \(kind) can't be opened any more." }
        refresh()
        if let next = wanted {
            wanted = nil
            look(at: next)
        }
    }

    @objc func momentChosen() {
        look(at: moment.doubleValue)
        refresh()
    }

    // MARK: Changes

    private func change(_ body: (inout CropModel) -> Void) {
        guard isUsable else { return }
        body(&canvas.model)
        refresh()
    }

    @objc private func pressed(_ sender: NSButton) { Command(rawValue: sender.identifier?.rawValue ?? "").map(perform) }

    func isAvailable(_ command: Command) -> Bool {
        guard isUsable else { return false }
        switch command {
        case .left, .right: return true
        case .undo: return canvas.model.canUndo
        case .redo: return canvas.model.canRedo
        }
    }

    func perform(_ command: Command) {
        guard isAvailable(command) else { return NSSound.beep() }
        change { model in
            switch command {
            case .left: model.turn(clockwise: false)
            case .right: model.turn(clockwise: true)
            case .undo: model.undo()
            case .redo: model.redo()
            }
        }
        let words: String = switch command { case .left: "Turned left"; case .right: "Turned right"; case .undo: "Undone"; case .redo: "Redone" }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func refresh() {
        let model = canvas.model, size = model.crop.pixels(of: model.original)
        for (command, button) in buttons { button.isEnabled = isAvailable(command) }
        shapes.isEnabled = isUsable
        shapes.shape = model.state.shape
        ruler.isEnabled = isUsable
        ruler.angle = model.state.angle
        action.isEnabled = isUsable && !model.isUnchanged
        status.stringValue = isUsable ? "\(size.width) × \(size.height)" : problem.stringValue.isEmpty ? "Opening…" : ""
        if let length = question.length { time.stringValue = "\(Self.clock(moment.doubleValue)) of \(Self.clock(length))" }
    }

    private static func clock(_ seconds: Double) -> String { TimeQuestion.words(seconds.rounded(.down)) }

    @objc private func accepted() {
        guard isUsable, !canvas.model.isUnchanged else { return }
        guard let stamp, FileStamp(question.file) == stamp else {
            problem.stringValue = FileManager.default.fileExists(atPath: question.file.path) ? "The \(kind) was changed meanwhile. Cancel, and drop it again." : "The \(kind) isn't there any more."
            return refresh()
        }
        end(.crop(canvas.model.crop))
    }

    @objc private func cancelled() { end(nil) }

    func windowWillClose(_ notification: Notification) { end(nil) }

    private func end(_ answer: InputAnswer?) {
        guard let finish else { return }
        self.finish = nil
        wanted = nil
        window.orderOut(nil)
        if NSApp.isActive { previousApp?.activate() }
        finish(self, answer)
    }
}

/// Shows the shape that the frame keeps, and a menu to pick another.
final class ShapeButton: LookButton {
    var shape = CropShape.any {
        didSet {
            title = shape.rawValue
            setAccessibilityValue(shape.rawValue)
        }
    }
    var onPick: (CropShape) -> Void = { _ in }

    override var intrinsicContentSize: NSSize { NSSize(width: 172, height: 32) }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let icon = Look.icon("chevron.up.chevron.down", 10, .medium, .secondaryLabelColor) else { return }
        icon.draw(in: NSRect(x: bounds.maxX - 14 - icon.size.width, y: bounds.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .popUpButton }
    override func accessibilityLabel() -> String? { "Shape" }

    func choices() -> NSMenu {
        let menu = NSMenu()
        for shape in CropShape.allCases {
            let item = NSMenuItem(title: shape.rawValue, action: #selector(picked), keyEquivalent: "")
            item.target = self
            item.representedObject = shape.rawValue
            item.state = shape == self.shape ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    private func open() {
        guard isEnabled else { return }
        let menu = choices()
        menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSPoint(x: 0, y: isFlipped ? 4 : bounds.maxY - 4), in: self)
    }

    override func mouseDown(with event: NSEvent) { open() }
    override func performClick(_ sender: Any?) { open() }

    @objc private func picked(_ item: NSMenuItem) { (item.representedObject as? String).flatMap(CropShape.init).map(onPick) }
}

/// This app has no menu bar of its own, so the shortcuts are handled here.
private final class CropNSWindow: NSWindow {
    weak var owner: CropWindow?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased(), let owner else { return super.performKeyEquivalent(with: event) }
        switch (flags, key) {
        case (.command, "z"): owner.perform(.undo)
        case ([.command, .shift], "z"): owner.perform(.redo)
        case (.command, "l"): owner.perform(.left)
        case (.command, "r"): owner.perform(.right)
        case (.command, "w"): performClose(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
