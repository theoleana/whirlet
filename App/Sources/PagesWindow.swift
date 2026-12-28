import AppKit
import ConverterCore

/// Shows the pages of a PDF, to reorder, turn and delete them. Escape, Cancel and the close button all cancel.
final class PagesWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    let grid = PageGrid()
    let action: NSButton
    let status = NSTextField(labelWithString: "Opening…")
    let problem = NSTextField(labelWithString: "")
    private(set) var list = PageList(count: 0)
    let thumbnails: PageThumbnails
    /// Rotate, move, delete, keep, undo and redo.
    private(set) var buttons: [Command: NSButton] = [:]
    private let file: URL
    /// To notice if the file is replaced while the window is open: the pages would no longer be the ones shown.
    private let stamp: FileStamp?
    private var isUsable = false
    private var previousApp: NSRunningApplication?
    private var finish: ((AnyObject, InputAnswer?) -> Void)?

    enum Command: String, CaseIterable {
        case left = "Rotate Left", right = "Rotate Right", earlier = "Move Earlier", later = "Move Later"
        case delete = "Delete", keep = "Keep Only Selected", undo = "Undo", redo = "Redo"

        var symbol: String? {
            switch self {
            case .left: "rotate.left"
            case .right: "rotate.right"
            case .earlier: "arrow.left"
            case .later: "arrow.right"
            case .delete: "trash"
            case .keep: nil
            case .undo: "arrow.uturn.backward"
            case .redo: "arrow.uturn.forward"
            }
        }

        var keys: String {
            switch self {
            case .left: "⌘L"
            case .right: "⌘R"
            case .earlier: "⌥←"
            case .later: "⌥→"
            case .delete: "⌫"
            case .keep: "⌘K"
            case .undo: "⌘Z"
            case .redo: "⇧⌘Z"
            }
        }
    }

    /// `finish` is called once, with nil if the user cancelled.
    init(_ request: InputRequest, _ question: PageQuestion, finish: @escaping (AnyObject, InputAnswer?) -> Void) {
        file = question.file
        stamp = FileStamp(question.file)
        thumbnails = PageThumbnails(question.file)
        self.finish = finish
        action = NSButton(title: request.button, target: nil, action: nil)
        window = PagesNSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 600),
                               styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        build(request)
        thumbnails.onReady = { [weak self] page, picture in self?.grid.show(picture, of: page) }
        thumbnails.open { [weak self] count in self?.opened(count) }
    }

    private func build(_ request: InputRequest) {
        for command in Command.allCases {
            let button = NSButton(title: command.rawValue, target: self, action: #selector(pressed))
            button.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            if let symbol = command.symbol {
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: command.rawValue)
                button.imagePosition = .imageOnly
            }
            button.toolTip = "\(command.rawValue) (\(command.keys))"
            button.setAccessibilityLabel(command.rawValue)
            buttons[command] = button
        }
        func space() -> NSView {
            let view = NSView()
            view.setContentHuggingPriority(.init(1), for: .horizontal)
            return view
        }
        func group(_ commands: [Command]) -> NSStackView {
            let stack = NSStackView(views: commands.compactMap { buttons[$0] })
            stack.spacing = 6
            return stack
        }
        let tools = NSStackView(views: [group([.left, .right]), group([.earlier, .later]), group([.delete, .keep]), space(), group([.undo, .redo])])
        tools.spacing = 16

        let title = NSTextField(labelWithString: request.title)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let hint = NSTextField(wrappingLabelWithString: [request.hint, "Drag pages to reorder them."].compactMap { $0 }.joined(separator: " "))
        hint.isSelectable = false
        hint.textColor = .secondaryLabelColor

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        grid.owner = self
        grid.setAccessibilityLabel("Pages")

        status.textColor = .secondaryLabelColor
        problem.textColor = .systemRed
        problem.lineBreakMode = .byTruncatingTail
        problem.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        action.target = self
        action.action = #selector(accepted)
        action.keyEquivalent = "\r"
        let bottom = NSStackView(views: [status, problem, space(), cancel, action])

        let stack = NSStackView(views: [title, hint, tools, scroll, bottom])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 20, bottom: 16, right: 20)
        for row in [hint, tools, scroll, bottom] { row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true }
        window.contentView = stack
        window.setContentSize(NSSize(width: 720, height: 600))
        window.contentMinSize = NSSize(width: 520, height: 400)
        window.title = file.lastPathComponent
        window.level = .floating  // Without a Dock icon, a window behind others would be hard to find again.
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.initialFirstResponder = grid
        (window as? PagesNSWindow)?.owner = self
        refresh()
    }

    func ask(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        window.setContentSize(NSSize(width: min(720, area.width - 40), height: min(600, area.height - 60)))
        window.setFrameOrigin(WheelGeometry.frame(size: window.frame.size, near: point, inside: area).origin)
        previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(grid)
    }

    private func opened(_ count: Int?) {
        guard finish != nil else { return }
        isUsable = count != nil
        list = PageList(count: count ?? 0)
        if count == nil { problem.stringValue = "This PDF can't be opened any more." }
        showList()
    }

    // MARK: Changes

    @objc private func pressed(_ sender: NSButton) { Command(rawValue: sender.identifier?.rawValue ?? "").map(perform) }

    func isAvailable(_ command: Command) -> Bool {
        guard isUsable else { return false }
        let places = list.places
        switch command {
        case .undo: return list.canUndo
        case .redo: return list.canRedo
        case .left, .right, .delete: return !places.isEmpty
        case .keep: return !places.isEmpty && places.count < list.pages.count
        // Pages picked here and there first come together, so that counts as a move too.
        case .earlier, .later:
            guard let first = places.first, let last = places.last else { return false }
            return last - first >= places.count || (command == .earlier ? first > 0 : last < list.pages.count - 1)
        }
    }

    func perform(_ command: Command) {
        guard isAvailable(command) else { return NSSound.beep() }
        switch command {
        case .left: list.turn(by: 270)
        case .right: list.turn(by: 90)
        case .earlier: list.moveSelection(by: -1)
        case .later: list.moveSelection(by: 1)
        case .delete: list.delete()
        case .keep: list.keepOnlySelected()
        case .undo: list.undo()
        case .redo: list.redo()
        }
        showList()
        say(command)
    }

    func selected(places: Set<Int>) {
        list.select(places: places)
        refresh()
    }

    func move(places: [Int], to target: Int) {
        list.move(places: places, to: target)
        showList()
    }

    func moveSelection(by steps: Int) {
        guard isAvailable(steps < 0 ? .earlier : .later) else { return NSSound.beep() }
        list.moveSelection(by: steps)
        showList()
        say(steps < 0 ? .earlier : .later)
    }

    /// VoiceOver says what happened, because the pages themselves only jump to their new places.
    private func say(_ command: Command) {
        let place = list.places.first.map { ", at place \($0 + 1) of \(list.pages.count)" } ?? ""
        let words: String
        switch command {
        case .left: words = "Turned left"
        case .right: words = "Turned right"
        case .earlier, .later: words = "Moved\(place)"
        case .delete, .keep: words = "\(Self.count(list.pages.count)) left"
        case .undo: words = "Undone"
        case .redo: words = "Redone"
        }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func showList() {
        grid.show(list.pages, selected: list.places)
        refresh()
    }

    private static func count(_ pages: Int) -> String { pages == 1 ? "1 page" : "\(pages) pages" }

    private func refresh() {
        for (command, button) in buttons { button.isEnabled = isAvailable(command) }
        action.isEnabled = isUsable && list.canFinish
        guard isUsable else { return status.stringValue = problem.stringValue.isEmpty ? "Opening…" : "" }
        var words = list.pages.isEmpty ? "No pages left. Undo, or cancel." : Self.count(list.pages.count)
        if !list.places.isEmpty { words += ", \(list.places.count) selected" }
        status.stringValue = words
    }

    // MARK: Closing

    @objc private func accepted() {
        guard isUsable, list.canFinish else { return }
        guard let stamp, FileStamp(file) == stamp else {
            isUsable = false
            problem.stringValue = FileManager.default.fileExists(atPath: file.path) ? "The PDF was changed meanwhile. Cancel, and drop it again." : "The PDF isn't there any more."
            return refresh()
        }
        end(.pages(list.pages))
    }

    @objc private func cancelled() { end(nil) }

    func windowWillClose(_ notification: Notification) { end(nil) }

    private func end(_ answer: InputAnswer?) {
        guard let finish else { return }
        self.finish = nil
        thumbnails.stop()
        window.orderOut(nil)
        if NSApp.isActive { previousApp?.activate() }
        finish(self, answer)
    }
}

/// What tells one version of a file from the next.
private struct FileStamp: Equatable {
    let size: Int, changed: Date, number: Int

    init?(_ file: URL) {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: file.path), let size = facts[.size] as? Int,
              let changed = facts[.modificationDate] as? Date, let number = facts[.systemFileNumber] as? Int else { return nil }
        (self.size, self.changed, self.number) = (size, changed, number)
    }
}

/// This app has no menu bar of its own, so the shortcuts are handled here.
private final class PagesNSWindow: NSWindow {
    weak var owner: PagesWindow?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased(), let owner else { return super.performKeyEquivalent(with: event) }
        switch (flags, key) {
        case (.command, "z"): owner.perform(.undo)
        case ([.command, .shift], "z"): owner.perform(.redo)
        case (.command, "l"): owner.perform(.left)
        case (.command, "r"): owner.perform(.right)
        case (.command, "k"): owner.perform(.keep)
        case (.command, "a"): owner.grid.selectAll(nil)
        case (.command, "w"): performClose(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
