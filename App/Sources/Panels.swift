import AppKit
import ConverterCore

/// A see-through window that floats above everything and never takes focus from the app in use.
class FloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(origin: point, size: frame.size)
        setFrameOrigin(WheelGeometry.frame(size: frame.size, near: point, inside: area).origin)
        orderFrontRegardless()
    }

    /// A short fade, or none with Reduce Motion.
    func fadeIn() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 1
        }
    }
}

final class WheelPanel: FloatingPanel {
    let wheel: WheelView
    /// Open for clicks and keys instead of a drag.
    private(set) var isChoosing = false
    private var onChoice: (WheelOption?) -> Void = { _ in }

    init(segments: [WheelOption]) {
        wheel = WheelView(segments: segments)
        super.init(size: wheel.frame.size)
        contentView = wheel
        hasShadow = false
        // Also catch near misses in the transparent corners; otherwise a file released there
        // would land in whatever Finder folder is underneath.
        ignoresMouseEvents = false
        wheel.onChoose = { [weak self] in self?.finish($0) }
        wheel.onFiles = { [weak self] in
            guard let self else { return }
            if self.wheel.tracker.hit != .outside { self.apps.row.chosen = nil }  // Only one thing is highlighted.
            self.updateList()
        }
        wheel.onOpenFile = { [weak self] file in
            guard let self else { return }
            self.finish(nil)
            self.onOpenFile?(file)
        }
        wheel.listFrame = { [weak self] row in
            guard let self, self.files.isVisible else { return nil }
            let list = self.files.list
            return self.wheel.convert(self.convertFromScreen(self.files.convertToScreen(list.convert(list.frame(of: row), to: nil))), from: nil)
        }
        files.list.onPoint = { [weak self] in self?.wheel.pointAtFile($0) }
        files.list.onOpen = { [weak self] in self?.wheel.openFile($0) }
        files.list.onDrag = { [weak self] row, frame, event in
            guard let self else { return }
            self.wheel.dragFile(row, from: self.files.list, frame, event)
        }
        wheel.drag.onMove = { [weak self] in
            self?.apps.close(forgetting: false)  // An app takes no files, and the bin may need the room.
            self?.follow($0)
        }
        wheel.onResize = { [weak self] in self?.updateApps() }
        wheel.takesKey = { [weak self] in self?.appsTake($0) ?? false }
        apps.row.onPoint = { [weak self] in self?.pointAtApp($0) }
        apps.row.onOpen = { [weak self] in self?.openApp($0) }
        wheel.drag.onEnd = { [weak self] in self?.dragEnded($0, $1) }
    }

    // MARK: Recent files

    /// A recent file was clicked.
    var onOpenFile: ((URL) -> Void)?
    /// A recent file is on its way out of the ring or the list.
    var isDraggingOut: Bool { wheel.drag.isRunning }

    /// Shift was pressed on that way: the folders make room for the wheel that converts.
    func handOverDrag() {
        guard isDraggingOut else { return }
        wheel.drag.handOver()
        finish(nil)
    }
    /// The list beside the wheel, if the owner chose that instead of the ring.
    let files = FileListPanel()

    // MARK: Open apps

    /// An open app was clicked, or the shortcut was let go over it.
    var onOpenApp: ((OpenApp) -> Void)?
    let apps = OpenAppsPanel()
    private var middle: NSPoint { NSPoint(x: frame.midX, y: frame.midY) }
    private var area: NSRect { (screen ?? NSScreen.main)?.visibleFrame ?? frame }

    /// After `choose`: shows them as long as the wheel is open.
    func offer(apps open: [OpenApp], isBeside: Bool) {
        guard isChoosing, !open.isEmpty else { return }
        apps.show(open, isBeside: isBeside, wheel: middle, radius: wheel.tracker.visibleRadius, fullRadius: wheel.tracker.fullRadius, inside: area)
    }

