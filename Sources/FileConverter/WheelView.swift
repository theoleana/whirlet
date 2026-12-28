import AppKit
import ConverterCore

/// Draws the wheel and receives the drop.
final class WheelView: NSView {
    static let diameter: CGFloat = 240

    var onDrop: ((Segment, [URL]) -> Void)?
    var onDragFinished: (() -> Void)?

    private let segments: [Segment]
    private let geometry: WheelGeometry
    private(set) var highlighted: WheelGeometry.Hit = .outside {
        didSet { if highlighted != oldValue { needsDisplay = true } }
    }

    init(segments: [Segment]) {
        self.segments = segments
        geometry = WheelGeometry(segmentCount: segments.count, hubRadius: 36, outerRadius: Self.diameter / 2 - 4)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func reset() { highlighted = .outside }

    private func hit(_ sender: NSDraggingInfo) -> WheelGeometry.Hit {
        let point = convert(sender.draggingLocation, from: nil)
        return geometry.hit(CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY))
    }

    // MARK: Receiving the drag

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        highlighted = hit(sender)
        guard case .segment = highlighted else { return [] }
        // Only ever offer operations that leave the original where it is (never .move or .delete).
        let allowed = sender.draggingSourceOperationMask
        return [.copy, .generic, .link].first { allowed.contains($0) } ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = .outside }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard case .segment(let index) = hit(sender) else { return false }
        // The only place the dragged files are looked at.
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onDrop?(segments[index], urls.map { ($0 as NSURL).filePathURL ?? $0 })
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { onDragFinished?() }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        for index in segments.indices { drawSegment(index, center: center) }

        let hub = NSBezierPath(ovalIn: NSRect(
            x: center.x - geometry.hubRadius + 3, y: center.y - geometry.hubRadius + 3,
            width: 2 * geometry.hubRadius - 6, height: 2 * geometry.hubRadius - 6))
        NSColor(white: highlighted == .hub ? 0.28 : 0.16, alpha: 0.95).setFill()
        hub.fill()
        drawLabel("Cancel", symbol: "xmark", at: center, symbolSize: 14, textSize: 10,
                  color: NSColor(white: 1, alpha: 0.75))
    }

    private func drawSegment(_ index: Int, center: CGPoint) {
        let isHot = highlighted == .segment(index)
        let mid = geometry.midAngle(of: index)
        let path = NSBezierPath()
        if segments.count == 1 {
            path.appendOval(in: circle(center, geometry.outerRadius))
            path.appendOval(in: circle(center, geometry.hubRadius))
            path.windingRule = .evenOdd
        } else {
            let start = (mid - geometry.sweep / 2) * 180 / .pi, end = (mid + geometry.sweep / 2) * 180 / .pi
            path.appendArc(withCenter: center, radius: geometry.outerRadius, startAngle: start, endAngle: end)
            path.appendArc(withCenter: center, radius: geometry.hubRadius, startAngle: end, endAngle: start, clockwise: true)
            path.close()
        }
        (isHot ? NSColor.controlAccentColor : NSColor(white: 0.13, alpha: 0.92)).setFill()
        path.fill()
        NSColor(white: 1, alpha: isHot ? 0.6 : 0.2).setStroke()
        path.lineWidth = 1.5
        path.stroke()

        let radius = (geometry.hubRadius + geometry.outerRadius) / 2
        drawLabel(segments[index].title, symbol: segments[index].symbol,
                  at: CGPoint(x: center.x + cos(mid) * radius, y: center.y + sin(mid) * radius),
                  symbolSize: 24, textSize: 15, color: .white)
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> NSRect { NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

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
