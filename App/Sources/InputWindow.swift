import AppKit
import ConverterCore

/// Asks for a password, a size limit, a line of text, a start and end, one of several choices or a picture size after a drop, in a small ordinary window. Escape, Cancel and the close button all cancel.
final class InputWindow: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    let panel: NSPanel
    let first = NSSecureTextField()
    let second = NSSecureTextField()
    /// The size limit in MB, and buttons that fill it in.
    let amount = NSTextField()
    let presets = NSSegmentedControl()
    let line = NSTextField()
    let from = NSTextField()
    let to = NSTextField()
    /// Under From and To: how long it is, and how long the kept part.
    let lengths = NSTextField(labelWithString: "")
    /// One for each choice.
    private(set) var radios: [NSButton] = []
    let sizes = NSPopUpButton()
    let width = NSTextField()
    let height = NSTextField()
    let fit = NSSegmentedControl(labels: ["Crop to fill", "Add borders"], trackingMode: .selectOne, target: nil, action: nil)
    let action: NSButton
    let problem = NSTextField(labelWithString: "")
    private let request: InputRequest
    private var previousApp: NSRunningApplication?
    private var finish: ((InputWindow, InputAnswer?) -> Void)?

    /// `finish` is called once, with nil if the user cancelled.
    init(_ request: InputRequest, finish: @escaping (InputWindow, InputAnswer?) -> Void) {
        self.request = request
        self.finish = finish
        action = LookButton(request.button, .main)
        panel = InputPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()

        let title = Look.title(request.title)
        var rows: [NSView] = [title]
        if let hint = request.hint {
            let label = NSTextField(wrappingLabelWithString: hint)
            label.isSelectable = false
            label.preferredMaxLayoutWidth = 300
            rows.append(label)
        }
        if request.isAgreement {
            // The hint says it all.
        } else if let size = request.size {
            rows += sizeRows(size)
        } else if request.time != nil {
            rows += timeRows()
        } else if let choice = request.choice {
            rows.append(choiceRows(choice))
        } else if let picture = request.picture {
            rows += pictureRows(picture)
        } else if let text = request.text {
            line.stringValue = text.suggested
            line.placeholderString = text.placeholder
            line.delegate = self
            line.usesSingleLineMode = true
            line.cell?.isScrollable = true
            line.setAccessibilityLabel(request.title)
            line.widthAnchor.constraint(equalToConstant: 300).isActive = true
            rows.append(line)
        } else {
            first.placeholderString = request.isOptional ? "Password (optional)" : "Password"
            second.placeholderString = "Same password again"
            for field in request.confirm ? [first, second] : [first] {
                field.delegate = self
                field.setAccessibilityLabel(field.placeholderString)
                field.widthAnchor.constraint(equalToConstant: 300).isActive = true
                rows.append(field)
            }
        }
        problem.textColor = .systemRed
        problem.font = .systemFont(ofSize: 11)
        problem.lineBreakMode = .byWordWrapping
        problem.maximumNumberOfLines = 2
        problem.widthAnchor.constraint(equalToConstant: 300).isActive = true
        problem.heightAnchor.constraint(equalToConstant: 28).isActive = true
        rows.append(problem)

        let cancel = LookButton("Cancel", target: self, action: #selector(cancelled))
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
        stack.edgeInsets = NSEdgeInsets(top: 38, left: 20, bottom: 18, right: 20)
        stack.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let size = stack.fittingSize
        Look.dress(panel, stack)
        panel.setContentSize(size)
        panel.title = Build.name
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.initialFirstResponder = field
        (panel as? InputPanel)?.onArrow = { [weak self] in self?.moveChoice(by: $0) ?? false }
        check()
    }

    /// Where typing goes.
    private var field: NSTextField? { request.choice != nil || request.isAgreement ? nil : request.picture != nil ? width : request.size != nil ? amount : request.time != nil ? from : request.text != nil ? line : first }

    func ask(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        panel.setFrameOrigin(WheelGeometry.frame(size: panel.frame.size, near: point, inside: screen?.visibleFrame ?? .zero).origin)
        previousApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)  // Typing must go here, not to Finder.
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func controlTextDidChange(_ notification: Notification) { check() }

    private static func words(_ megabytes: Double) -> String {
        megabytes == megabytes.rounded() ? String(Int(megabytes)) : String(megabytes)
    }

    private func sizeRows(_ size: SizeQuestion) -> [NSView] {
        presets.segmentCount = size.presets.count
        presets.trackingMode = .selectOne
        presets.selectedSegmentBezelColor = Look.accent
        presets.target = self
        presets.action = #selector(presetChosen)
        for (index, preset) in size.presets.enumerated() { presets.setLabel("\(Self.words(preset)) MB", forSegment: index) }
        amount.stringValue = Self.words(size.suggested)
        amount.alignment = .right
        amount.delegate = self
        amount.setAccessibilityLabel("Limit in MB")
        amount.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let custom = NSStackView(views: [NSTextField(labelWithString: "Limit:"), amount, NSTextField(labelWithString: "MB")])
        let scope = NSTextField(labelWithString: size.perFile ? "The limit is for each file, not for all of them together." : "The limit is for the finished file.")
        scope.font = .systemFont(ofSize: 11)
        scope.textColor = .secondaryLabelColor
        return (size.presets.isEmpty ? [] : [presets]) + [custom, scope]
    }

    private func timeRows() -> [NSView] {
        for (field, empty, label) in [(from, "Beginning", "From"), (to, "End", "To")] {
            field.placeholderString = empty
            field.delegate = self
            field.setAccessibilityLabel(label)
            field.widthAnchor.constraint(equalToConstant: 100).isActive = true
        }
        lengths.font = .systemFont(ofSize: 11)
        lengths.textColor = .secondaryLabelColor
        return [NSStackView(views: [NSTextField(labelWithString: "From:"), from, NSTextField(labelWithString: "To:"), to]), lengths]
    }

    private func showLengths(_ time: TimeQuestion, _ answer: InputAnswer?) {
        var words = [time.length.map { "Length: \(TimeQuestion.words($0))." } ?? "Type times such as 1:30."]
        if case .timeRange(let range) = answer, let end = range.end ?? time.length { words.append("Keeps \(TimeQuestion.words(end - range.start)).") }
        lengths.stringValue = words.joined(separator: " ")
    }

    private func choiceRows(_ question: ChoiceQuestion) -> NSView {
        radios = question.choices.map { NSButton(radioButtonWithTitle: $0.title, target: self, action: #selector(radioChosen)) }
        if radios.indices.contains(question.firstIndex) { radios[question.firstIndex].state = .on }
        let rows = zip(question.choices, radios).map { choice, radio -> [NSView] in
            let icon = NSImageView()
            icon.image = choice.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            icon.contentTintColor = .secondaryLabelColor
            icon.setAccessibilityElement(false)
            return question.choices.contains { $0.symbol != nil } ? [icon, radio] : [radio]
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        return grid
    }

    /// The buttons are in separate cells, so they don't switch each other off by themselves.
    @objc private func radioChosen(_ sender: NSButton) { radios.forEach { $0.state = $0 === sender ? .on : .off } }

    private func moveChoice(by steps: Int) -> Bool {
        guard action.isEnabled, let now = radios.firstIndex(where: { $0.state == .on }) else { return false }
        let next = min(max(now + steps, 0), radios.count - 1)
        radioChosen(radios[next])
        NSAccessibility.post(element: radios[next], notification: .focusedUIElementChanged)
        return true
    }

    private func pictureRows(_ question: PictureSizeQuestion) -> [NSView] {
        sizes.addItem(withTitle: "Own size")
        // Added by hand: a menu made from titles drops the second of two equal ones.
        for preset in question.presets { sizes.menu?.addItem(withTitle: "\(preset.title) (\(preset.width) × \(preset.height))", action: nil, keyEquivalent: "") }
        sizes.target = self
        sizes.action = #selector(sizeChosen)
        sizes.setAccessibilityLabel("Common sizes")
        for (field, label) in [(width, "Width"), (height, "Height")] {
            field.placeholderString = "Auto"
            field.alignment = .right
            field.delegate = self
            field.setAccessibilityLabel("\(label) in pixels")
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        fit.selectedSegment = 0
        fit.selectedSegmentBezelColor = Look.accent
        fit.setAccessibilityLabel("If the shape is different")
        let words = NSTextField(labelWithString: "Leave one empty to keep the shape." + (question.original.map { " Now: \($0.width) × \($0.height)." } ?? ""))
        words.font = .systemFont(ofSize: 11)
        words.textColor = .secondaryLabelColor
        let sides = NSStackView(views: [NSTextField(labelWithString: "Width:"), width, NSTextField(labelWithString: "Height:"), height, NSTextField(labelWithString: "pixels")])
        return (question.presets.isEmpty ? [] : [sizes]) + [sides, words, fit]
    }

    @objc private func sizeChosen() {
        guard let presets = request.picture?.presets, presets.indices.contains(sizes.indexOfSelectedItem - 1) else { return }
        let preset = presets[sizes.indexOfSelectedItem - 1]
        (width.stringValue, height.stringValue) = (String(preset.width), String(preset.height))
        check()
    }

    @objc private func presetChosen() {
        guard let size = request.size, size.presets.indices.contains(presets.selectedSegment) else { return }
        amount.stringValue = Self.words(size.presets[presets.selectedSegment])
        check()
    }

    /// What is typed, if it can be used, and otherwise what to say about it.
    private var typed: (answer: InputAnswer?, message: String?) {
        if request.isAgreement { return (.agreed, nil) }
        if request.size != nil {
            switch SizeQuestion.bytes(from: amount.stringValue) {
            case .success(let bytes): return (.sizeLimit(bytes), nil)
            case .failure(let error): return (nil, error.message)
            }
        }
        if let choice = request.choice {
            return (radios.firstIndex { $0.state == .on }.map { .choice(choice.choices[$0].id) }, nil)
        }
        if request.picture != nil {
            switch PictureSizeQuestion.size(width: width.stringValue, height: height.stringValue, fit: fit.selectedSegment == 1 ? .border : .crop) {
            case .success(let size): return (.pictureSize(size), nil)
            case .failure(let error): return (nil, error.message)
            }
        }
        if let time = request.time {
            switch time.range(from: from.stringValue, to: to.stringValue) {
            case .success(let range): return (.timeRange(range), nil)
            case .failure(let error): return (nil, error.message)
            }
        }
        if request.text != nil {
            switch TextQuestion.text(from: line.stringValue) {
            case .success(let text): return (.text(text), nil)
            case .failure(let error): return (nil, error.message)
            }
        }
        let typed = request.typed(first.stringValue, repeated: second.stringValue)
        return (typed.ready ? .password(Secret(first.stringValue)) : nil, typed.message)
    }

    private func check() {
        let typed = typed
        action.isEnabled = typed.answer != nil
        problem.stringValue = typed.message ?? ""
        if let time = request.time { showLengths(time, typed.answer) }
        if let picture = request.picture {
            var size: PictureSize?
            if case .pictureSize(let typed) = typed.answer { size = typed }
            fit.isEnabled = size?.width != nil && size?.height != nil
            func matches(_ index: Int) -> Bool {
                picture.presets.indices.contains(index) && picture.presets[index].width == size?.width && picture.presets[index].height == size?.height
            }
            // Two presets may have the same size, so keep the chosen one if it still fits.
            if !matches(sizes.indexOfSelectedItem - 1) { sizes.selectItem(at: (picture.presets.indices.first(where: matches) ?? -1) + 1) }
        }
        if let size = request.size {
            var chosen = -1
            if case .sizeLimit(let bytes) = typed.answer {
                chosen = size.presets.firstIndex { Int($0 * Double(SizeQuestion.bytesPerMB)) == bytes } ?? -1
            }
            presets.selectedSegment = chosen
        }
    }

    @objc private func accepted() {
        guard let answer = typed.answer else { return }
        setBusy(true)
        DispatchQueue.global(qos: .userInitiated).async { [request] in
            let trouble: String?
            switch answer {
            case .password(let secret): trouble = secret.reveal().isEmpty ? nil : request.check(secret)
            case .sizeLimit(let bytes): trouble = request.size?.check(bytes)
            case .text(let text): trouble = request.text?.check(text)
            case .timeRange(let range): trouble = request.time?.check(range)
            case .pictureSize(let size): trouble = request.picture?.check(size)
            case .agreed, .choice, .pages, .areas, .signature, .filling, .crop: trouble = nil  // These have windows of their own.
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.finish != nil else { return }  // Cancelled meanwhile.
                self.setBusy(false)
                guard let trouble else { return self.end(answer) }
                self.problem.stringValue = trouble
                self.panel.makeFirstResponder(self.field)  // Selects the text, so typing replaces it.
            }
        }
    }

    private func setBusy(_ busy: Bool) {
        ([action, first, second, amount, presets, line, from, to, sizes, width, height, fit] + radios as [NSControl]).forEach { $0.isEnabled = !busy }
        if !busy, request.picture != nil { check() }
    }

    @objc private func cancelled() { end(nil) }

    func windowWillClose(_ notification: Notification) { end(nil) }

    private func end(_ answer: InputAnswer?) {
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
    /// Gets 1 for down or right and -1 for up or left. False if it has no use for them.
    var onArrow: ((Int) -> Bool)?

    override func keyDown(with event: NSEvent) {
        let steps = [NSEvent.SpecialKey.downArrow: 1, .rightArrow: 1, .upArrow: -1, .leftArrow: -1]
        if let step = event.specialKey.flatMap({ steps[$0] }), onArrow?(step) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            let actions = ["v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)), "a": #selector(NSText.selectAll(_:))]
            if let action = event.charactersIgnoringModifiers.flatMap({ actions[$0] }), NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}
