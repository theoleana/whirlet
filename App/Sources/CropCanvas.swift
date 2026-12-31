import AppKit
import ConverterCore

/// Shows the picture with a frame over it. Everything outside the frame is darker. It draws only when something changes.
final class CropCanvas: NSView {
    var model: CropModel { didSet { if model.state != oldValue.state { needsDisplay = true } } }
    /// Upright, before any turning. It may be smaller than the original.
    var picture: CGImage? { didSet { needsDisplay = true } }
    /// Called after every change by mouse or keys.
    var onChange: () -> Void = {}

    private enum Part: Equatable {
        case corner(right: Bool, bottom: Bool), side(CGRectEdge), inside, new
    }
    private var drag: (part: Part, start: CGPoint, frame: CGRect)?
    private static let margin: CGFloat = 16, reach: CGFloat = 11

    init(_ model: CropModel) {
        self.model = model
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Picture with the frame")
        setAccessibilityHelp("Arrow keys move the frame. With Option they change its size.")
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingMaskBounds: NSRect { shown(model.frame) }
    override func drawFocusRingMask() {}  // The frame itself shows where the keys go.
    override func accessibilityValue() -> Any? {
        let size = model.crop.pixels(of: model.original)
        return "\(size.width) by \(size.height) pixels"
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsDisplay = true
    }

    // MARK: Places

    /// Points on the screen for each pixel. All of the picture fits, also while it is straightened.
    private var scale: Double {
        let a = abs(model.state.angle) * .pi / 180, size = model.size
        let wide = size.width * cos(a) + size.height * sin(a), high = size.width * sin(a) + size.height * cos(a)
        return max(0.000_1, min((bounds.width - 2 * Self.margin) / wide, (bounds.height - 2 * Self.margin) / high))
    }

    func shown(_ p: CGPoint) -> CGPoint { CGPoint(x: bounds.midX + (p.x - model.size.width / 2) * scale, y: bounds.midY + (p.y - model.size.height / 2) * scale) }
    func shown(_ r: CGRect) -> CGRect { CGRect(origin: shown(r.origin), size: CGSize(width: r.width * scale, height: r.height * scale)) }
    private func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - bounds.midX) / scale + model.size.width / 2, y: (p.y - bounds.midY) / scale + model.size.height / 2) }

    private func part(at p: CGPoint) -> Part {
        let f = shown(model.frame), near = min(Self.reach, max(4, min(f.width, f.height) / 3))
        let left = abs(p.x - f.minX) <= near, right = abs(p.x - f.maxX) <= near, top = abs(p.y - f.minY) <= near, bottom = abs(p.y - f.maxY) <= near
        if left || right, top || bottom { return .corner(right: right, bottom: bottom) }
        let within = f.insetBy(dx: -near, dy: -near).contains(p)
        // With a shape, a side can't move by itself.
        if within, model.ratio == nil {
            if left { return .side(.minXEdge) }
            if right { return .side(.maxXEdge) }
            if top { return .side(.minYEdge) }
            if bottom { return .side(.maxYEdge) }
        }
        // A frame that can't move, because it is as large as the picture, gives way to a new one.
        return f.contains(p) && !model.geometry.isFilled(by: model.frame) ? .inside : .new
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let picture else { return }
        let frame = shown(model.frame), size = CGSize(width: model.original.width * scale, height: model.original.height * scale)
        let box = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: (Double(model.state.turn) + model.state.angle) * .pi / 180)
        context.saveGState()
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = drag == nil ? .high : .medium
        context.draw(picture, in: box)
        context.restoreGState()
        let outside = CGMutablePath(), back = CGAffineTransform(rotationAngle: -(Double(model.state.turn) + model.state.angle) * .pi / 180).translatedBy(x: -bounds.midX, y: -bounds.midY)
        outside.addRect(box)
        outside.addRect(frame, transform: back)
        context.addPath(outside)
        context.setFillColor(NSColor.black.withAlphaComponent(0.52).cgColor)
        context.fillPath(using: .evenOdd)
        context.restoreGState()

        NSColor.white.withAlphaComponent(0.5).setFill()
        for third in [1.0, 2] {
            CGRect(x: frame.minX + frame.width * third / 3 - 0.375, y: frame.minY, width: 0.75, height: frame.height).fill(using: .sourceOver)
            CGRect(x: frame.minX, y: frame.minY + frame.height * third / 3 - 0.375, width: frame.width, height: 0.75).fill(using: .sourceOver)
        }
        Look.accent.setStroke()
        let edge = NSBezierPath(rect: frame)
        edge.lineWidth = Look.isContrastWanted ? 3 : 2
        edge.stroke()
        for corner in [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY), CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)] {
            let knob = NSBezierPath(ovalIn: CGRect(x: corner.x - 5, y: corner.y - 5, width: 10, height: 10))
            NSColor.white.setFill()
            knob.fill()
            knob.lineWidth = 1.5
            knob.stroke()
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { cursor(for: part(at: convert(event.locationInWindow, from: nil))).set() }
    override func cursorUpdate(with event: NSEvent) { mouseMoved(with: event) }

    private func cursor(for part: Part) -> NSCursor {
        switch part {
        case .corner(let right, let bottom):
            if #available(macOS 15, *) { return .frameResize(position: right ? (bottom ? .bottomRight : .topRight) : bottom ? .bottomLeft : .topLeft, directions: .all) }
            return .crosshair
        case .side(.minXEdge), .side(.maxXEdge): return .resizeLeftRight
        case .side: return .resizeUpDown
        case .inside: return drag == nil ? .openHand : .closedHand
        case .new: return .crosshair
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard picture != nil else { return }
        window?.makeFirstResponder(self)
        let place = convert(event.locationInWindow, from: nil), part = part(at: place), start = pixel(place)
        // A new frame starts on the picture, never beside it.
        if part == .new, !model.geometry.contains(CGRect(origin: start, size: .zero)) { return }
        drag = (part, start, model.frame)
        model.begin()
        cursor(for: part).set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (part, start, old) = drag else { return }
        let now = pixel(convert(event.locationInWindow, from: nil)), dx = now.x - start.x, dy = now.y - start.y, geometry = model.geometry
        switch part {
        case .corner(let right, let bottom):
            let fixed = CGPoint(x: right ? old.minX : old.maxX, y: bottom ? old.minY : old.maxY)
            let corner = CGPoint(x: (right ? old.maxX : old.minX) + dx, y: (bottom ? old.maxY : old.minY) + dy)
            model.setFrame(geometry.dragged(from: fixed, to: corner, shape: model.ratio, smallest: model.smallest))
        case .side(let edge):
            let least = min(model.smallest, old.width, old.height)
            var new = old
            switch edge {
            case .minXEdge: new.origin.x = min(old.minX + dx, old.maxX - least); new.size.width = old.maxX - new.minX
            case .maxXEdge: new.size.width = max(least, old.width + dx)
            case .minYEdge: new.origin.y = min(old.minY + dy, old.maxY - least); new.size.height = old.maxY - new.minY
            case .maxYEdge: new.size.height = max(least, old.height + dy)
            }
            model.setFrame(geometry.reached(from: old, to: new))
        case .inside: model.setFrame(old.offsetBy(dx: dx, dy: dy))
        case .new:
            // A click, or a hand that shakes a little, isn't a frame.
            guard max(abs(dx), abs(dy)) * scale >= 6 else { return model.setFrame(old) }
            model.setFrame(geometry.dragged(from: start, to: now, shape: model.ratio, smallest: model.smallest))
        }
        onChange()
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        model.end()
        needsDisplay = true
        onChange()
        mouseMoved(with: event)
    }

    /// The arrow keys move the frame; with Option they move its lower right corner. Shift makes larger steps.
    override func keyDown(with event: NSEvent) {
        let ways: [Int: (Double, Double)] = [NSLeftArrowFunctionKey: (-1, 0), NSRightArrowFunctionKey: (1, 0), NSUpArrowFunctionKey: (0, -1), NSDownArrowFunctionKey: (0, 1)]
        guard drag == nil, picture != nil, let key = event.charactersIgnoringModifiers?.unicodeScalars.first, let (x, y) = ways[Int(key.value)] else { return super.keyDown(with: event) }
        let step = (event.modifierFlags.contains(.shift) ? 10 : 1) * max(1, 1 / scale), old = model.frame
        if event.modifierFlags.contains(.option) {
            model.setFrame(model.geometry.dragged(from: old.origin, to: CGPoint(x: max(old.minX, old.maxX + x * step), y: max(old.minY, old.maxY + y * step)), shape: model.ratio, smallest: model.smallest))
        } else { model.setFrame(old.offsetBy(dx: x * step, dy: y * step)) }
        onChange()
    }
}
