import AppKit
import ConverterCore

/// Asks for a password after a drop, in a small ordinary window. Escape, Cancel and the close button all cancel.
final class InputWindow: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    let panel: NSPanel
    let first = NSSecureTextField()
    let second = NSSecureTextField()
    let action: NSButton
    let problem = NSTextField(labelWithString: "")
    private let request: InputRequest
    private var previousApp: NSRunningApplication?
    private var finish: ((InputWindow, Secret?) -> Void)?

    /// `finish` is called once, with nil if the user cancelled.
    init(_ request: InputRequest, finish: @escaping (InputWindow, Secret?) -> Void) {
        self.request = request
        self.finish = finish
        action = NSButton(title: request.button, target: nil, action: nil)
        panel = InputPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()

        let title = NSTextField(labelWithString: request.title)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        var rows: [NSView] = [title]
        if let hint = request.hint {
            let label = NSTextField(wrappingLabelWithString: hint)
            label.isSelectable = false
            label.preferredMaxLayoutWidth = 300
            rows.append(label)
        }
        first.placeholderString = "Password"
        second.placeholderString = "Same password again"
        for field in request.confirm ? [first, second] : [first] {
            field.delegate = self
            field.setAccessibilityLabel(field.placeholderString)
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
            rows.append(field)
        }
        problem.textColor = .systemRed
        problem.font = .systemFont(ofSize: 11)
        problem.lineBreakMode = .byWordWrapping
        problem.maximumNumberOfLines = 2
        problem.widthAnchor.constraint(equalToConstant: 300).isActive = true
        problem.heightAnchor.constraint(equalToConstant: 28).isActive = true
        rows.append(problem)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        action.target = self
        action.action = #selector(accepted)
        action.keyEquivalent = "\r"
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [space, cancel, action])
        buttons.widthAnchor.constraint(equalToConstant: 300).isActive = true
        rows.append(buttons)

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 18, right: 20)
        panel.contentView = stack
        panel.setContentSize(stack.fittingSize)
        panel.title = Build.name
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.initialFirstResponder = first
        check()
    }

    func ask(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        panel.setFrameOrigin(WheelGeometry.frame(size: panel.frame.size, near: point, inside: screen?.visibleFrame ?? .zero).origin)
        previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)  // Typing must go here, not to Finder.
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(first)
    }

    func controlTextDidChange(_ notification: Notification) { check() }

    private func check() {
        let typed = request.typed(first.stringValue, repeated: second.stringValue)
        action.isEnabled = typed.ready
        problem.stringValue = typed.message ?? ""
    }

    @objc private func accepted() {
        guard request.typed(first.stringValue, repeated: second.stringValue).ready else { return }
        let answer = Secret(first.stringValue)
        setBusy(true)
        DispatchQueue.global(qos: .userInitiated).async { [request] in
            let trouble = request.check(answer)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.finish != nil else { return }  // Cancelled meanwhile.
                self.setBusy(false)
                guard let trouble else { return self.end(answer) }
                self.problem.stringValue = trouble
                self.panel.makeFirstResponder(self.first)  // Selects the text, so typing replaces it.
            }
        }
    }

    private func setBusy(_ busy: Bool) {
        action.isEnabled = !busy
        first.isEnabled = !busy
        second.isEnabled = !busy
    }

    @objc private func cancelled() { end(nil) }

    func windowWillClose(_ notification: Notification) { end(nil) }

    private func end(_ answer: Secret?) {
        guard let finish else { return }
        self.finish = nil
        first.stringValue = ""
        second.stringValue = ""
        panel.orderOut(nil)
        if NSApp.isActive { previousApp?.activate() }  // Back to where the drag came from.
        finish(self, answer)
    }
}

/// This app has no Edit menu, so the usual shortcuts, Paste above all, need help to reach the field.
private final class InputPanel: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            let actions = ["v": #selector(NSText.paste(_:)), "x": #selector(NSText.cut(_:)), "a": #selector(NSText.selectAll(_:))]
            if let action = event.charactersIgnoringModifiers.flatMap({ actions[$0] }), NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}
