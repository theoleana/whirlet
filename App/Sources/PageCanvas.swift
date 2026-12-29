import AppKit
import ConverterCore

/// The pages of a PDF under each other, with boxes on them that can be drawn, moved and resized. Only what can be seen is drawn.
final class PageCanvas: NSView {
    enum Style {
        /// Dragging on a page draws a black box.
        case boxes
        /// A click on a page places this picture, which keeps its shape.
        case stamp(NSImage)
        /// A click on a page is where words go.
        case typed
    }

    var style = Style.boxes { didSet { needsDisplay = true } }
    private(set) var list = MarkList()
    var onChange: () -> Void = {}
    /// For typed words: a click on an empty place, and a double click on words.
    var onWrite: (CGPoint, Int) -> Void = { _, _ in }
    var onRewrite: (MarkList.Mark) -> Void = { _ in }
    var onLayOut: () -> Void = {}
    /// Being typed right now, so a field is shown in its place.
    var covered: Int? { didSet { needsDisplay = true } }
    var isWriting = false
    /// VoiceOver's words for one box.
    var markName = "Black box"

    /// Only shown, in orange: places that could be covered. The strong ones are what is being looked at.
    var suggestions: [PageArea] = [] { didSet { needsDisplay = true } }
    var strong: [PageArea] = [] { didSet { needsDisplay = true } }

    private let pictures: PageThumbnails
    /// As shown, in points.
    private var sizes: [CGSize] = []
    private(set) var frames: [CGRect] = []
    /// Points on the screen for each point of the PDF; 1 is as wide as the window.
    private(set) var zoom: CGFloat = 1
    /// The pictures of the pages that can be seen, also the blurred ones from before zooming.
    private var shown: [Int: NSImage] = [:]
    private static let gap: CGFloat = 16
    static let zooms: ClosedRange<CGFloat> = 0.25...6

    private enum Gesture {
        case draw(page: Int, from: CGPoint)
        case move(id: Int, grip: CGPoint)
        /// `fixed` is the opposite corner.
        case resize(id: Int, fixed: CGPoint)
    }
    private var gesture: Gesture?
    /// What the mouse is making right now; it becomes one step for Undo when the button comes up.
    private var draft: PageArea?

