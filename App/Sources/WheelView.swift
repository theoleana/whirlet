import AppKit
import ConverterCore

/// Receives the drag. The glass and the drawing are its subviews; only this view is a drop target.
final class WheelView: NSView {
    static let diameter: CGFloat = 260
    /// Room around the glass for its own shadow.
    static let margin: CGFloat = 20

    var onDrop: ((WheelOption, [URL]) -> Void)?
    var onDragFinished: (() -> Void)?

    private let face: WheelFace
    var highlighted: WheelGeometry.Hit { face.highlighted }
    var faceForTesting: WheelFace { face }

    init(segments: [WheelOption]) {
        face = WheelFace(frame: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        let side = Self.diameter + 2 * Self.margin
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        face.segments = segments
        let glass = GlassBackground.wrap(face, cornerRadius: Self.diameter / 2)
        glass.frame = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        addSubview(glass)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ segments: [WheelOption]) {
        face.segments = segments
        face.highlighted = .outside
    }

    private func hit(_ sender: NSDraggingInfo) -> WheelGeometry.Hit {
        let point = convert(sender.draggingLocation, from: nil)
        return face.geometry.hit(CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        face.highlighted = hit(sender)
        guard case .segment = face.highlighted else { return [] }
        // Only ever offer operations that leave the original where it is (never .move or .delete).
        let allowed = sender.draggingSourceOperationMask
        return [.copy, .generic, .link].first { allowed.contains($0) } ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { face.highlighted = .outside }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard case .segment(let index) = hit(sender) else { return false }
        let urls = Self.files(on: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(face.segments[index], urls)
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { onDragFinished?() }

    /// Names of the dragged files. Reads the drag clipboard, never the files themselves.
    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { ($0 as NSURL).filePathURL ?? $0 }
    }
}

/// Draws the segments, labels and highlight on top of the glass.
final class WheelFace: NSView {
    var segments: [WheelOption] = [] { didSet { needsDisplay = true } }
    var highlighted: WheelGeometry.Hit = .outside { didSet { if highlighted != oldValue { needsDisplay = true } } }
    var geometry: WheelGeometry {
        WheelGeometry(segmentCount: segments.count, hubRadius: 38, outerRadius: WheelView.diameter / 2)
    }

    /// Overridden in tests; normally the user's accessibility setting.
    var isOpaqueWanted = { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true  // Glass switches between light and dark depending on what is behind it.
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        // A faint wash keeps labels readable over busy backgrounds; solid with Reduce Transparency.
        NSColor.windowBackgroundColor.withAlphaComponent(isOpaqueWanted() ? 1 : 0.35).setFill()
        circle(center, geometry.outerRadius).fill()

        if case .segment(let index) = highlighted, segments.indices.contains(index) {
            NSColor.controlAccentColor.setFill()
            wedge(index, center: center).fill()
        }
        NSColor.labelColor.withAlphaComponent(0.18).setStroke()
        if segments.count > 1 {
            for index in segments.indices {
                let angle = geometry.midAngle(of: index) + geometry.sweep / 2
                let line = NSBezierPath()
                line.move(to: point(center, angle, geometry.hubRadius))
                line.line(to: point(center, angle, geometry.outerRadius))
                line.stroke()
            }
        }
        circle(center, geometry.hubRadius).stroke()

        if highlighted == .hub {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            circle(center, geometry.hubRadius).fill()
        }
        let ring = (geometry.hubRadius + geometry.outerRadius) / 2 + 3
        for index in segments.indices {
            let segment = segments[index]
            drawLabel(segment.title, symbol: segment.symbol, at: point(center, geometry.midAngle(of: index), ring),
                      symbolSize: 21, textSize: 13, color: highlighted == .segment(index) ? .white : .labelColor)
        }
        drawLabel("Cancel", symbol: "xmark", at: center, symbolSize: 13, textSize: 11, color: .labelColor)
        if segments.isEmpty {
            drawLabel("Can't convert this", symbol: "nosign", at: CGPoint(x: center.x, y: center.y + ring),
                      symbolSize: 21, textSize: 13, color: .labelColor)
        }
    }

    private func wedge(_ index: Int, center: CGPoint) -> NSBezierPath {
        let path = NSBezierPath()
        if segments.count == 1 {
            path.append(circle(center, geometry.outerRadius))
            path.append(circle(center, geometry.hubRadius))
            path.windingRule = .evenOdd
        } else {
            let mid = geometry.midAngle(of: index)
            let start = (mid - geometry.sweep / 2) * 180 / .pi, end = (mid + geometry.sweep / 2) * 180 / .pi
            path.appendArc(withCenter: center, radius: geometry.outerRadius, startAngle: start, endAngle: end)
            path.appendArc(withCenter: center, radius: geometry.hubRadius, startAngle: end, endAngle: start, clockwise: true)
            path.close()
        }
        return path
    }

    private func point(_ c: CGPoint, _ angle: CGFloat, _ r: CGFloat) -> CGPoint {
        CGPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r)
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private func drawLabel(_ text: String, symbol: String, at point: CGPoint,
                           symbolSize: CGFloat, textSize: CGFloat, color: NSColor) {
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: textSize, weight: .semibold), .foregroundColor: color,
        ])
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
