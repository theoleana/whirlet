import AppKit
import ConverterCore

/// The recent files as a list beside the wheel. It never takes the keyboard: that stays with the wheel, which moves the highlight here too.
final class FileListPanel: FloatingPanel {
    let list = FileListView()

    init() {
        super.init(size: NSSize(width: FileListView.width, height: 100))
        contentView = list.glass
        hasShadow = true
        ignoresMouseEvents = false
    }

    /// Beside the wheel on the folder's side, or on the other one if there is no room. `wheel` is the glass, on the screen.
    static func place(_ size: NSSize, beside wheel: NSRect, onLeft: Bool, inside area: NSRect) -> NSPoint {
        let gap: CGFloat = 14, left = wheel.minX - gap - size.width, right = wheel.maxX + gap
        let isLeft = onLeft ? left >= area.minX || right + size.width > area.maxX : right + size.width > area.maxX && left >= area.minX
        let y = min(max(wheel.midY - size.height / 2, area.minY), max(area.minY, area.maxY - size.height))
        return NSPoint(x: min(max(isLeft ? left : right, area.minX), max(area.minX, area.maxX - size.width)), y: y)
    }

    func show(_ items: [RecentShelf.Item], beside wheel: NSRect, onLeft: Bool, inside area: NSRect) {
        list.items = items
        let size = NSSize(width: FileListView.width, height: list.height)
        let place = NSRect(origin: Self.place(size, beside: wheel, onLeft: onLeft, inside: area), size: size)
        if frame != place { setFrame(place, display: true) }
        guard !isVisible else { return }
        alphaValue = 1
        orderFrontRegardless()
        fadeIn()
    }
}

final class FileListView: NSView {
    static let width: CGFloat = 250, corner: CGFloat = 18
    private static let row: CGFloat = 52, edge: CGFloat = 8

    private(set) lazy var glass = GlassBackground.wrap(self, cornerRadius: Self.corner)
    var items: [RecentShelf.Item] = [] { didSet { if items != oldValue { needsDisplay = true } } }
    var chosen: Int? { didSet { if chosen != oldValue { needsDisplay = true } } }
    var leaving: Int? { didSet { if leaving != oldValue { needsDisplay = true } } }
    var height: CGFloat { CGFloat(items.count) * Self.row + 2 * Self.edge }

    /// The pointer is on this row, or on none.
    var onPoint: ((Int?) -> Void)?
    var onOpen: ((Int) -> Void)?
    var onDrag: ((Int, NSRect, NSEvent) -> Void)?
    private var pressed: (place: Int, at: NSPoint)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 100))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func frame(of place: Int) -> NSRect { NSRect(x: Self.edge, y: bounds.maxY - Self.edge - CGFloat(place + 1) * Self.row, width: bounds.width - 2 * Self.edge, height: Self.row) }
    private func box(_ place: Int) -> NSRect { let row = frame(of: place); return NSRect(x: row.minX + 8, y: row.minY + 7, width: 48, height: row.height - 14) }
    func place(at point: NSPoint) -> Int? { items.indices.first { frame(of: $0).contains(point) } }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { onPoint?(place(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { onPoint?(nil) }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pressed = place(at: point).map { ($0, point) }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let pressed, hypot(point.x - pressed.at.x, point.y - pressed.at.y) > WheelView.dragStart else { return }
        self.pressed = nil
        onDrag?(pressed.place, Look.fitted(items[pressed.place].picture, in: box(pressed.place)), event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        if let pressed, place(at: convert(event.locationInWindow, from: nil)) == pressed.place { onOpen?(pressed.place) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        Look.theme.glass.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : isDark ? 0.26 : 0.40).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Self.corner, yRadius: Self.corner).fill()
        for (place, item) in items.enumerated() {
            let row = frame(of: place), isChosen = place == chosen && leaving == nil, alpha: CGFloat = place == leaving ? 0.3 : 1
            if isChosen {
                Look.accent.setFill()
                NSBezierPath(roundedRect: row, xRadius: 12, yRadius: 12).fill()
            }
            Look.drawPicture(item.picture, in: box(place), alpha: alpha)
            let color = isChosen ? Look.theme.letters : NSColor.labelColor, words = NSRect(x: row.minX + 66, y: row.minY, width: row.width - 74, height: row.height)
            Look.drawLine(item.name, size: 13, weight: .medium, color.withAlphaComponent(alpha), in: NSRect(x: words.minX, y: words.midY, width: words.width, height: 17), .left)
            Look.drawLine(item.file.when(), size: 11, weight: .regular, color.withAlphaComponent(0.65 * alpha), in: NSRect(x: words.minX, y: words.midY - 16, width: words.width, height: 15), .left)
        }
        (Look.isContrastWanted ? NSColor.labelColor : NSColor(white: 1, alpha: isDark ? 0.28 : 0.75)).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.corner - 0.5, yRadius: Self.corner - 0.5).stroke()
    }
}

extension Look {
    /// The picture's own shape, as large as fits in the middle of `box`.
    static func fitted(_ picture: NSImage, in box: NSRect) -> NSRect {
        let size = picture.size, scale = size.width > 0 && size.height > 0 ? min(box.width / size.width, box.height / size.height) : 0
        return NSRect(x: box.midX - size.width * scale / 2, y: box.midY - size.height * scale / 2, width: size.width * scale, height: size.height * scale)
    }

    static func drawPicture(_ picture: NSImage, in box: NSRect, alpha: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3 * alpha)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        picture.draw(in: fitted(picture, in: box), from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    /// One line, usually shortened in the middle, so that the end of a file's name stays readable.
    static func drawLine(_ text: String, size: CGFloat, weight: NSFont.Weight, _ color: NSColor, in box: NSRect, _ alignment: NSTextAlignment, shortened: NSLineBreakMode = .byTruncatingMiddle) {
        let style = NSMutableParagraphStyle()
        (style.alignment, style.lineBreakMode) = (alignment, shortened)
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style]).draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