    init(_ pictures: PageThumbnails) {
        self.pictures = pictures
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        pictures.onReady = { [weak self] page, picture in
            guard let self, self.visiblePages.contains(page) else { return }
            self.shown[page] = picture
            self.setNeedsDisplay(self.frames[page])
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Pages")
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Pages

    func open(_ sizes: [CGSize]) {
        self.sizes = sizes
        layOut()
    }

    private var room: CGFloat { max((enclosingScrollView?.contentSize.width ?? bounds.width) - 2 * Self.gap, 50) }

    /// Called when the window changes its size, too.
    func layOut() {
        // Half of the pages are no wider than this, so one huge drawing doesn't make the others tiny.
        let widths = sizes.map(\.width).sorted(), usual = max(widths.isEmpty ? 1 : widths[widths.count / 2], 1)
        var y = Self.gap, widest: CGFloat = 0
        frames = sizes.map { size in
            let scale = min(room * zoom / usual, room * max(zoom, 1) / max(size.width, 1), 30_000 / max(size.height, 1))
            let frame = CGRect(x: 0, y: y, width: max(size.width * scale, 1), height: max(size.height * scale, 1))
            y += frame.height + Self.gap
            widest = max(widest, frame.width)
            return frame
        }
        let width = max(widest + 2 * Self.gap, room + 2 * Self.gap)
        frames = frames.map { $0.offsetBy(dx: ((width - $0.width) / 2).rounded(), dy: 0) }
        setFrameSize(NSSize(width: width, height: max(y, enclosingScrollView?.contentSize.height ?? 0)))
        let longest = visiblePages.map { max(frames[$0].width, frames[$0].height) }.max() ?? 600
        // In steps, so a small change of size doesn't draw everything again. Beyond 3000 it would only cost memory.
        pictures.side = min((longest * 2 / 500).rounded(.up) * 500, 3000)
        onLayOut()
        needsDisplay = true
    }

    /// Keeps the middle of what can be seen in the middle.
    func setZoom(_ new: CGFloat) {
        let new = min(max(new, Self.zooms.lowerBound), Self.zooms.upperBound)
        guard new != zoom, bounds.height > 0 else { return }
        let middle = CGPoint(x: visibleRect.midX / bounds.width, y: visibleRect.midY / bounds.height)
        zoom = new
        layOut()
        let size = visibleRect.size
        scroll(CGPoint(x: middle.x * bounds.width - size.width / 2, y: middle.y * bounds.height - size.height / 2))
        onChange()
    }

    override func magnify(with event: NSEvent) { setZoom(zoom * (1 + event.magnification)) }

    var visiblePages: Range<Int> {
        let area = visibleRect
        guard let first = frames.firstIndex(where: { $0.maxY > area.minY }) else { return 0..<0 }
        let end = frames[first...].firstIndex { $0.minY >= area.maxY } ?? frames.count
        return first..<max(end, first)
    }

    /// The page that takes most of the window.
    var currentPage: Int? { visiblePages.max { frames[$0].intersection(visibleRect).height < frames[$1].intersection(visibleRect).height } }

    var allVisibleAreDrawn: Bool { !visiblePages.isEmpty && visiblePages.allSatisfy { shown[$0] != nil } }

    func frame(of area: PageArea) -> CGRect {
        let page = frames[area.index], r = area.rect
        return CGRect(x: page.minX + r.minX * page.width, y: page.minY + r.minY * page.height, width: r.width * page.width, height: r.height * page.height)
    }

    private func area(_ rect: CGRect, on page: Int) -> PageArea? {
        let frame = frames[page]
        return PageArea(index: page, rect: CGRect(x: (rect.minX - frame.minX) / frame.width, y: (rect.minY - frame.minY) / frame.height, width: rect.width / frame.width, height: rect.height / frame.height)).onPage
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let visible = visiblePages
        shown = shown.filter { visible.contains($0.key) }
        for page in visible {
            let frame = frames[page]
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 7
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
            NSColor.white.setFill()
            frame.fill()
            NSGraphicsContext.restoreGraphicsState()
            if let picture = pictures.picture(of: page) { shown[page] = picture }
            shown[page]?.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        for area in suggestions where visible.contains(area.index) {
            let rect = frame(of: area), isStrong = strong.contains(area)
            NSColor.systemOrange.withAlphaComponent(isStrong ? 0.45 : 0.2).setFill()
            rect.fill(using: .sourceOver)
            NSColor.systemOrange.setStroke()
            let edge = NSBezierPath(rect: rect)
            edge.lineWidth = isStrong ? 3 : 1
            edge.stroke()
        }
        for mark in list.marks where visible.contains(mark.area.index) && mark.id != list.selected && mark.id != covered { drawMark(mark, mark.area, isSelected: false) }
        if let mark = list.selectedMark, visible.contains(mark.area.index), draft == nil, mark.id != covered { drawMark(mark, mark.area, isSelected: true) }
        if let draft { drawMark(list.selectedMark, draft, isSelected: true) }
    }

    /// Points on the screen for each point of this page.
    func scale(of page: Int) -> CGFloat { frames[page].width / max(sizes[page].width, 0.01) }

    private func drawMark(_ mark: MarkList.Mark?, _ area: PageArea, isSelected: Bool) {
        let rect = frame(of: area)
        switch style {
        case .boxes:
            // The selected one lets through what it covers, to check it.
            NSColor.black.withAlphaComponent(isSelected ? 0.6 : 1).setFill()
            rect.fill()
        case .stamp(let picture):
            picture.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        case .typed:
            guard let text = mark?.text, let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            TypedText.draw(text, in: CGRect(origin: .zero, size: rect.size), context)
            context.restoreGState()
        }
        guard isSelected else { return }
        Look.accent.setStroke()
        let edge = NSBezierPath(rect: rect)
        edge.lineWidth = 2
        edge.stroke()
        guard draft == nil else { return }
        for corner in Self.corners(rect) {
            let dot = NSBezierPath(ovalIn: CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8))
            NSColor.white.setFill()
            dot.fill()
            dot.stroke()
        }
        let button = removeButton(rect)
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: button).fill()
        let cross = NSBezierPath(), inner = button.insetBy(dx: 6, dy: 6)
        cross.move(to: CGPoint(x: inner.minX, y: inner.minY))
        cross.line(to: CGPoint(x: inner.maxX, y: inner.maxY))
        cross.move(to: CGPoint(x: inner.maxX, y: inner.minY))
        cross.line(to: CGPoint(x: inner.minX, y: inner.maxY))
        cross.lineWidth = 2
        NSColor.white.setStroke()
        cross.stroke()
    }

    private static func corners(_ rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    /// Outside the box, so that it can't be hit by mistake on a small one.
    func removeButton(_ rect: CGRect) -> CGRect {
        CGRect(x: min(rect.maxX + 6, bounds.maxX - 20), y: max(rect.minY - 22, 2), width: 18, height: 18)
    }

    // MARK: Changing

    private func changed() {
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .layoutChanged)
        onChange()
    }

    @discardableResult func add(_ areas: [PageArea]) -> Int {
        defer { changed() }
        return list.add(areas)
    }

    func removeSelected() { list.removeSelected(); changed() }
    func undo() { list.undo(); changed() }
    func redo() { list.redo(); changed() }

    /// Signatures that are placed already get the new picture, as wide as before if it fits.
    func setStamp(_ picture: NSImage) {
        style = .stamp(picture)
        let shape = picture.size.height / max(picture.size.width, 1)
        list.reshape { area in
            let old = frame(of: area), page = frames[area.index], width = min(old.width, page.height / shape)
            return PageArea(index: area.index, rect: inside(CGRect(x: old.minX, y: old.minY, width: width, height: width * shape), area.index))
        }
        changed()
    }

    /// Without the mouse: in the middle of the page that is shown.
    func addInTheMiddle() {
        guard let page = currentPage else { return }
        let seen = frames[page].intersection(visibleRect)
        if case .stamp = style { return place(at: CGPoint(x: seen.midX, y: seen.midY), on: page) }
        if case .typed = style { return onWrite(CGPoint(x: seen.midX, y: seen.midY), page) }
        if let area = area(CGRect(x: seen.midX - seen.width * 0.15, y: seen.midY - 12, width: seen.width * 0.3, height: 24), on: page) { add([area]) }
    }

    private func place(at point: CGPoint, on page: Int) {
        guard case .stamp(let picture) = style, picture.size.width > 0, picture.size.height > 0 else { return }
        let frame = frames[page], shape = picture.size.height / picture.size.width
        let width = min(frame.width * 0.3, frame.height * 0.3 / shape)
        add([PageArea(index: page, rect: inside(CGRect(x: point.x - width / 2, y: point.y - width * shape / 2, width: width, height: width * shape), page))])
    }

    /// Words with their left end at `point`, in letters of this many points. Moved onto the page, and made smaller if they don't fit.
    func write(_ text: String, letters: CGFloat, at point: CGPoint, on page: Int, instead id: Int? = nil) {
        let frame = frames[page], natural = TypedText.size(text, letters: letters * scale(of: page))
        let fit = min(1, frame.width / natural.width, frame.height / natural.height), size = CGSize(width: natural.width * fit, height: natural.height * fit)
        guard let area = PageArea(index: page, rect: inside(CGRect(x: point.x, y: point.y - size.height / 2, width: size.width, height: size.height), page)).onPage else { return }
        if let id { list.replace(id, with: area, text: text) } else { list.add(area, text: text) }
        changed()
    }

    func remove(_ id: Int) { list.select(id); removeSelected() }

    /// Height for each width, for what keeps its shape.
    private func shape(_ area: PageArea) -> CGFloat? {
        switch style {
        case .boxes: return nil
        case .stamp(let picture): return picture.size.height / picture.size.width
        case .typed: let rect = frame(of: area); return rect.height / max(rect.width, 0.01)
        }
    }

    /// Moved onto the page without changing its shape, in fractions.
    private func inside(_ rect: CGRect, _ page: Int) -> CGRect {
        let frame = frames[page]
        let x = min(max(rect.minX, frame.minX), frame.maxX - rect.width), y = min(max(rect.minY, frame.minY), frame.maxY - rect.height)
        return CGRect(x: (x - frame.minX) / frame.width, y: (y - frame.minY) / frame.height, width: rect.width / frame.width, height: rect.height / frame.height)
    }

    private func resized(_ area: PageArea, fixed: CGPoint, to point: CGPoint) -> PageArea? {
        let frame = frames[area.index]
        var point = CGPoint(x: min(max(point.x, frame.minX), frame.maxX), y: min(max(point.y, frame.minY), frame.maxY))
        if let shape = shape(area) {
            let right = point.x >= fixed.x, down = point.y >= fixed.y
            let room = min(right ? frame.maxX - fixed.x : fixed.x - frame.minX, (down ? frame.maxY - fixed.y : fixed.y - frame.minY) / shape)
            let width = min(max(abs(point.x - fixed.x), 12), room)
            point = CGPoint(x: fixed.x + (right ? width : -width), y: fixed.y + (down ? width : -width) * shape)
        }
        return self.area(CGRect(x: min(fixed.x, point.x), y: min(fixed.y, point.y), width: abs(point.x - fixed.x), height: abs(point.y - fixed.y)), on: area.index)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let wasWriting = isWriting
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if let mark = list.selectedMark {
            let rect = frame(of: mark.area), corners = Self.corners(rect)
            if removeButton(rect).insetBy(dx: -2, dy: -2).contains(point) { return removeSelected() }
            if let index = corners.firstIndex(where: { hypot($0.x - point.x, $0.y - point.y) <= 8 }) { return gesture = .resize(id: mark.id, fixed: corners[(index + 2) % 4]) }
        }
        // The last one is on top.
        if let mark = list.marks.last(where: { frame(of: $0.area).insetBy(dx: -2, dy: -2).contains(point) }) {
            let rect = frame(of: mark.area)
            list.select(mark.id)
            if case .typed = style, event.clickCount == 2 { changed(); return onRewrite(mark) }
            gesture = .move(id: mark.id, grip: CGPoint(x: point.x - rect.minX, y: point.y - rect.minY))
            return changed()
        }
        list.select(nil)
        changed()
        guard let page = frames.firstIndex(where: { $0.contains(point) }) else { return }
        switch style {
        case .stamp: place(at: point, on: page)
        case .typed: if !wasWriting { onWrite(point, page) }  // Otherwise the click only ends the typing.
        case .boxes: gesture = .draw(page: page, from: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch gesture {
        case .draw(let page, let from):
            draft = area(CGRect(x: min(from.x, point.x), y: min(from.y, point.y), width: abs(point.x - from.x), height: abs(point.y - from.y)), on: page)
        case .move(let id, let grip):
            guard let mark = list.marks.first(where: { $0.id == id }) else { return }
            let size = frame(of: mark.area).size
            // Onto the page under the pointer, if it fits there.
            let page = frames.firstIndex { $0.contains(point) && $0.width >= size.width && $0.height >= size.height } ?? mark.area.index
            draft = PageArea(index: page, rect: inside(CGRect(origin: CGPoint(x: point.x - grip.x, y: point.y - grip.y), size: size), page))
        case .resize(let id, let fixed):
            guard let mark = list.marks.first(where: { $0.id == id }) else { return }
            draft = resized(mark.area, fixed: fixed, to: point)
        case nil: return
        }
        autoscroll(with: event)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { (gesture, draft) = (nil, nil); changed() }
        guard let draft else { return }
        let size = frame(of: draft).size
        // A click with a trembling hand isn't a box.
        guard min(size.width, size.height) >= 3 else { return }
        switch gesture {
        case .draw: list.add([draft])
        case .move(let id, _), .resize(let id, _): list.replace(id, with: draft)
        case nil: break
        }
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        switch event.specialKey {
        case .delete, .deleteForward, .backspace: list.selected == nil ? NSSound.beep() : removeSelected()
        case .carriageReturn, .enter:
            if case .typed = style, let mark = list.selectedMark { onRewrite(mark) } else { super.keyDown(with: event) }
        case .tab where list.selectNext(1), .backTab where list.selectNext(-1): showSelected()
        case .tab: window?.selectNextKeyView(self)
        case .backTab: window?.selectPreviousKeyView(self)
        case .leftArrow: nudge(-1, 0, flags)
        case .rightArrow: nudge(1, 0, flags)
        case .upArrow: nudge(0, -1, flags)
        case .downArrow: nudge(0, 1, flags)
        case .pageUp, .pageDown: scroll(CGPoint(x: visibleRect.minX, y: visibleRect.minY + visibleRect.height * (event.specialKey == .pageUp ? -0.9 : 0.9)))
        default: super.keyDown(with: event)
        }
    }

    /// Arrows move the selected box, with Shift further, and with Option change its size. Without one, they scroll.
    private func nudge(_ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags) {
        guard let mark = list.selectedMark else { return scroll(CGPoint(x: visibleRect.minX + x * 40, y: visibleRect.minY + y * 40)) }
        let step: CGFloat = flags.contains(.shift) ? 20 : 2, rect = frame(of: mark.area)
        if flags.contains(.option) {
            var corner = CGPoint(x: rect.maxX + x * step, y: rect.maxY + y * step)
            if shape(mark.area) != nil { corner.x = rect.maxX + (x + y) * step }
            corner = CGPoint(x: max(corner.x, rect.minX + 4), y: max(corner.y, rect.minY + 4))
            if let area = resized(mark.area, fixed: rect.origin, to: corner) { list.replace(mark.id, with: area) }
        } else {
            list.replace(mark.id, with: PageArea(index: mark.area.index, rect: inside(rect.offsetBy(dx: x * step, dy: y * step), mark.area.index)))
        }
        showSelected()
    }

    func showSelected() {
        if let mark = list.selectedMark { scrollToVisible(frame(of: mark.area).insetBy(dx: -30, dy: -60)) }
        changed()
    }

    func show(_ area: PageArea) { if frames.indices.contains(area.index) { scrollToVisible(frame(of: area).insetBy(dx: -30, dy: -60)) } }

    override func scroll(_ point: NSPoint) {
        let seen = visibleRect.size
        super.scroll(CGPoint(x: min(max(point.x, 0), max(bounds.width - seen.width, 0)), y: min(max(point.y, 0), max(bounds.height - seen.height, 0))))
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: subviews) + list.marks.enumerated().map { place, mark in
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(.image)
            element.setAccessibilityParent(self)
            element.setAccessibilityLabel("\(markName) \(place + 1) of \(list.marks.count), on page \(mark.area.index + 1)")
            if let text = mark.text { element.setAccessibilityValue(text) }
            element.setAccessibilityFrame(window?.convertToScreen(convert(frame(of: mark.area), to: nil)) ?? .zero)
            element.setAccessibilitySelected(mark.id == list.selected)
            element.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Select") { [weak self] in
                self?.list.select(mark.id)
                self?.showSelected()
                return true
            }, NSAccessibilityCustomAction(name: "Remove") { [weak self] in
                self?.list.select(mark.id)
                self?.removeSelected()
                return true
            }])
            return element
        }
    }
}
