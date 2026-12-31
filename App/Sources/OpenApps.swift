import AppKit
import ConverterCore

/// An app that is open now. The list is made when the folder wheel opens and dropped when it closes; nothing watches apps in between.
struct OpenApp: Equatable {
    /// With Screenshot, that makes two full lines.
    static let limit = 15
    /// Not an app: a button after them.
    static let screenshot = OpenApp(name: WheelOption.screenshot.title, url: URL(fileURLWithPath: "/"), icon: NSImage(), symbol: WheelOption.screenshot.symbol)

    let name: String
    let url: URL
    let icon: NSImage
    /// Drawn instead of the icon.
    var symbol: String?

    /// Those that have a place in the Dock, in the order in which they were opened, so that each stays where it was.
    static func all() -> [OpenApp] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleURL != nil && $0.processIdentifier != getpid() }
        let sorted = apps.enumerated().sorted { ($0.element.launchDate ?? .distantPast, $0.offset) < ($1.element.launchDate ?? .distantPast, $1.offset) }.map(\.element)
        return sorted.suffix(limit).map { app in
            OpenApp(name: app.localizedName ?? app.bundleURL!.deletingPathExtension().lastPathComponent, url: app.bundleURL!, icon: app.icon ?? NSWorkspace.shared.icon(forFile: app.bundleURL!.path))
        }
    }

    /// Like a click in the Dock: also brings back a window that was minimised, or opens one if there is none.
    static func bringForward(_ app: OpenApp, failed: @escaping () -> Void) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { DispatchQueue.main.async(execute: failed) }
        }
    }
}

/// The open apps below or beside the folder wheel. It never takes the keyboard: that stays with the wheel, which passes the keys on.
final class OpenAppsPanel: FloatingPanel {
    enum Side { case below, above, right, left }
    static let gap: CGFloat = 12

    let row = OpenAppsView()
    private(set) var side = Side.below

    init() {
        super.init(size: NSSize(width: 100, height: 100))
        contentView = row.glass
        hasShadow = true
        ignoresMouseEvents = false
    }

    /// The other side if there is no room, also counting the ring that may open around the wheel. It stays there while the wheel is open.
    static func side(_ size: NSSize, wheel: NSPoint, fullRadius: CGFloat, isBeside: Bool, inside area: NSRect) -> Side {
        let away = fullRadius + gap + (isBeside ? size.width : size.height)
        if isBeside { return wheel.x + away <= area.maxX || area.maxX - wheel.x >= wheel.x - area.minX ? .right : .left }
        return wheel.y - away >= area.minY || wheel.y - area.minY >= area.maxY - wheel.y ? .below : .above
    }

    static func place(_ size: NSSize, wheel: NSPoint, radius: CGFloat, on side: Side, inside area: NSRect) -> NSPoint {
        let away = radius + gap
        var place = NSPoint(x: wheel.x - size.width / 2, y: wheel.y - size.height / 2)
        switch side {
        case .below: place.y = wheel.y - away - size.height
        case .above: place.y = wheel.y + away
        case .right: place.x = wheel.x + away
        case .left: place.x = wheel.x - away - size.width
        }
        return NSPoint(x: min(max(place.x, area.minX), max(area.minX, area.maxX - size.width)), y: min(max(place.y, area.minY), max(area.minY, area.maxY - size.height)))
    }

    func show(_ apps: [OpenApp], isBeside: Bool, wheel: NSPoint, radius: CGFloat, fullRadius: CGFloat, inside area: NSRect) {
        row.show(apps, isColumn: isBeside)
        setContentSize(row.wantedSize)
        side = Self.side(frame.size, wheel: wheel, fullRadius: fullRadius, isBeside: isBeside, inside: area)
        follow(wheel, radius: radius, inside: area)
        alphaValue = 1
        orderFrontRegardless()
        invalidateShadow()
        fadeIn()
    }

    /// Keeps its distance while the wheel grows.
    func follow(_ wheel: NSPoint, radius: CGFloat, inside area: NSRect) {
        let place = Self.place(frame.size, wheel: wheel, radius: radius, on: side, inside: area)
        if frame.origin != place { setFrameOrigin(place) }
    }

    /// The app at this point on the screen.
    func app(at point: NSPoint) -> Int? { row.place(at: row.convert(convertPoint(fromScreen: point), from: nil)) }

    func close(forgetting: Bool) {
        if isVisible { orderOut(nil) }
        row.chosen = nil
        if forgetting { row.show([], isColumn: false) }
    }
}

final class OpenAppsView: NSView {
    static let cell: CGFloat = 66, edge: CGFloat = 8, corner: CGFloat = 24, perLine = 8