    private func updateApps() { if apps.isVisible, isChoosing { apps.follow(middle, radius: wheel.glassRadius, inside: area) } }

    private func pointAtApp(_ place: Int?) {
        guard isChoosing, !isDraggingOut else { return }
        if place != nil { wheel.leaveWheel() }
        apps.row.chosen = place
    }

    private func openApp(_ place: Int) {
        guard isChoosing, apps.row.apps.indices.contains(place) else { return }
        let app = apps.row.apps[place]
        finish(nil)
        onOpenApp?(app)
    }

    /// Down goes from the wheel to the apps, the arrows move among them, and up from the first line goes back.
    private func appsTake(_ event: NSEvent) -> Bool {
        guard apps.isVisible, !isDraggingOut else { return false }
        let row = apps.row
        guard let chosen = row.chosen else {
            guard event.keyCode == 125, case .segment = wheel.tracker.hit else { return false }
            pointAtApp(0)
            return sayApp()
        }
        switch event.keyCode {
        case 123: _ = row.step(-1, 0)
        case 124: _ = row.step(1, 0)
        case 125: _ = row.step(0, 1)
        case 126: if !row.step(0, -1) { row.chosen = nil; return false }
        case 48: row.chosen = (chosen + (event.modifierFlags.contains(.shift) ? row.apps.count - 1 : 1)) % row.apps.count
        case 36, 76, 49: openApp(chosen); return true
        default: return false
        }
        return sayApp()
    }

