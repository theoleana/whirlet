import AppKit
import ConverterCore

/// What the windows for marking pages have in common: the pages, zoom, Undo, and stopping when they close. Escape, Cancel and the close button all cancel.
class MarkWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    let canvas: PageCanvas
    let pictures: PageThumbnails
    let action: NSButton
    let status = NSTextField(labelWithString: "Opening…")
    let problem = NSTextField(labelWithString: "")
    let scroll = NSScrollView()
    private(set) var isUsable = false
    private(set) var buttons: [Command: NSButton] = [:]
    let file: URL
    private let stamp: FileStamp?
    private var previousApp: NSRunningApplication?
    private var finish: ((AnyObject, InputAnswer?) -> Void)?
    private var observer: NSObjectProtocol?

    enum Command: String, CaseIterable {
        case add = "Add", remove = "Remove", undo = "Undo", redo = "Redo", smaller = "Zoom Out", larger = "Zoom In"

        var look: (symbol: String, keys: String) {
            switch self {
            case .add: ("plus.rectangle", "⌘B")
            case .remove: ("trash", "⌫")
            case .undo: ("arrow.uturn.backward", "⌘Z")
            case .redo: ("arrow.uturn.forward", "⇧⌘Z")
            case .smaller: ("minus.magnifyingglass", "⌘-")
            case .larger: ("plus.magnifyingglass", "⌘+")
            }
        }
    }

    /// `finish` is called once, with nil if the user cancelled.
    init(_ request: InputRequest, file: URL, finish: @escaping (AnyObject, InputAnswer?) -> Void) {
        self.file = file
        self.finish = finish
        stamp = FileStamp(file)
        pictures = PageThumbnails(file, memory: 120_000_000)
        canvas = PageCanvas(pictures)
        action = LookButton(request.button, .main)
        window = MarkNSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 680), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        build(request)
        canvas.onChange = { [weak self] in self?.refresh() }
        pictures.open { [weak self] count in self?.opened(count) }
    }

    /// Rows between the hint and the pages, and between the pages and the buttons.
    var rowsAbove: [NSView] { [] }
    var rowsBelow: [NSView] { [] }
    /// The answer, or nil while the main button can't work.
    var answer: InputAnswer? { nil }
    /// Such as "2 boxes on 1 page".
    var summary: String { "" }

    private func build(_ request: InputRequest) {
        for command in Command.allCases {
            let button = LookButton(symbol: command.look.symbol, command.rawValue, target: self, action: #selector(pressed))
            button.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            button.toolTip = "\(command.rawValue) (\(command.look.keys))"
            button.setAccessibilityLabel(command.rawValue)
            buttons[command] = button
        }
        let title = Look.title(request.title)
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        scroll.contentView.postsFrameChangedNotifications = true
        observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: nil) { [weak canvas] _ in canvas?.layOut() }
        status.textColor = .secondaryLabelColor
        problem.textColor = .systemRed
        problem.lineBreakMode = .byTruncatingTail
        problem.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cancel = LookButton("Cancel", target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        action.target = self
        action.action = #selector(accepted)
        action.keyEquivalent = "\r"
        let bottom = Panel.bar([status, problem, Self.space(), cancel, action], spacing: 8, inset: 10, height: 48)
        var rows: [NSView] = [title]
        if let hint = request.hint { rows.append(Self.words(hint)) }
        let above = rowsAbove
        rows += above
        rows.append(scroll)
        rows += rowsBelow
        rows.append(bottom)
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 38, left: 20, bottom: 16, right: 20)
        for row in above.isEmpty ? [] : [rows[rows.firstIndex(of: above[0])! - 1]] + above.dropLast() { stack.setCustomSpacing(16, after: row) }  // Room for the edge of the darker part.
        for row in rows.dropFirst() { row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true }
        Look.dress(window, Self.shaded(stack, from: above.last ?? scroll))
        window.setContentSize(NSSize(width: 760, height: 680))
        window.contentMinSize = NSSize(width: 560, height: 420)
        window.title = file.lastPathComponent
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.initialFirstResponder = canvas
        (window as? MarkNSWindow)?.owner = self
        refresh()
    }

    /// Everything from this row down is a little darker, so that the pages stand out.
    static func shaded(_ stack: NSStackView, from row: NSView) -> NSView {
        let content = NSView(frame: stack.frame), shade = Panel(Look.bodyShade, radius: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(shade)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            shade.leadingAnchor.constraint(equalTo: content.leadingAnchor), shade.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            shade.topAnchor.constraint(equalTo: row.topAnchor, constant: -8), shade.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return content
    }

    static func space() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        return view
    }

    static func words(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.textColor = .secondaryLabelColor
        return label
    }

    func group(_ commands: [Command]) -> NSView { Panel.bar(commands.compactMap { buttons[$0] }, spacing: 0, inset: 4, height: 36) }

    func ask(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        window.setContentSize(NSSize(width: min(760, area.width - 40), height: min(680, area.height - 60)))
        window.setFrameOrigin(WheelGeometry.frame(size: window.frame.size, near: point, inside: area).origin)
        previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    private func opened(_ count: Int?) {
        guard finish != nil else { return }
        guard count != nil else {
            problem.stringValue = "This PDF can't be opened any more."
            return refresh()
        }
        pictures.read({ document, _ in
            (0..<document.pageCount).map { index -> CGSize in
                guard let page = document.page(at: index) else { return CGSize(width: 1, height: 1) }
                let size = page.bounds(for: .cropBox).size
                return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
            }
        }) { [weak self] sizes in
            self?.isUsable = true
            self?.canvas.open(sizes)
            self?.pagesAreReady()
            self?.refresh()
        }
    }

    @objc private func pressed(_ sender: NSButton) { Command(rawValue: sender.identifier?.rawValue ?? "").map(perform) }

    func isAvailable(_ command: Command) -> Bool {
        guard isUsable else { return false }
        switch command {
        case .add: return true
        case .remove: return canvas.list.selected != nil
        case .undo: return canvas.list.canUndo
        case .redo: return canvas.list.canRedo
        case .smaller: return canvas.zoom > PageCanvas.zooms.lowerBound
        case .larger: return canvas.zoom < PageCanvas.zooms.upperBound
        }
    }

    func perform(_ command: Command) {
        guard isAvailable(command) else { return NSSound.beep() }
        switch command {
        case .add: canvas.addInTheMiddle(); say("Added")
        case .remove: canvas.removeSelected(); say("Removed")
        case .undo: canvas.undo(); say("Undone")
        case .redo: canvas.redo(); say("Redone")
        case .smaller: canvas.setZoom(canvas.zoom / 1.25)
        case .larger: canvas.setZoom(canvas.zoom * 1.25)
        }
    }

    func say(_ words: String) {
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func refresh() {
        for (command, button) in buttons { button.isEnabled = isAvailable(command) }
        action.isEnabled = isUsable && answer != nil
        status.stringValue = isUsable ? summary : problem.stringValue.isEmpty ? "Opening…" : ""
    }

    /// Called once, when the pages have their places on the canvas.
    func pagesAreReady() {}

    /// Return in a field of its own must not finish the work.
    func handlesReturn() -> Bool { false }
    /// Called just before the answer goes out. False keeps the window open.
    func willFinish() -> Bool { true }

    @objc private func accepted() {
        if handlesReturn() { return }
        guard isUsable, let answer else { return }
        guard let stamp, FileStamp(file) == stamp else {
            isUsable = false
            problem.stringValue = FileManager.default.fileExists(atPath: file.path) ? "The PDF was changed meanwhile. Cancel, and drop it again." : "The PDF isn't there any more."
            return refresh()
        }
        guard willFinish() else { return }
        end(answer)
    }

    @objc private func cancelled() { end(nil) }

    func windowWillClose(_ notification: Notification) { end(nil) }

    private func end(_ answer: InputAnswer?) {
        guard let finish else { return }
        self.finish = nil
        pictures.stop()
        observer.map(NotificationCenter.default.removeObserver)
        window.orderOut(nil)
        if NSApp.isActive { previousApp?.activate() }
        finish(self, answer)
    }
}

/// This app has no menu bar of its own, so the shortcuts are handled here.
private final class MarkNSWindow: NSWindow {
    weak var owner: MarkWindow?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased(), let owner else { return super.performKeyEquivalent(with: event) }
        // While typing, the usual shortcuts are for the text.
        if firstResponder is NSText {
            let edits = ["v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)), "a": #selector(NSText.selectAll(_:))]
            if flags == .command, let edit = edits[key], NSApp.sendAction(edit, to: nil, from: self) { return true }
        }
        switch (flags, key) {
        case (.command, "z"): owner.perform(.undo)
        case ([.command, .shift], "z"): owner.perform(.redo)
        case (.command, "b"): owner.perform(.add)
        case (.command, "-"): owner.perform(.smaller)
        case (.command, "+"), (.command, "="), ([.command, .shift], "+"), ([.command, .shift], "="): owner.perform(.larger)
        case (.command, "0"): owner.canvas.setZoom(1)
        case (.command, "f"): owner.focusSearch()
        case (.command, "w"): performClose(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

extension MarkWindow {
    @objc func focusSearch() {}
}
