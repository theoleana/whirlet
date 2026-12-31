import AppKit
import ConverterCore

/// The bin that appears beside the wheel once a file is dragged off it. A window of its own: a larger wheel window would
/// catch files that are let go beside the wheel.
final class BinPanel: FloatingPanel {
    static let radius: CGFloat = 34
    let bin = BinView()

    init() {
        super.init(size: bin.frame.size)
        contentView = bin
        hasShadow = false
        ignoresMouseEvents = false
    }

    private var isGoing = false

    func appear(at center: NSPoint) {
        guard !isVisible || isGoing else { return }
        isGoing = false
        bin.begin()
        setFrameOrigin(NSPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2))
        alphaValue = 1
        orderFrontRegardless()
        fadeIn()
    }

    /// A drop that is on its way still arrives while it fades.
    func disappear() {
        guard isVisible, !isGoing else { return }
        guard !bin.reducesMotion() else { return orderOut(nil) }
        isGoing = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.isGoing else { return }
            self.isGoing = false
            self.orderOut(nil)
        })
    }
}

/// Takes the drop, by the same rules as the wheel: it does what was highlighted, and the other app never removes anything itself.
final class BinView: NSView {
    /// The bin can appear right under a file that is on its way out. Letting go only counts once it could be seen.
    static let pause: TimeInterval = 0.2

    var onDrop: (([URL]) -> Void)?
    var onDragFinished: (() -> Void)?
    /// Replaced in tests.
    var clock = { ProcessInfo.processInfo.systemUptime }
    var reducesMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    let face = BinFace()
    private var began: TimeInterval = 0

    init() {
        let side = 2 * (BinPanel.radius + WheelView.margin), glass: NSView
        face.frame = NSRect(x: 0, y: 0, width: 2 * BinPanel.radius, height: 2 * BinPanel.radius)
        glass = GlassBackground.wrap(face, cornerRadius: BinPanel.radius)
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        addSubview(glass)
        GlassBackground.resize(glass, to: bounds.insetBy(dx: WheelView.margin, dy: WheelView.margin), cornerRadius: BinPanel.radius)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func begin() {
        began = clock()
        face.isChosen = false
    }

    override func draw(_ dirtyRect: NSRect) { WheelView.drawShadow(around: bounds.insetBy(dx: WheelView.margin, dy: WheelView.margin), in: bounds) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func wantsPeriodicDraggingUpdates() -> Bool { true }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        // Whirlet puts it in the Bin itself, so no plus sign, and never .move or .delete.
        let operation = [NSDragOperation.generic, .copy, .link].first { sender.draggingSourceOperationMask.contains($0) } ?? []
        face.isChosen = operation != [] && clock() - began >= Self.pause && hypot(point.x - bounds.midX, point.y - bounds.midY) <= BinPanel.radius
        return face.isChosen ? operation : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { face.isChosen = false }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = WheelView.files(on: sender.draggingPasteboard)
        guard face.isChosen, !files.isEmpty else { return false }
        onDrop?(files)
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { onDragFinished?() }
}

final class BinFace: NSView {
    var isChosen = false { didSet { if isChosen != oldValue { needsDisplay = true } } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        Look.theme.glass.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : isDark ? 0.26 : 0.40).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        if isChosen {
            Look.accent.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 5, dy: 5)).fill()
        }
        let color = isChosen ? Look.theme.letters : NSColor.labelColor
        let text = NSAttributedString(string: "Bin", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color]), size = text.size()
        let icon = NSImage(systemSymbolName: "trash", accessibilityDescription: "Bin")?.withSymbolConfiguration(.init(pointSize: 18, weight: .regular).applying(.init(paletteColors: [color])))
        let picture = icon?.size ?? .zero, bottom = bounds.midY - (picture.height + 1 + size.height) / 2
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bottom))
        icon?.draw(in: NSRect(x: bounds.midX - picture.width / 2, y: bottom + size.height + 1, width: picture.width, height: picture.height))
        WheelFace.drawEdge(of: bounds, isDark: isDark)
    }
}
