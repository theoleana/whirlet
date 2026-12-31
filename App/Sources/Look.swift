import AppKit

/// The colours and shapes that every window of the app shares.
enum Look {
    /// Windows that are open change at once.
    static var theme = Theme.indigo {
        didSet {
            guard theme != oldValue else { return }
            func redraw(_ view: NSView) {
                view.needsDisplay = true
                view.subviews.forEach(redraw)
            }
            NSApplication.shared.windows.compactMap(\.contentView).forEach(redraw)
        }
    }
    static var accent: NSColor { theme.accent }
    static var accentGradient: [NSColor] { [theme.top, theme.bottom] }
    static let greenGradient = [NSColor(srgbRed: 0.24, green: 0.78, blue: 0.54, alpha: 1), NSColor(srgbRed: 0.09, green: 0.62, blue: 0.42, alpha: 1)]
    static let orangeGradient = [NSColor(srgbRed: 1, green: 0.65, blue: 0.25, alpha: 1), NSColor(srgbRed: 0.93, green: 0.45, blue: 0.13, alpha: 1)]

    static var isOpaqueWanted: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var isContrastWanted: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    private static func pair(_ light: NSColor, _ dark: NSColor) -> NSColor { Theme.pair(light, dark) }
    /// Over the blurred desktop, so that windows stay readable.
    static var windowWash: NSColor { theme.windowWash }
    static var windowSolid: NSColor { theme.windowSolid }
    /// Behind the pages.
    static var bodyShade: NSColor { theme.bodyShade }
    static let pill = pair(NSColor(white: 1, alpha: 0.38), NSColor(white: 1, alpha: 0.07))
    static let card = pair(NSColor(white: 1, alpha: 0.62), NSColor(white: 1, alpha: 0.08))
    static let hairline = pair(NSColor(white: 0, alpha: 0.13), NSColor(white: 1, alpha: 0.14))
    static var button: NSColor { theme.button }
    static let track = pair(NSColor(srgbRed: 0.2, green: 0.22, blue: 0.45, alpha: 0.16), NSColor(white: 1, alpha: 0.18))

    static func gradient(_ colors: [NSColor], in path: NSBezierPath) { NSGradient(colors: colors)?.draw(in: path, angle: NSGraphicsContext.current?.isFlipped == true ? 90 : -90) }

    static func icon(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight).applying(.init(paletteColors: [color])))
    }

    static func title(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 21, weight: .bold)
        return label
    }

    /// Lets the content reach under the title bar, on a blurred and tinted background. `content` keeps clear of the title bar itself.
    static func dress(_ window: NSWindow, _ content: NSView) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.contentView = Backdrop(content)
    }
}

/// The desktop behind a window, blurred by the system and tinted. The system stops the blur while the window isn't in use.
/// The content lies beside the blur, not in it: there, macOS would change its colours.
final class Backdrop: NSView {
    private final class Wash: NSView {
        override func draw(_ dirtyRect: NSRect) {
            (Look.isOpaqueWanted ? Look.windowSolid : Look.windowWash).setFill()
            bounds.fill()
        }
    }

    init(_ content: NSView) {
        super.init(frame: content.frame)
        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .followsWindowActiveState
        for view in [blur, Wash(), content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
                                         view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor)])
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// A flat colour that follows light and dark, with an optional outline.
final class Panel: NSView {
    private let color: NSColor, radius: CGFloat?, isOutlined: Bool

    /// Without a radius the ends are round.
    init(_ color: NSColor, radius: CGFloat? = nil, isOutlined: Bool = false) {
        (self.color, self.radius, self.isOutlined) = (color, radius, isOutlined)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let area = isOutlined ? bounds.insetBy(dx: 0.5, dy: 0.5) : bounds, round = radius ?? area.height / 2
        let path = NSBezierPath(roundedRect: area, xRadius: round, yRadius: round)
        color.setFill()
        path.fill()
        guard isOutlined else { return }
        (Look.isContrastWanted ? NSColor.labelColor : Look.hairline).setStroke()
        path.stroke()
    }

    /// A row of controls on a rounded bar.
    static func bar(_ views: [NSView], spacing: CGFloat, inset: CGFloat, height: CGFloat) -> NSView {
        let back = Panel(Look.pill, isOutlined: true), row = NSStackView(views: views)
        row.spacing = spacing
        row.translatesAutoresizingMaskIntoConstraints = false
        back.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: inset), row.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -inset),
            row.centerYAnchor.constraint(equalTo: back.centerYAnchor), back.heightAnchor.constraint(equalToConstant: height),
        ])
        return back
    }
}

/// A button in the app's own style. It behaves like any other button; only the drawing differs.
class LookButton: NSButton {
    enum Kind { case main, plain, tool }
    private var kind = Kind.plain
    private var isUnderPointer = false { didSet { if isUnderPointer != oldValue { needsDisplay = true } } }

    convenience init(_ title: String, _ kind: Kind = .plain, target: AnyObject? = nil, action: Selector? = nil) {
        self.init(title: title, target: target, action: action)
        self.kind = kind
        isBordered = false
        font = .systemFont(ofSize: 13, weight: kind == .main ? .semibold : .medium)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
    }

    /// One of the buttons on a bar: only a picture.
    convenience init(symbol: String, _ name: String, target: AnyObject?, action: Selector) {
        self.init(name, .tool, target: target, action: action)
        self.symbol = symbol
    }