    private(set) lazy var glass = GlassBackground.wrap(self, cornerRadius: Self.corner)
    private(set) var apps: [OpenApp] = []
    private(set) var columns = 1
    var chosen: Int? {
        didSet {
            guard chosen != oldValue else { return }
            needsDisplay = true
        }
    }
    /// The pointer is on this app, or on none.
    var onPoint: ((Int?) -> Void)?
    var onOpen: ((Int) -> Void)?
    private var pressed: Int?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// One line, or two if there are many.
    func show(_ apps: [OpenApp], isColumn: Bool) {
        let lines = max(1, (apps.count + Self.perLine - 1) / Self.perLine)
        (self.apps, chosen, pressed) = (apps, nil, nil)
        columns = isColumn ? lines : max(1, (apps.count + lines - 1) / lines)
        needsDisplay = true
    }

    private var rows: Int { max(1, (apps.count + columns - 1) / columns) }
    var wantedSize: NSSize { NSSize(width: CGFloat(columns) * Self.cell + 2 * Self.edge, height: CGFloat(rows) * Self.cell + 2 * Self.edge) }

    func frame(of place: Int) -> NSRect {
        NSRect(x: Self.edge + CGFloat(place % columns) * Self.cell, y: bounds.maxY - Self.edge - CGFloat(place / columns + 1) * Self.cell, width: Self.cell, height: Self.cell)
    }
    func place(at point: NSPoint) -> Int? { apps.indices.first { frame(of: $0).contains(point) } }

    /// Arrow keys. False if there is nothing in that direction.
    func step(_ dx: Int, _ dy: Int) -> Bool {
        guard let chosen else { return false }
        let new = chosen + dx + dy * columns
        guard apps.indices.contains(new), dx == 0 || new / columns == chosen / columns else { return false }
        self.chosen = new
        return true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { onPoint?(place(at: convert(event.locationInWindow, from: nil))) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { onPoint?(nil) }
    override func mouseDown(with event: NSEvent) { pressed = place(at: convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        if let pressed, place(at: convert(event.locationInWindow, from: nil)) == pressed { onOpen?(pressed) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        Look.theme.glass.withAlphaComponent(Look.isOpaqueWanted ? 1 : isDark ? 0.26 : 0.40).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Self.corner, yRadius: Self.corner).fill()
        for (place, app) in apps.enumerated() {
            let cell = frame(of: place), isChosen = place == chosen
            if isChosen {
                Look.accent.setFill()
                NSBezierPath(roundedRect: cell.insetBy(dx: 1, dy: 1), xRadius: 16, yRadius: 16).fill()
            }
            let box = NSRect(x: cell.midX - 19, y: cell.minY + 22, width: 38, height: 38)
            if let symbol = app.symbol {
                // A line and an outlined circle, so that it doesn't look like one more app.
                Look.hairline.setFill()
                if place > 0, columns == 1 { NSRect(x: cell.minX + 12, y: cell.maxY - 0.5, width: cell.width - 24, height: 1).fill(using: .sourceOver) }
                if place % columns > 0 { NSRect(x: cell.minX - 0.5, y: cell.minY + 12, width: 1, height: cell.height - 24).fill(using: .sourceOver) }
                let circle = NSBezierPath(ovalIn: box.insetBy(dx: 2, dy: 2)), ink = isChosen ? Look.theme.letters : NSColor.labelColor
                Look.card.setFill()
                if !isChosen { circle.fill() }
                ink.withAlphaComponent(isChosen ? 0.8 : 0.3).setStroke()
                circle.stroke()
                if let icon = Look.icon(symbol, 16, .medium, ink) { icon.draw(in: NSRect(x: box.midX - icon.size.width / 2, y: box.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height)) }
            } else { app.icon.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue]) }
            Look.drawLine(app.name, size: 11, weight: .medium, isChosen ? Look.theme.letters : .labelColor, in: cell.insetBy(dx: app.symbol == nil ? 4 : 0, dy: 0).divided(atDistance: 20, from: .minYEdge).slice.divided(atDistance: 5, from: .minYEdge).remainder, .center, shortened: .byTruncatingTail)
        }
        (Look.isContrastWanted ? NSColor.labelColor : NSColor(white: 1, alpha: isDark ? 0.28 : 0.75)).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.corner - 0.5, yRadius: Self.corner - 0.5).stroke()
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Open apps" }
    override func accessibilityChildren() -> [Any]? {
        apps.enumerated().map { place, app in
            let item = WheelItem()
            item.setAccessibilityParent(self)
            item.setAccessibilityRole(.button)
            item.setAccessibilityLabel(app.name)
            item.setAccessibilityFrameInParentSpace(frame(of: place))
            item.onPress = { [weak self] in self?.onOpen?(place) }
            return item
        }
    }
}