    /// The keyboard stays with the wheel, so VoiceOver is told which app it is.
    private func sayApp() -> Bool {
        if let place = apps.row.chosen { NSAccessibility.post(element: wheel, notification: .announcementRequested, userInfo: [.announcement: apps.row.apps[place].name, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
        return true
    }

    private func updateList() {
        guard wheel.tracker.style == .list, isChoosing, let open = wheel.tracker.files?.slice, !wheel.files.isEmpty else {
            if wheel.tracker.style == .list, files.isVisible { files.orderOut(nil) }
            return
        }
        let radius = wheel.tracker.visibleRadius
        var taken = NSRect(x: frame.midX - radius, y: frame.midY - radius, width: 2 * radius, height: 2 * radius), onLeft = cos(wheel.tracker.ring.midAngle(of: open)) < -0.01
        if apps.isVisible, [.left, .right].contains(apps.side) {
            // The apps are beside the wheel too, so the list goes to the other side, or beyond them if there is no room.
            onLeft = apps.side == .right
            (taken.origin.x, taken.size.width) = (min(taken.minX, apps.frame.minX), max(taken.maxX, apps.frame.maxX) - min(taken.minX, apps.frame.minX))
        }
        files.show(wheel.files, beside: taken, onLeft: onLeft, inside: area)
        files.list.chosen = wheel.tracker.file
        files.list.leaving = wheel.drag.place
    }

    /// Let go where nothing takes it: over the wheel or the list, they stay open for another try.
    private func dragEnded(_ wasTaken: Bool, _ point: NSPoint) {
        reveal?.end()
        bin.disappear()
        let isBack = wheel.distance(convertPoint(fromScreen: point)) <= wheel.tracker.visibleRadius || wheel.tracker.style == .list && files.frame.contains(point)
        guard !wasTaken, isBack, isChoosing else { return finish(nil) }
        wheel.leaveWheel()
        makeKey()
        if !apps.row.apps.isEmpty {
            updateApps()
            apps.follow(middle, radius: wheel.tracker.visibleRadius, inside: area)
            apps.orderFrontRegardless()
        }
    }

    /// Keys go to the wheel, while Finder stays the app in use and gets them back afterwards.
    override var canBecomeKey: Bool { isChoosing }

    /// After `offer`. Calls back once, with nil for Cancel, Escape or a click somewhere else.
    func choose(near point: NSPoint, opensFolders: Bool = false, then use: @escaping (WheelOption?) -> Void) {
        onChoice = use
        isChoosing = true
        wheel.opensFolders = opensFolders
        wheel.isChoosing = true
        show(near: point)
        makeKey()
        makeFirstResponder(wheel)
        NSAccessibility.post(element: wheel, notification: .focusedUIElementChanged)
    }

    func cancelChoice() { finish(nil) }

    /// The shortcut was let go with the pointer here: like a click.
    func letGo(at point: NSPoint) {
        guard isChoosing, !isDraggingOut else { return }
        if apps.isVisible, apps.frame.contains(point) {
            if let place = apps.app(at: point) { openApp(place) }
            return
        }
        if files.isVisible, files.frame.contains(point) {
            let list = files.list
            if let row = list.place(at: list.convert(files.convertPoint(fromScreen: point), from: nil)) { wheel.openFile(row) }
            return
        }
        let place = wheel.convert(convertPoint(fromScreen: point), from: nil)
        wheel.click(CGPoint(x: place.x - wheel.bounds.midX, y: place.y - wheel.bounds.midY))
    }

    private func finish(_ option: WheelOption?) {
        guard isChoosing else { return }
        isChoosing = false
        wheel.isChoosing = false
        apps.close(forgetting: true)
        updateList()
        wheel.shelf.rest(on: nil)
        let use = onChoice
        onChoice = { _ in }
        fadeOut(cancelled: option == nil && wheel.isCancelling)
        use(option)
    }

    override func resignKey() {
        super.resignKey()
        // While a file is dragged out, another app may get the keyboard. The end of the drag decides.
        if !isDraggingOut { finish(nil) }
    }

    /// Two levels need a larger window, so call this before `show(near:)`.
    func offer(_ options: [WheelOption], favourites: Set<String> = [], files: RecentFilesStyle = .off) {
        finish(nil)  // A drag began while it was open for a click.
        closing?.invalidate()
        closing = nil
        alphaValue = 1
        wheel.show(options, favourites: favourites, files: files)
        setContentSize(wheel.wantedSize)
        bin.disappear()
        reveal = nil
    }

    // MARK: The bin beside it

    let bin = BinPanel()
    private var reveal: BinReveal?

    /// After `show(near:)`: the bin appears once the file is dragged off the wheel.
    func offerBin() { reveal = BinReveal() }

    /// Called while a file is dragged. `point` is on the screen.
    func follow(_ point: NSPoint) {
        guard isVisible, !isClosing, var reveal else { return }
        // The list counts as part of the wheel.
        let isOnList = files.isVisible && files.frame.contains(point)
        reveal.move(isOnList ? 0 : wheel.distance(convertPoint(fromScreen: point)), radius: wheel.tracker.visibleRadius)
        self.reveal = reveal
        guard reveal.isShown else { return bin.disappear() }
        let area = (screen ?? NSScreen.main)?.visibleFrame ?? frame
        bin.appear(at: BinReveal.center(wheel: NSPoint(x: frame.midX, y: frame.midY), fullRadius: wheel.tracker.fullRadius, binRadius: BinPanel.radius, inside: area))
    }

    /// A drop here may still arrive a moment after the button came up.
    func takesDrop(at point: NSPoint) -> Bool { frame.contains(point) || bin.isVisible && bin.frame.contains(point) }

    private var closing: Timer?
    var isClosing: Bool { closing != nil }

    func isOnHub(_ point: NSPoint) -> Bool { wheel.isOnHub(convertPoint(fromScreen: point)) }

    /// The wheel closes into its middle, a little slower after Cancel, or is gone at once with Reduce Motion.
    func fadeOut(cancelled: Bool = false) {
        reveal = nil
        bin.disappear()
        guard isVisible, !isClosing else { return }
        guard !wheel.reducesMotion() else {
            orderOut(nil)
            return wheel.closeFiles()
        }
        if cancelled { wheel.showCancelled() }
        NSAnimationContext.runAnimationGroup { context in  // Ends the fade from opening.
            context.duration = 0
            animator().alphaValue = 1
        }
        wheel.fold(0)
        let length = cancelled ? 0.34 : 0.22, began = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let progress = min((ProcessInfo.processInfo.systemUptime - began) / length, 1)
            self.wheel.fold(CGFloat(progress * progress * (3 - 2 * progress)))
            // Solid until it is small: a fade from the start would hide the movement.
            self.alphaValue = CGFloat(min((1 - progress) / 0.25, 1))
            guard progress == 1 else { return }
            timer.invalidate()
            self.closing = nil
            self.orderOut(nil)
            self.wheel.closeFiles()
        }
        RunLoop.main.add(timer, forMode: .common)
        closing = timer
    }
}

/// The small message shown after a drop. It goes by itself; Close or a click anywhere on it does it sooner.
final class MessagePanel: FloatingPanel {
    private var hideTimer: Timer?

    init() { super.init(size: NSSize(width: 100, height: 40)) }

    private var offer: ShareOffer?
    private(set) var shareButton: NSButton?
    private var seconds: TimeInterval?
    private var isSharing = false
    private(set) var warnings: [String] = []

    /// It often appears right under the pointer, where the files were dropped. That alone doesn't keep it open.
    private var beganUnderPointer = false
    private var buttons: [NSButton] = []
    /// Replaced in tests. On the screen.
    var pointer = { NSEvent.mouseLocation }

    private var onCopy: (() -> Void)?
    @objc func copyPressed() { onCopy?() }

    /// With `copy`, there is a button that makes the result ready to paste. With `share`, there is a Share button. The message then stays while someone points at it or the list of ways to share is open.
    func show(_ feedback: Feedback, symbol: String, near point: NSPoint, for seconds: TimeInterval?, share: ShareOffer? = nil, copy: (() -> Void)? = nil) {
        hideTimer?.invalidate()
        isSharing = false
        offer = share
        warnings = feedback.warnings
        onCopy = copy
        let close = warnings.isEmpty && copy == nil ? PanelButton(symbol: "xmark", "Close", target: self, action: #selector(closePressed)) : PanelButton("Close", target: self, action: #selector(closePressed))
        close.toolTip = "Close"
        shareButton = share.map { $0.isSuggested ? PanelButton("Share…", .main, target: self, action: #selector(sharePressed)) : PanelButton(symbol: "square.and.arrow.up", "Share", target: self, action: #selector(sharePressed)) }
        shareButton?.setAccessibilityLabel(share.map { "Share \(ShareOffer.name($0.files))" })
        shareButton?.toolTip = shareButton?.accessibilityLabel()
        self.seconds = seconds.map { share == nil ? $0 : max($0, share?.isSuggested == true ? 8 : 3) }
        working = nil
        isMovableByWindowBackground = !warnings.isEmpty
        let copyButton = copy.map { _ in PanelButton("Copy It", .main, target: self, action: #selector(copyPressed)) }
        buttons = [shareButton, copyButton, close].compactMap { $0 }
        let content = Self.makeView(feedback, symbol: symbol, buttons: buttons)
        contentView = content
        if share != nil { content.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
        setContentSize(content.fittingSize)
        show(near: point)
        beganUnderPointer = frame.contains(pointer())
        invalidateShadow()
        hide(after: self.seconds)
        if !warnings.isEmpty, let app = NSApp {
            NSAccessibility.post(element: app, notification: .announcementRequested, userInfo: [.announcement: ([feedback.title] + warnings).joined(separator: ". "), .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    @objc private func closePressed() { orderOut(nil) }

    var isStaying: Bool { hideTimer?.isValid != true }

    private func hide(after seconds: TimeInterval?) {
        hideTimer?.invalidate()
        hideTimer = seconds.map { seconds in
            Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.hideUnlessAboutToClick() }
        }
    }

    /// Never from under a pointer that is on one of the buttons.
    private func hideUnlessAboutToClick() {
        let point = convertPoint(fromScreen: pointer())
        if buttons.contains(where: { $0.window === self && $0.convert($0.bounds, to: nil).contains(point) }) { hide(after: 1) } else { orderOut(nil) }
    }

    override func mouseEntered(with event: NSEvent) { pointerEntered() }
    override func mouseExited(with event: NSEvent) { pointerLeft() }

    func pointerEntered() { if offer != nil, working == nil, !beganUnderPointer { hideTimer?.invalidate() } }
    func pointerLeft() {
        beganUnderPointer = false
        if offer != nil, working == nil, !isSharing { hide(after: seconds.map { min($0, 1.5) }) }
    }

    @objc func sharePressed() {
        guard let offer, let shareButton, !isSharing else { return }
        let files = offer.present
        guard !files.isEmpty else {
            return show(Feedback(title: "Nothing to share", details: ["\(ShareOffer.name(offer.files)) isn't there any more."], isFailure: true), symbol: "questionmark", near: NSPoint(x: frame.midX, y: frame.midY), for: 5)
        }
        hideTimer?.invalidate()
        isSharing = true
        let previous = NSWorkspace.shared.frontmostApplication
        // Beside a warning, never over it.
        offer.sheet.show(files, from: warnings.isEmpty ? shareButton : contentView ?? shareButton) { [weak self] isChosen in
            guard let self, self.isSharing, self.shareButton === shareButton else { return }
            self.isSharing = false
            if self.warnings.isEmpty { self.orderOut(nil) }
            // The list made this app the active one.
            if !isChosen, NSApp?.isActive == true, let previous, previous.processIdentifier != getpid() { previous.activate() }
        }
    }

    /// Click a finished message to dismiss it. A working one has buttons for that, and so has a warning.
    override func mouseDown(with event: NSEvent) { if isSharing { return } else if working == nil, warnings.isEmpty { orderOut(nil) } else { super.mouseDown(with: event) } }

    /// Set while this shows work in progress.
    private(set) var working: WorkingView?

    /// Stays until the result replaces it, and can be dragged out of the way.
    /// If nothing was reported after `patience` seconds, it adds that this can take a while.
    func showWorking(_ title: String, near point: NSPoint, patience: TimeInterval = 6, onStop: @escaping () -> Void = {}) {
        hideTimer?.invalidate()
        (offer, shareButton, isSharing, warnings, onCopy) = (nil, nil, false, [], nil)
        let view = WorkingView(title: title)
        view.onStop = onStop
        view.onHide = { [weak self] in self?.orderOut(nil) }
        working = view
        isMovableByWindowBackground = true
        let glass = GlassBackground.wrap(view, cornerRadius: WashView.radius)
        contentView = glass
        setContentSize(view.frame.size)
        show(near: point)
        invalidateShadow()
        hideTimer = Timer.scheduledTimer(withTimeInterval: patience, repeats: false) { [weak view] _ in view?.becomePatient() }
    }

    static func makeView(_ feedback: Feedback, symbol: String, buttons: [NSButton] = []) -> NSView {
        let icon = Badge(symbol, isFailure: feedback.isFailure)
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let title = NSTextField(labelWithString: feedback.title)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        let lines = feedback.details.map { text -> NSTextField in
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = .systemFont(ofSize: 12)
            field.textColor = .labelColor
            field.isSelectable = false
            let width = min(320, ceil(field.attributedStringValue.size().width) + 6)
            field.preferredMaxLayoutWidth = width
            field.widthAnchor.constraint(equalToConstant: width).isActive = true
            return field
        }
        let warnings = feedback.warnings.isEmpty ? [] : [WarningBox(feedback.warnings)]
        let text = NSStackView(views: [title] + warnings + lines)
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 4
        icon.translatesAutoresizingMaskIntoConstraints = false
        text.translatesAutoresizingMaskIntoConstraints = false

        let background = WashView()
        let shrink = background.heightAnchor.constraint(equalToConstant: 0)
        shrink.priority = .fittingSizeCompression
        background.addSubview(icon)
        background.addSubview(text)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            icon.topAnchor.constraint(equalTo: background.topAnchor, constant: 15),
            icon.bottomAnchor.constraint(lessThanOrEqualTo: background.bottomAnchor, constant: -15),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 13),
            text.topAnchor.constraint(greaterThanOrEqualTo: background.topAnchor, constant: 14),
            text.bottomAnchor.constraint(lessThanOrEqualTo: background.bottomAnchor, constant: -14),
            text.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            shrink,
            title.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
        if !buttons.isEmpty {
            // A picture goes beside the other button; two buttons with words go above each other.
            let isRow = buttons.contains { ($0 as? LookButton)?.symbol != nil }
            let column = NSStackView(views: buttons)
            column.orientation = isRow ? .horizontal : .vertical
            column.spacing = isRow ? 2 : 6
            column.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(column)
            let width = buttons.map(\.intrinsicContentSize.width).max()!
            for button in buttons {
                button.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: isRow ? button.intrinsicContentSize.width : width), button.heightAnchor.constraint(equalToConstant: button.intrinsicContentSize.height)])
            }
            NSLayoutConstraint.activate([
                column.leadingAnchor.constraint(equalTo: text.trailingAnchor, constant: 12), column.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -14),
                column.centerYAnchor.constraint(equalTo: background.centerYAnchor), column.topAnchor.constraint(greaterThanOrEqualTo: background.topAnchor, constant: 10),
            ])
        } else {
            text.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -18).isActive = true
        }
        background.setFrameSize(background.fittingSize)
        return GlassBackground.wrap(background, cornerRadius: WashView.radius)
    }
}

/// What someone should know before passing a result on. All of it can be read: a long list scrolls.
final class WarningBox: NSView {
    static let width: CGFloat = 320, tallest: CGFloat = 240
    let scroll = NSScrollView()
    let label: NSTextField

    init(_ warnings: [String]) {
        label = NSTextField(wrappingLabelWithString: warnings.joined(separator: "\n"))
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        label.isSelectable = false
        label.setAccessibilityLabel("Warning. " + warnings.joined(separator: ". "))
        let needed = height(Self.width - 46), shown = min(needed, Self.tallest)
        scroll.frame = NSRect(x: 36, y: 8, width: Self.width - 42, height: shown)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = needed > shown
        scroll.autohidesScrollers = false
        scroll.scrollerStyle = needed > shown ? .legacy : .overlay
        let inside = scroll.contentSize.width - 4  // Less with a scroll bar.
        label.frame = NSRect(x: 0, y: 0, width: inside, height: height(inside))
        scroll.documentView = label
        label.scroll(NSPoint(x: 0, y: label.isFlipped ? 0 : label.frame.height))
        let sign = NSImageView(image: Look.icon("exclamationmark.triangle.fill", 14, .bold, .systemOrange) ?? NSImage())
        sign.frame = NSRect(x: 9, y: shown - 10, width: 20, height: 18)
        [scroll, sign].forEach(addSubview)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        heightAnchor.constraint(equalToConstant: shown + 16).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func height(_ width: CGFloat) -> CGFloat { ceil(label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 100_000)).height) }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.systemOrange.withAlphaComponent(0.18).setFill()
        path.fill()
        (Look.isContrastWanted ? NSColor.labelColor : NSColor.systemOrange.withAlphaComponent(0.6)).setStroke()
        path.stroke()
    }
}

/// A faint wash that keeps text readable on glass; solid with Reduce Transparency.
class WashView: NSView {
    static let radius: CGFloat = 24

    override func draw(_ dirtyRect: NSRect) {
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        NSColor.windowBackgroundColor.withAlphaComponent(opaque ? 1 : 0.4).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Self.radius, yRadius: Self.radius).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
