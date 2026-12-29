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
    }

    /// Keys go to the wheel, while Finder stays the app in use and gets them back afterwards.
    override var canBecomeKey: Bool { isChoosing }

    /// After `offer`. Calls back once, with nil for Cancel, Escape or a click somewhere else.
    func choose(near point: NSPoint, then use: @escaping (WheelOption?) -> Void) {
        onChoice = use
        isChoosing = true
        wheel.isChoosing = true
        show(near: point)
        makeKey()
        makeFirstResponder(wheel)
        NSAccessibility.post(element: wheel, notification: .focusedUIElementChanged)
    }

    private func finish(_ option: WheelOption?) {
        guard isChoosing else { return }
        isChoosing = false
        wheel.isChoosing = false
        let use = onChoice
        onChoice = { _ in }
        fadeOut(cancelled: option == nil && wheel.isCancelling)
        use(option)
    }

    override func resignKey() {
        super.resignKey()
        finish(nil)
    }

    /// Two levels need a larger window, so call this before `show(near:)`.
    func offer(_ options: [WheelOption], favourites: Set<String> = []) {
        finish(nil)  // A drag began while it was open for a click.
        closing?.invalidate()
        closing = nil
        alphaValue = 1
        wheel.show(options, favourites: favourites)
        setContentSize(wheel.wantedSize)
    }

    private var closing: Timer?
    var isClosing: Bool { closing != nil }

    func isOnHub(_ point: NSPoint) -> Bool { wheel.isOnHub(convertPoint(fromScreen: point)) }

    /// The wheel closes into its middle, a little slower after Cancel, or is gone at once with Reduce Motion.
    func fadeOut(cancelled: Bool = false) {
        guard isVisible, !isClosing else { return }
        guard !wheel.reducesMotion() else { return orderOut(nil) }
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
        }
        RunLoop.main.add(timer, forMode: .common)
        closing = timer
    }
}

/// The small message shown after a drop. Click it to dismiss it.
final class MessagePanel: FloatingPanel {
    private var hideTimer: Timer?

    init() { super.init(size: NSSize(width: 100, height: 40)) }

    func show(_ feedback: Feedback, symbol: String, near point: NSPoint, for seconds: TimeInterval?) {
        hideTimer?.invalidate()
        working = nil
        isMovableByWindowBackground = false
        let content = Self.makeView(feedback, symbol: symbol)
        contentView = content
        setContentSize(content.fittingSize)
        show(near: point)
        invalidateShadow()
        hideTimer = seconds.map { seconds in
            Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.orderOut(nil) }
        }
    }

    /// Click a finished message to dismiss it. A working one has buttons for that.
    override func mouseDown(with event: NSEvent) { if working == nil { orderOut(nil) } else { super.mouseDown(with: event) } }

    /// Set while this shows work in progress.
    private(set) var working: WorkingView?

    /// Stays until the result replaces it, and can be dragged out of the way.
    /// If nothing was reported after `patience` seconds, it adds that this can take a while.
    func showWorking(_ title: String, near point: NSPoint, patience: TimeInterval = 6, onStop: @escaping () -> Void = {}) {
        hideTimer?.invalidate()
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

    static func makeView(_ feedback: Feedback, symbol: String) -> NSView {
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
        let text = NSStackView(views: [title] + lines)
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
            text.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -18),
            text.topAnchor.constraint(greaterThanOrEqualTo: background.topAnchor, constant: 14),
            text.bottomAnchor.constraint(lessThanOrEqualTo: background.bottomAnchor, constant: -14),
            text.centerYAnchor.constraint(equalTo: background.centerYAnchor),
            shrink,
            title.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
        background.setFrameSize(background.fittingSize)
        return GlassBackground.wrap(background, cornerRadius: WashView.radius)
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