    private(set) var symbol: String?
    private var path: NSBezierPath { let area = bounds.insetBy(dx: 1, dy: 1.5); return NSBezierPath(roundedRect: area, xRadius: area.height / 2, yRadius: area.height / 2) }

    override var intrinsicContentSize: NSSize {
        guard kind != .tool else { return NSSize(width: 38, height: 32) }
        let words = (title as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)])
        return NSSize(width: max(ceil(words.width) + 34, 76), height: 32)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { path.fill() }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { isUnderPointer = true }
    override func mouseExited(with event: NSEvent) { isUnderPointer = false }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor
        switch kind {
        case .main:
            color = isEnabled ? Look.theme.letters : .secondaryLabelColor
            if isEnabled { Look.gradient(Look.accentGradient, in: path) } else { fill(Look.track) }
        case .plain:
            color = isEnabled ? .labelColor : .secondaryLabelColor
            if isEnabled { withShadow { fill(Look.button) } } else { fill(Look.pill) }
        case .tool:
            color = isEnabled ? .labelColor : .labelColor.withAlphaComponent(0.35)
        }
        if isEnabled, isHighlighted || isUnderPointer { fill(kind == .main ? .black.withAlphaComponent(isHighlighted ? 0.18 : 0.06) : .labelColor.withAlphaComponent(isHighlighted ? 0.16 : 0.07)) }
        if Look.isContrastWanted, kind != .tool {
            NSColor.labelColor.setStroke()
            path.stroke()
        }
        if let symbol {
            guard let icon = Look.icon(symbol, 14.5, .medium, color) else { return }
            icon.draw(in: NSRect(x: bounds.midX - icon.size.width / 2, y: bounds.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            let words = NSAttributedString(string: title, attributes: [.font: font ?? .systemFont(ofSize: 13), .foregroundColor: color]), size = words.size()
            words.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        }
    }

    private func fill(_ color: NSColor) {
        color.setFill()
        path.fill()
    }

    private func withShadow(_ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// How far a job is. Without a number, a short arc moves on once a second: enough to see that it works, and nearly free.
final class ProgressRing: NSView {
    var isIndeterminate = true { didSet { if isIndeterminate != oldValue { changed() } } }
    var doubleValue = 0.0 { didSet { if doubleValue != oldValue { changed() } } }
    private var step = 0
    private var timer: Timer?
    var isTicking: Bool { timer != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("Progress")
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { timer?.invalidate() }

    private func changed() {
        needsDisplay = true
        setAccessibilityValue(isIndeterminate ? nil : NSNumber(value: doubleValue))
        tickIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window { NotificationCenter.default.addObserver(self, selector: #selector(tickIfNeeded), name: NSWindow.didChangeOcclusionStateNotification, object: window) }
        tickIfNeeded()
    }

    /// Only while it can be seen.
    @objc private func tickIfNeeded() {
        guard isIndeterminate, window?.occlusionState.contains(.visible) == true else {
            timer?.invalidate()
            return timer = nil
        }
        guard timer == nil else { return }
        let new = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.step += 1
            self?.needsDisplay = true
        }
        new.tolerance = 0.3
        RunLoop.main.add(new, forMode: .common)
        timer = new
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY), width: CGFloat = 7, radius = min(bounds.width, bounds.height) / 2 - width / 2 - 1
        let ring = NSBezierPath()
        ring.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        ring.lineWidth = width
        Look.track.setStroke()
        ring.stroke()
        let share = isIndeterminate ? 0.22 : min(max(doubleValue, 0), 1)
        if share > 0 {
            let start = 90 - (isIndeterminate ? CGFloat(step % 12) * 30 : 0), arc = CGMutablePath()
            arc.addArc(center: center, radius: radius, startAngle: start * .pi / 180, endAngle: (start - 360 * share) * .pi / 180, clockwise: true)
            Look.gradient(Look.accentGradient, in: NSBezierPath(cgPath: arc.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)))
        }
        guard !isIndeterminate else { return }
        let words = NSAttributedString(string: "\(Int(doubleValue * 100))%", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold), .foregroundColor: NSColor.labelColor])
        words.draw(at: NSPoint(x: center.x - words.size().width / 2, y: center.y - words.size().height / 2))
    }
}

/// A round sign beside a message: green when it worked, orange when it didn't.
final class Badge: NSView {
    /// Instead of a symbol: the app's own icon, read from the app itself, because macOS may still remember an older one.
    static let logo = "logo"
    static let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init) ?? MenuBarIcon.image(isWorking: false, isDevelopment: false)

    private let symbol: String, colors: [NSColor], letters: NSColor

    init(_ symbol: String, isFailure: Bool) {
        letters = isFailure || symbol.hasPrefix("checkmark") ? .white : Look.theme.letters
        colors = isFailure ? Look.orangeGradient : symbol.hasPrefix("checkmark") ? Look.greenGradient : Look.accentGradient
        self.symbol = symbol.hasPrefix("exclamationmark") ? "exclamationmark" : symbol.replacingOccurrences(of: ".circle.fill", with: "")
        super.init(frame: NSRect(x: 0, y: 0, width: 38, height: 38))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 38, height: 38) }

    override func draw(_ dirtyRect: NSRect) {
        // The icon has a margin of its own.
        if symbol == Self.logo { return Self.icon.draw(in: bounds.insetBy(dx: -4, dy: -4)) }
        Look.gradient(colors, in: NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)))
        guard let icon = Look.icon(symbol, 16, .bold, letters) else { return }
        icon.draw(in: NSRect(x: bounds.midX - icon.size.width / 2, y: bounds.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
    }
}
