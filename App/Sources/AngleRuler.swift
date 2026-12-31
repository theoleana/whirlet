import AppKit
import ConverterCore

/// A ruler of degrees that is pulled left and right under a mark, to straighten a picture.
final class AngleRuler: NSView {
    /// Clockwise.
    var angle = 0.0 {
        didSet {
            guard angle != oldValue else { return }
            needsDisplay = true
            setAccessibilityValue(Self.words(angle))
        }
    }
    var isEnabled = true { didSet { needsDisplay = true } }
    /// Called with a new angle, and whether more is to come from the same drag.
    var onTurn: (_ angle: Double, _ isGoingOn: Bool) -> Void = { _, _ in }

    private static let step: CGFloat = 10
    private var drag: (x: CGFloat, angle: Double)?
    private var scrolled: Double?

    init() {
        super.init(frame: .zero)
        toolTip = "Pull to straighten the picture. Double-click for 0°."
        setContentHuggingPriority(.required, for: .vertical)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Straighten")
        setAccessibilityValue(Self.words(0))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 44) }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .resizeLeftRight) } }

    /// Such as "−2°" or "1.5°".
    static func words(_ angle: Double) -> String {
        let tenths = Int((abs(angle) * 10).rounded())
        return (angle < 0 && tenths > 0 ? "−" : "") + (tenths % 10 == 0 ? "\(tenths / 10)°" : "\(tenths / 10).\(tenths % 10)°")
    }

    override func draw(_ dirtyRect: NSRect) {
        let middle = bounds.midX, top: CGFloat = 22, half = min(300, bounds.width / 2), fade: CGFloat = isEnabled ? 1 : 0.35
        for degree in Int(PictureCrop.angles.lowerBound)...Int(PictureCrop.angles.upperBound) {
            let x = middle + (CGFloat(degree) - angle) * Self.step, far = abs(x - middle) / half
            guard far < 1 else { continue }
            let isLong = degree % 5 == 0
            NSColor.labelColor.withAlphaComponent((1 - far) * (isLong ? 0.8 : 0.35) * fade).setFill()
            NSRect(x: x - 0.5, y: top + (isLong ? 0 : 4), width: 1, height: isLong ? 14 : 10).fill(using: .sourceOver)
        }
        // Where 0 is, also when another number is under the mark.
        let zero = middle - angle * Self.step
        if abs(zero - middle) < half {
            NSColor.labelColor.withAlphaComponent(0.6 * fade).setFill()
            NSBezierPath(ovalIn: NSRect(x: zero - 1.75, y: top + 16.5, width: 3.5, height: 3.5)).fill()
        }
        Look.accent.withAlphaComponent(fade).setFill()
        NSBezierPath(roundedRect: NSRect(x: middle - 1.25, y: top - 4, width: 2.5, height: 22), xRadius: 1.25, yRadius: 1.25).fill()
        let words = NSAttributedString(string: Self.words(angle), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor.withAlphaComponent(fade)])
        words.draw(at: NSPoint(x: middle - words.size().width / 2, y: 0))
    }

    /// Tenths of a degree, and 0 is easy to hit.
    private func send(_ wanted: Double, isGoingOn: Bool) {
        let limits = PictureCrop.angles, tenths = (min(max(wanted, limits.lowerBound), limits.upperBound) * 10).rounded() / 10
        angle = abs(tenths) < 0.45 && isGoingOn ? 0 : tenths
        onTurn(angle, isGoingOn)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            drag = nil
            return send(0, isGoingOn: false)
        }
        drag = (event.locationInWindow.x, angle)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        send(drag.angle - (event.locationInWindow.x - drag.x) / Self.step, isGoingOn: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        onTurn(angle, false)
    }

    /// Two fingers on a trackpad pull the ruler too.
    override func scrollWheel(with event: NSEvent) {
        guard isEnabled, event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) || scrolled != nil else { return super.scrollWheel(with: event) }
        if event.phase == .began { scrolled = angle }
        guard let from = scrolled else { return }  // Not while it rolls on by itself.
        let now = from - event.scrollingDeltaX / Self.step
        scrolled = now
        send(now, isGoingOn: true)
        if event.phase == .ended || event.phase == .cancelled {
            scrolled = nil
            onTurn(angle, false)
        }
    }

    override func keyDown(with event: NSEvent) {
        let ways = [NSLeftArrowFunctionKey: -1.0, NSDownArrowFunctionKey: -1, NSRightArrowFunctionKey: 1, NSUpArrowFunctionKey: 1]
        guard isEnabled, let key = event.charactersIgnoringModifiers?.unicodeScalars.first, let way = ways[Int(key.value)] else { return super.keyDown(with: event) }
        send(angle + way * (event.modifierFlags.contains(.shift) ? 1 : 0.1), isGoingOn: false)
    }

    override func accessibilityPerformIncrement() -> Bool { send(angle + 1, isGoingOn: false); return true }
    override func accessibilityPerformDecrement() -> Bool { send(angle - 1, isGoingOn: false); return true }
}
