import AppKit
import ConverterCore

/// Receives the drag. The glass and the drawing are its subviews; only this view is a drop target.
final class WheelView: NSView {
    /// Room around the glass for its own shadow.
    static let margin: CGFloat = 20

    var onDrop: ((WheelOption, [URL]) -> Void)?
    var onDragFinished: (() -> Void)?
    /// Replaced in tests.
    var clock = { ProcessInfo.processInfo.systemUptime }
    var reducesMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private let face = WheelFace()
    private let glass: NSView
    private var growth: Timer?
    private var radius: CGFloat
    private(set) var tracker: WheelTracker
    var highlighted: WheelGeometry.Hit { tracker.hit }
    var faceForTesting: WheelFace { face }

    init(segments: [WheelOption], favourites: Set<String> = []) {
        tracker = WheelTracker(WheelMenu(segments, favourites: favourites))
        radius = tracker.visibleRadius
        face.tracker = tracker
        face.frame = NSRect(x: 0, y: 0, width: 2 * radius, height: 2 * radius)
        glass = GlassBackground.wrap(face, cornerRadius: radius)
        super.init(frame: .zero)
        setFrameSize(wantedSize)
        addSubview(glass)
        layOutGlass()
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Large enough for an open group from the start, so the window never moves during a drag.
    var wantedSize: NSSize {
        let side = 2 * (tracker.fullRadius + Self.margin)
        return NSSize(width: side, height: side)
    }

    func show(_ segments: [WheelOption], favourites: Set<String> = []) {
        growth?.invalidate()
        tracker = WheelTracker(WheelMenu(segments, favourites: favourites))
        face.tracker = tracker
        radius = tracker.visibleRadius
        setFrameSize(wantedSize)
        layOutGlass()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layOutGlass()
    }

    private func layOutGlass() {
        let frame = NSRect(x: bounds.midX - radius, y: bounds.midY - radius, width: 2 * radius, height: 2 * radius)
        GlassBackground.resize(glass, to: frame, cornerRadius: radius)
    }

    /// Makes room for the outer ring the first time a group opens: a quick growth, or at once with Reduce Motion.
    private func grow() {
        let target = tracker.visibleRadius
        guard target != radius, growth?.isValid != true else { return }
        guard !reducesMotion() else {
            radius = target
            return layOutGlass()
        }
        let start = radius, began = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let progress = min((ProcessInfo.processInfo.systemUptime - began) / 0.12, 1)
            self.radius = start + (target - start) * CGFloat(1 - pow(1 - progress, 3))
            self.layOutGlass()
            if progress == 1 { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        growth = timer
    }

    private func follow(_ sender: NSDraggingInfo) {
        let point = convert(sender.draggingLocation, from: nil)
        move(to: CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY))
    }

    /// `offset` is measured from the centre.
    func pointForTesting(_ offset: CGPoint) { move(to: offset) }

    private func move(to offset: CGPoint) {
        tracker.move(to: offset, at: clock())
        face.tracker = tracker
        grow()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    /// Also called regularly while the pointer rests, which the wait before switching groups relies on.
    override func wantsPeriodicDraggingUpdates() -> Bool { true }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        follow(sender)
        guard tracker.option != nil else { return [] }
        // Only ever offer operations that leave the original where it is (never .move or .delete).
        let allowed = sender.draggingSourceOperationMask
        return [.copy, .generic, .link].first { allowed.contains($0) } ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        tracker.leave()
        face.tracker = tracker
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    /// Uses what was highlighted last, so a drop always does what the wheel showed.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let option = tracker.option else { return false }
        let urls = Self.files(on: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(option, urls)
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { onDragFinished?() }

    /// Names of the dragged files. Reads the drag clipboard, never the files themselves.
    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { ($0 as NSURL).filePathURL ?? $0 }
    }
}

/// Draws the slices, labels and highlight on top of the glass.
final class WheelFace: NSView {
    var tracker = WheelTracker(WheelMenu([])) { didSet { if tracker.hit != oldValue.hit || tracker.openGroup != oldValue.openGroup || tracker.menu.slices != oldValue.menu.slices { needsDisplay = true } } }

    /// Overridden in tests; normally the user's accessibility setting.
    var isOpaqueWanted = { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true  // Glass switches between light and dark depending on what is behind it.
    }

    override func draw(_ dirtyRect: NSRect) {
        let ring = tracker.ring, slices = tracker.menu.slices
        // A faint wash keeps labels readable over busy backgrounds; solid with Reduce Transparency.
        NSColor.windowBackgroundColor.withAlphaComponent(isOpaqueWanted() ? 1 : 0.35).setFill()
        let edge = circle(bounds.width / 2)
        edge.fill()
        edge.addClip()  // While the wheel grows, the outer ring appears from the inside out.

        // Solid colour means "a drop here does this". An open group is only tinted, as a drop on it does nothing.
        if let open = tracker.openGroup {
            NSColor.controlAccentColor.withAlphaComponent(0.28).setFill()
            wedge(ring.midAngle(of: open), ring.sweep, ring.hubRadius, ring.outerRadius).fill()
        }
        if case .segment(let index) = tracker.hit, tracker.option != nil {
            NSColor.controlAccentColor.setFill()
            wedge(ring.midAngle(of: index), ring.sweep, ring.hubRadius, ring.outerRadius).fill()
        }
        if case .outer(let index) = tracker.hit, let fan = tracker.fan {
            NSColor.controlAccentColor.setFill()
            wedge(fan.midAngle(of: index), fan.sweep, fan.innerRadius, fan.outerRadius).fill()
        }

        NSColor.labelColor.withAlphaComponent(0.18).setStroke()
        if slices.count > 1 {
            for index in slices.indices { spoke(ring.midAngle(of: index) - ring.sweep / 2, ring.hubRadius, ring.outerRadius) }
        }
        circle(ring.hubRadius).stroke()
        if let fan = tracker.fan {
            circle(ring.outerRadius).stroke()
            for index in 0..<fan.count { spoke(fan.midAngle(of: index) + fan.sweep / 2, fan.innerRadius, fan.outerRadius) }
            spoke(fan.midAngle(of: fan.count - 1) - fan.sweep / 2, fan.innerRadius, fan.outerRadius)
        }

        if tracker.hit == .hub {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            circle(ring.hubRadius).fill()
        }
        let middle = (ring.hubRadius + ring.outerRadius) / 2 + (ring.segmentCount > 6 ? 16 : 3)  // Narrow slices have more room further out.
        for (index, slice) in slices.enumerated() {
            let place = point(ring.midAngle(of: index), middle), width = room(ring.sweep, middle)
            switch slice {
            case .option(let option):
                drawLabel(option.title, symbol: option.symbol, at: place, symbolSize: 21, textSize: 13, width: width,
                          color: tracker.hit == .segment(index) ? .white : .labelColor)
            case .group(let title, let symbol, _):
                drawLabel(title, symbol: symbol, at: place, symbolSize: 19, textSize: 13, width: width, color: .labelColor)
            }
        }
        if let fan = tracker.fan {
            let middle = (fan.innerRadius + fan.outerRadius) / 2
            for (index, option) in tracker.menu.options(inGroup: tracker.openGroup).enumerated() {
                drawLabel(option.title, symbol: option.symbol, at: point(fan.midAngle(of: index), middle), symbolSize: 21, textSize: 13,
                          width: room(fan.sweep, middle), color: tracker.hit == .outer(index) ? .white : .labelColor)
            }
        }
        drawLabel("Cancel", symbol: "xmark", at: center, symbolSize: 13, textSize: 11, width: 70, color: .labelColor)
        if slices.isEmpty {
            drawLabel("Can't convert this", symbol: "nosign", at: CGPoint(x: center.x, y: center.y + middle),
                      symbolSize: 21, textSize: 13, width: 200, color: .labelColor)
        }
    }

    /// Width a label may take without touching its neighbours.
    private func room(_ sweep: CGFloat, _ radius: CGFloat) -> CGFloat { sweep >= .pi ? 200 : 2 * radius * sin(sweep / 2) - 4 }

    private func wedge(_ middle: CGFloat, _ sweep: CGFloat, _ inner: CGFloat, _ outer: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        if sweep >= 2 * .pi - 0.001 {
            path.append(circle(outer))
            path.append(circle(inner))
            path.windingRule = .evenOdd
        } else {
            let start = (middle - sweep / 2) * 180 / .pi, end = (middle + sweep / 2) * 180 / .pi
            path.appendArc(withCenter: center, radius: outer, startAngle: start, endAngle: end)
            path.appendArc(withCenter: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
            path.close()
        }
        return path
    }

    private func spoke(_ angle: CGFloat, _ inner: CGFloat, _ outer: CGFloat) {
        let line = NSBezierPath()
        line.move(to: point(angle, inner))
        line.line(to: point(angle, outer))
        line.stroke()
    }

    private func point(_ angle: CGFloat, _ r: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
    }

    private func circle(_ r: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    }

    /// A long title gets smaller letters rather than running into its neighbour.
    private func drawLabel(_ text: String, symbol: String, at point: CGPoint,
                           symbolSize: CGFloat, textSize: CGFloat, width: CGFloat, color: NSColor) {
        func styled(_ size: CGFloat) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color])
        }
        var label = styled(textSize)
        if label.size().width > width { label = styled(max(10, textSize * width / label.size().width)) }
        let configuration = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
            .applying(.init(paletteColors: [color]))
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: text)?.withSymbolConfiguration(configuration)
        let iconSize = icon?.size ?? .zero, textBox = label.size()
        let bottom = point.y - (iconSize.height + 2 + textBox.height) / 2
        label.draw(at: CGPoint(x: point.x - textBox.width / 2, y: bottom))
        icon?.draw(in: NSRect(x: point.x - iconSize.width / 2, y: bottom + textBox.height + 2,
                              width: iconSize.width, height: iconSize.height))
    }
}
