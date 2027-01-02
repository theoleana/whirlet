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
    /// The groups, on a smaller sheet of glass of their own that never moves. Hidden if there are no groups.
    private let groupFace = WheelFace()
    private let groupGlass: NSView
    private var growth: Timer?
    private var radius: CGFloat
    private(set) var tracker: WheelTracker
    var highlighted: WheelGeometry.Hit { tracker.hit }
    var glassRadius: CGFloat { radius }
    /// The wheel opens under the pointer, so resting on Cancel only means something after having been elsewhere.
    private var hasLeftHub = false
    var isCancelling: Bool { hasLeftHub && tracker.hit == .hub }
    var faceForTesting: WheelFace { face }

    /// Works by click and keyboard, for files selected in Finder.
    var isChoosing = false {
        didSet {
            groupFace.showsFocus = isChoosing
            face.showsFocus = isChoosing
            items = [:]
            updateTrackingAreas()
        }
    }
    /// Without files: a click opens a favourite folder.
    var opensFolders = false
    /// Nil means Cancel.
    var onChoose: (WheelOption?) -> Void = { _ in }
    private var items: [String: WheelItem] = [:]

    /// The newest files of the folder that the pointer rests on.
    let shelf = RecentShelf()
    let drag = FileDrag()
    /// The files that are shown, their previews or the highlighted one changed. For the list beside the wheel.
    var onFiles: (() -> Void)?
    var onOpenFile: ((URL) -> Void)?
    private(set) var filesFolder: URL?
    var files: [RecentShelf.Item] { filesFolder.map(shelf.items) ?? [] }
    /// How far the pointer moves with the button held before it is a drag and not a click.
    static let dragStart: CGFloat = 4
    private var pressed: (place: Int, at: CGPoint)?
    /// The keyboard went outwards before the files were there.
    private var entersFiles = false
    /// The glass grew, shrank or moved.
    var onResize: (() -> Void)?
    /// Looks at each key first. True if it was for the open apps beside the wheel.
    var takesKey: ((NSEvent) -> Bool)?

    init(segments: [WheelOption], favourites: Set<String> = []) {
        tracker = WheelTracker(WheelMenu(segments, favourites: favourites))
        radius = tracker.visibleRadius
        face.tracker = tracker
        face.frame = NSRect(x: 0, y: 0, width: 2 * radius, height: 2 * radius)
        glass = GlassBackground.wrap(face, cornerRadius: radius)
        let inner = tracker.ring.outerRadius
        groupFace.sheet = .groups
        groupFace.frame = NSRect(x: 0, y: 0, width: 2 * inner, height: 2 * inner)
        groupGlass = GlassBackground.wrap(groupFace, cornerRadius: inner)
        super.init(frame: .zero)
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 9
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        groupGlass.wantsLayer = true
        groupGlass.shadow = shadow
        setFrameSize(wantedSize)
        addSubview(glass)
        addSubview(groupGlass)
        updateFaces()
        layOutGlass()
        registerForDraggedTypes([.fileURL])
        shelf.onFiles = { [weak self] in self?.showFiles(of: $0) }
        shelf.onPicture = { [weak self] in self?.updateFaces() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Large enough for an open group from the start, so the window never moves during a drag.
    var wantedSize: NSSize {
        let side = 2 * (tracker.fullRadius + Self.margin)
        return NSSize(width: side, height: side)
    }

    /// `files` only for the folder wheel.
    func show(_ segments: [WheelOption], favourites: Set<String> = [], files style: RecentFilesStyle = .off) {
        growth?.invalidate()
        hasLeftHub = false
        isFolding = false
        closeFiles()
        tracker = WheelTracker(WheelMenu(segments, favourites: favourites), files: style)
        updateFaces()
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
        let hasGroups = tracker.hasOuterRing, inner = min(tracker.ring.outerRadius, radius)
        GlassBackground.resize(groupGlass, to: NSRect(x: bounds.midX - inner, y: bounds.midY - inner, width: 2 * inner, height: 2 * inner), cornerRadius: inner)
        groupGlass.isHidden = !hasGroups
        glass.isHidden = hasGroups && radius <= inner  // Nothing of it could be seen.
        needsDisplay = true
        onResize?()
    }

    private func updateFaces() {
        face.sheet = tracker.hasOuterRing ? .options : .all
        face.files = tracker.style == .ring ? files : []
        face.leaving = drag.place
        face.tracker = tracker
        face.isCancelling = isCancelling
        onFiles?()
        guard tracker.hasOuterRing else { return }
        groupFace.tracker = tracker
        groupFace.isCancelling = isCancelling
    }

    /// The wheel's own shadow, only around the glass and never under it.
    override func draw(_ dirtyRect: NSRect) {
        Self.drawShadow(around: NSRect(x: bounds.midX - radius, y: bounds.midY - radius, width: 2 * radius, height: 2 * radius), in: bounds)
    }

    static func drawShadow(around glass: NSRect, in bounds: NSRect) {
        let circle = NSBezierPath(ovalIn: glass)
        let around = NSBezierPath(rect: bounds)
        around.append(circle)
        around.windingRule = .evenOdd
        around.addClip()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.36)
        shadow.shadowBlurRadius = 15
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()
        NSColor.black.setFill()
        circle.fill()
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
            guard progress == 1 else { return }
            timer.invalidate()
            self.grow()  // The files may have gone or come meanwhile.
        }
        RunLoop.main.add(timer, forMode: .common)
        growth = timer
    }

    /// While it closes, the wheel still catches the drag, so that nothing lands in the folder underneath, but it takes no drop.
    private(set) var isFolding = false
    private var unfolded: CGFloat = 0

    /// Closes into the middle, from 0 (as it was) to 1, when only a dot is left. `show` opens it up again.
    func fold(_ progress: CGFloat) {
        if !isFolding {
            growth?.invalidate()
            isFolding = true
            unfolded = radius
        }
        radius = unfolded + (tracker.ring.hubRadius * 0.5 - unfolded) * progress
        layOutGlass()
    }

    /// Let go in the middle: that is what Cancel means, also if the pointer never left it.
    func showCancelled() {
        tracker.move(to: .zero, at: clock())
        hasLeftHub = true
        updateFaces()
    }

    /// `point` is in the window.
    func isOnHub(_ point: NSPoint) -> Bool { distance(point) <= tracker.ring.hubRadius }

    /// From the middle. `point` is in the window.
    func distance(_ point: NSPoint) -> CGFloat {
        let point = convert(point, from: nil)
        return hypot(point.x - bounds.midX, point.y - bounds.midY)
    }

    private func follow(_ sender: NSDraggingInfo) {
        let point = convert(sender.draggingLocation, from: nil)
        move(to: CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY))
    }

    /// `offset` is measured from the centre.
    func pointForTesting(_ offset: CGPoint) { move(to: offset) }

    private func move(to offset: CGPoint) {
        tracker.move(to: offset, at: clock())
        if tracker.hit != .hub { hasLeftHub = true }
        updateFaces()
        grow()
    }

    // MARK: Click and keyboard

    override var acceptsFirstResponder: Bool { isChoosing }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        if isChoosing { addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
    }

    override func mouseMoved(with event: NSEvent) { if isChoosing { hover(offset(event)) } }
    /// On the way to the list, or away: a folder it only passed over doesn't count.
    override func mouseExited(with event: NSEvent) { if isChoosing, tracker.style != .off { leaveWheel() } }

    func leaveWheel() {
        shelf.rest(on: nil)
        tracker.leave()
        updateFaces()
    }

    override func mouseDown(with event: NSEvent) {
        guard isChoosing else { return }
        hover(offset(event))
        pressed = tracker.file.map { ($0, offset(event)) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return mouseMoved(with: event) }
        let now = offset(event)
        guard hypot(now.x - pressed.at.x, now.y - pressed.at.y) > Self.dragStart else { return }
        self.pressed = nil
        dragFile(pressed.place, from: self, convert(face.pictureFrame(pressed.place), from: face), event)
    }

    override func mouseUp(with event: NSEvent) {
        pressed = nil
        if isChoosing, !drag.isRunning { click(offset(event)) }
    }

    // MARK: Recent files

    func dragFile(_ place: Int, from view: NSView, _ frame: NSRect, _ event: NSEvent) {
        guard files.indices.contains(place) else { return }
        shelf.rest(on: nil)
        drag.begin(files[place], at: place, from: view, frame, event)
        tracker.leave()
        updateFaces()
    }

    private func folder(in slice: Int) -> URL? {
        guard tracker.style != .off, tracker.menu.slices.indices.contains(slice), case .option(let option) = tracker.menu.slices[slice] else { return nil }
        return FavouriteFolders.folder(option)
    }

    private func showFiles(of folder: URL) {
        guard isChoosing, !drag.isRunning, let slice = tracker.menu.slices.indices.first(where: { self.folder(in: $0) == folder }) else { return }
        let count = shelf.items(folder).count
        filesFolder = count > 0 ? folder : nil
        tracker.show(files: count, of: slice)
        if entersFiles { tracker.enterGroup() }
        entersFiles = false
        showSteps()
    }

    func closeFiles() {
        shelf.close()
        (filesFolder, pressed, entersFiles) = (nil, nil, false)
    }

    /// The pointer is on a row of the list, or on none.
    func pointAtFile(_ place: Int?) {
        guard isChoosing, !drag.isRunning else { return }
        shelf.rest(on: nil)
        if let place { tracker.point(at: .outer(place)) } else { tracker.leave() }
        updateFaces()
    }

    func openFile(_ place: Int) { if files.indices.contains(place) { onOpenFile?(files[place].file.url) } }

    private func offset(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY)
    }

    /// A pointer that comes to rest sends nothing more, so another group under it gets one more look.
    func hover(_ offset: CGPoint) {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        move(to: offset)
        if case .segment(let slice) = tracker.hit, tracker.files?.slice != slice { shelf.rest(on: folder(in: slice)) } else { shelf.rest(on: nil) }
        if tracker.isWaiting { perform(#selector(rested), with: NSValue(point: offset), afterDelay: WheelTracker.switchDelay + 0.01, inModes: [.common]) }
    }

    @objc private func rested(_ offset: NSValue) { if isChoosing { move(to: offset.pointValue) } }

    func click(_ offset: CGPoint) {
        move(to: offset)
        if let option = tracker.option { return onChoose(option) }
        if let file = tracker.file { return openFile(file) }
        if tracker.hit == .hub || hypot(offset.x, offset.y) > radius { return onChoose(nil) }
        tracker.openGroupHere()
        showSteps()
    }

    override func keyDown(with event: NSEvent) {
        guard isChoosing else { return super.keyDown(with: event) }
        if takesKey?(event) == true { return }
        let isRightToLeft = userInterfaceLayoutDirection == .rightToLeft
        if tracker.style == .list, let file = tracker.file {
            switch event.keyCode {
            case 125: return step(.next)
            case 126 where file > 0: return step(.previous)
            case 123, 124, 126: return step(.inward)
            default: break
            }
        }
        switch event.keyCode {
        case 123: step(isRightToLeft ? .next : .previous)
        case 124: step(isRightToLeft ? .previous : .next)
        case 48: step(event.modifierFlags.contains(.shift) ? .previous : .next)
        case 126: step(.outward)
        case 125: step(.inward)
        case 36, 76, 49: press()
        case 53: onChoose(nil)
        default: super.keyDown(with: event)
        }
    }

    private func step(_ step: WheelTracker.Step) {
        shelf.rest(on: nil)
        entersFiles = false
        if step == .outward, case .segment(let slice) = tracker.hit, tracker.files?.slice != slice, let folder = folder(in: slice) {
            entersFiles = true
            return shelf.look(in: folder)
        }
        tracker.step(step)
        showSteps()
    }

    func stepForTesting(to places: [WheelGeometry.Hit]) {
        places.forEach { tracker.point(at: $0) }
        showSteps()
    }

    private func press() {
        if let option = tracker.option { return onChoose(option) }
        if let file = tracker.file { return openFile(file) }
        if tracker.hit == .hub, hasLeftHub { return onChoose(nil) }
        tracker.enterGroup()
        showSteps()
    }

    private func showSteps() {
        if tracker.hit != .hub { hasLeftHub = true }
        updateFaces()
        grow()
        if let item = accessibilityFocusedUIElement { NSAccessibility.post(element: item, notification: .focusedUIElementChanged) }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { isChoosing }
    override func accessibilityRole() -> NSAccessibility.Role? { isChoosing ? .group : super.accessibilityRole() }
    override func accessibilityLabel() -> String? { "\(opensFolders ? "Folder to open" : "What to make"). Arrow keys move, Return chooses, Escape cancels." }

    override func accessibilityChildren() -> [Any]? {
        guard isChoosing else { return super.accessibilityChildren() }
        let count = files.isEmpty ? tracker.menu.options(inGroup: tracker.openGroup).count : files.count, options = (0..<count).map { WheelGeometry.Hit.outer($0) }
        return tracker.menu.slices.indices.map { item(.segment($0)) } + options.map(item) + [item(.hub)]
    }

    override var accessibilityFocusedUIElement: Any? {
        guard isChoosing else { return super.accessibilityFocusedUIElement }
        switch tracker.hit {
        case .segment, .outer: return item(tracker.hit)
        case .hub, .outside: return self
        }
    }

    /// Where a row of the list is, as if it were in this view.
    var listFrame: (Int) -> NSRect? = { _ in nil }

    private func item(_ hit: WheelGeometry.Hit) -> WheelItem {
        let ring = tracker.ring, title: String, place: CGPoint, size: CGFloat
        func point(_ angle: CGFloat, _ radius: CGFloat) -> CGPoint { CGPoint(x: bounds.midX + cos(angle) * radius, y: bounds.midY + sin(angle) * radius) }
        switch hit {
        case .segment(let index):
            switch tracker.menu.slices[index] {
            case .option(let option): title = option.title
            case .group(let name, _, let options): title = "\(name), group of \(options.count)"
            }
            (place, size) = (point(ring.midAngle(of: index), (ring.hubRadius + ring.outerRadius) / 2), ring.outerRadius - ring.hubRadius)
        case .outer(let index):
            let fan = tracker.fan
            if !files.isEmpty {
                title = files.indices.contains(index) ? "\(files[index].name), \(files[index].file.when())" : ""
                let row = fan == nil ? listFrame(index) : nil
                (place, size) = row.map { (CGPoint(x: $0.midX, y: $0.midY), $0.height) } ?? (point(fan?.midAngle(of: index) ?? 0, ((fan?.innerRadius ?? 0) + (fan?.outerRadius ?? 0)) / 2), 80)
                break
            }
            title = tracker.menu.options(inGroup: tracker.openGroup)[index].title
            (place, size) = (point(fan?.midAngle(of: index) ?? 0, ((fan?.innerRadius ?? 0) + (fan?.outerRadius ?? 0)) / 2), 80)
        case .hub, .outside: (title, place, size) = ("Cancel", point(0, 0), 2 * ring.hubRadius)
        }
        let key = "\(hit) \(title)", item = items[key] ?? WheelItem()
        items[key] = item
        item.setAccessibilityParent(self)
        item.setAccessibilityRole(.button)
        item.setAccessibilityLabel(title)
        item.setAccessibilityFrameInParentSpace(NSRect(x: place.x - size / 2, y: place.y - size / 2, width: size, height: size))
        item.onPress = { [weak self] in
            guard let self, self.isChoosing else { return }
            if hit == .hub { return self.onChoose(nil) }
            self.tracker.point(at: hit)
            self.press()
        }
        return item
    }

    /// A recent file that Shift opened the wheel for, and recent files are to be copied.
    var keepsOriginal: Bool { drag.isForWheel && drag.copies }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    /// Also called regularly while the pointer rests, which the wait before switching groups relies on.
    override func wantsPeriodicDraggingUpdates() -> Bool { true }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        // One of its own files on the way out: nothing happens here.
        guard !isFolding, !drag.isRunning else { return [] }
        follow(sender)
        guard tracker.option != nil else { return [] }
        // Only ever offer operations with which the other app leaves the original where it is (never .move or .delete).
        // Into a favourite folder or the bin, Whirlet moves it itself, so that nothing can be overwritten. Then no plus sign, which would promise a copy.
        let allowed = sender.draggingSourceOperationMask, isMove = tracker.option.map { $0.isBin || FavouriteFolders.folder($0) != nil && !FavouriteFolders.copies($0) && !keepsOriginal } ?? false
        return (isMove ? [.generic, .copy, .link] : [.copy, .generic, .link]).first { allowed.contains($0) } ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard !isFolding, !drag.isRunning else { return }  // Keep what it showed.
        tracker.leave()
        updateFaces()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    /// Uses what was highlighted last, so a drop always does what the wheel showed.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !isFolding, !drag.isRunning, let option = tracker.option else { return false }
        let urls = Self.files(on: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(option, urls)
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { if !drag.isRunning { onDragFinished?() } }

    /// Names of the dragged files. Reads the drag clipboard, never the files themselves.
    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { ($0 as NSURL).filePathURL ?? $0 }
    }
}

/// A choice on the wheel, for VoiceOver.
final class WheelItem: NSAccessibilityElement {
    var onPress = {}
    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

/// Draws the slices, labels and highlight on top of the glass.
final class WheelFace: NSView {
    var tracker = WheelTracker(WheelMenu([])) { didSet { if shownHit(tracker) != shownHit(oldValue) || tracker.openSlice != oldValue.openSlice || tracker.menu.slices != oldValue.menu.slices { needsDisplay = true } } }

    /// Drawing on glass costs the graphics chip something, so each sheet is drawn again only if what it shows has changed.
    private func shownHit(_ tracker: WheelTracker) -> WheelGeometry.Hit {
        switch (sheet, tracker.hit) {
        case (.groups, .outer), (.options, .segment), (.options, .hub): .outside
        default: tracker.hit
        }
    }

    /// The recent files in the outer ring.
    var files: [RecentShelf.Item] = [] { didSet { if files != oldValue { needsDisplay = true } } }
    /// The one that is being dragged out.
    var leaving: Int? { didSet { if leaving != oldValue { needsDisplay = true } } }

    /// Cancel lights up and everything else steps back, which shows even if the dragged file covers the centre.
    var isCancelling = false { didSet { if isCancelling != oldValue { needsDisplay = true } } }
    private var labels: NSColor { isCancelling ? .labelColor.withAlphaComponent(0.35) : .labelColor }

    /// Outlines a highlighted group, which with the keyboard is a step of its own.
    var showsFocus = false { didSet { if showsFocus != oldValue { needsDisplay = true } } }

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

    /// Which sheet of glass this is drawn on. A wheel with groups has two: the groups lie on top of the options.
    enum Sheet { case all, options, groups }
    var sheet = Sheet.all { didSet { if sheet != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        let ring = tracker.ring, slices = tracker.menu.slices, isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // A faint wash keeps labels readable over busy backgrounds; solid with Reduce Transparency.
        let wash: CGFloat = sheet == .options ? (isDark ? 0.16 : 0.14) : (isDark ? 0.26 : 0.40)
        Look.theme.glass.withAlphaComponent(isOpaqueWanted() ? 1 : wash).setFill()
        let edge = circle(bounds.width / 2)
        edge.fill()
        edge.addClip()  // While the wheel grows, the outer ring appears from the inside out.
        if sheet != .options { drawRing(ring, slices) }
        if sheet != .groups, let fan = tracker.fan { drawFan(fan) }
        if slices.isEmpty {
            drawLabel("Can't convert this", symbol: "nosign", at: CGPoint(x: center.x, y: center.y + (ring.hubRadius + ring.outerRadius) / 2 + 3),
                      symbolSize: 20, textSize: 13, color: .labelColor)
        }
        Self.drawEdge(of: bounds, isDark: isDark)
    }

    /// Solid colour means "a drop here does this". An open group is only shaded, as a drop on it does nothing.
    private func drawRing(_ ring: WheelGeometry, _ slices: [WheelMenu.Slice]) {
        if let open = tracker.openSlice, !isCancelling, tracker.option == nil || tracker.hit != .segment(open) {
            NSColor.labelColor.withAlphaComponent(isOpaqueWanted() ? 0.14 : 0.10).setFill()
            petal(ring.midAngle(of: open), ring.sweep, ring.hubRadius + 5, ring.outerRadius - 6).fill()
        }
        if case .segment(let index) = tracker.hit, tracker.option != nil {
            Look.accent.setFill()
            petal(ring.midAngle(of: index), ring.sweep, ring.hubRadius + 5, ring.outerRadius - 6).fill()
        }
        if showsFocus, case .segment(let index) = tracker.hit, tracker.option == nil {
            Look.accent.setStroke()
            let outline = petal(ring.midAngle(of: index), ring.sweep, ring.hubRadius + 6, ring.outerRadius - 7)
            outline.lineWidth = 2.5
            outline.stroke()
        }
        if Look.isContrastWanted, slices.count > 1 {
            NSColor.labelColor.withAlphaComponent(0.5).setStroke()
            for index in slices.indices { spoke(ring.midAngle(of: index) - ring.sweep / 2, ring.hubRadius, ring.outerRadius) }
        }
        (isCancelling ? NSColor.systemRed : .labelColor.withAlphaComponent(tracker.hit == .hub ? 0.18 : 0.07)).setFill()
        circle(ring.hubRadius + (isCancelling ? 4 : 0)).fill()
        let middle = (ring.hubRadius + ring.outerRadius) / 2 + (ring.segmentCount > 6 ? 14 : ring.segmentCount > 3 ? 3 : 0)  // Narrow slices have more room further out.
        for (index, slice) in slices.enumerated() {
            let title: String, symbol: String
            switch slice {
            case .option(let option): (title, symbol) = (option.title, option.symbol)
            case .group(let name, let picture, _): (title, symbol) = (name, picture)
            }
            let isChosen = tracker.option != nil && tracker.hit == .segment(index)
            drawLabel(title, symbol: symbol, at: point(ring.midAngle(of: index), middle), symbolSize: 19, textSize: 13,
                      in: Slice(middle: ring.midAngle(of: index), sweep: ring.sweep, inner: ring.hubRadius + 5, outer: ring.outerRadius - 6), color: isChosen ? Look.theme.letters : labels)
        }
        drawLabel("Cancel", symbol: "xmark", at: center, symbolSize: 12, textSize: 11, color: isCancelling ? .white : .labelColor)
    }

    private func drawFan(_ fan: WheelFan) {
        if case .outer(let index) = tracker.hit {
            Look.accent.setFill()
            petal(fan.midAngle(of: index), fan.sweep, fan.innerRadius + 6, fan.outerRadius - 6).fill()
        }
        if Look.isContrastWanted {
            NSColor.labelColor.withAlphaComponent(0.5).setStroke()
            for index in 0..<fan.count { spoke(fan.midAngle(of: index) + fan.sweep / 2, fan.innerRadius, fan.outerRadius) }
            spoke(fan.midAngle(of: fan.count - 1) - fan.sweep / 2, fan.innerRadius, fan.outerRadius)
        }
        let middle = (fan.innerRadius + fan.outerRadius) / 2
        for (index, item) in files.enumerated() where index < fan.count {
            let isChosen = tracker.hit == .outer(index), alpha: CGFloat = index == leaving ? 0.3 : 1, spot = point(fan.midAngle(of: index), middle)
            let color = isChosen ? Look.theme.letters : labels, width = min(room(fan.sweep, middle), 96), kind = item.file.url.pathExtension.uppercased()
            Look.drawPicture(item.picture, in: pictureBox(index, fan), alpha: alpha)
            Look.drawLine(kind.isEmpty ? item.name : (item.name as NSString).deletingPathExtension, size: 12, weight: .medium, color.withAlphaComponent(color.alphaComponent * alpha), in: NSRect(x: spot.x - width / 2, y: spot.y - 25, width: width, height: 16), .center)
            Look.drawLine(kind, size: 10, weight: .regular, color.withAlphaComponent(0.65 * alpha), in: NSRect(x: spot.x - width / 2, y: spot.y - 38, width: width, height: 13), .center)
        }
        for (index, option) in tracker.menu.options(inGroup: tracker.openGroup).enumerated() {
            drawLabel(option.title, symbol: option.symbol, at: point(fan.midAngle(of: index), middle), symbolSize: 20, textSize: 13,
                      in: Slice(middle: fan.midAngle(of: index), sweep: fan.sweep, inner: fan.innerRadius + 6, outer: fan.outerRadius - 6), color: tracker.hit == .outer(index) ? Look.theme.letters : labels)
        }
    }

    private func pictureBox(_ index: Int, _ fan: WheelFan) -> NSRect {
        let spot = point(fan.midAngle(of: index), (fan.innerRadius + fan.outerRadius) / 2), size = RecentShelf.pictureSize
        return NSRect(x: spot.x - size.width / 2, y: spot.y - 6, width: size.width, height: size.height)
    }

    func pictureFrame(_ index: Int) -> NSRect {
        guard let fan = tracker.fan, files.indices.contains(index) else { return .zero }
        return Look.fitted(files[index].picture, in: pictureBox(index, fan))
    }

    /// A thin line of light along the edge, strongest at the top, as on real glass.
    static func drawEdge(of bounds: NSRect, isDark: Bool) {
        let line = NSBezierPath(cgPath: NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).cgPath.copy(strokingWithWidth: 1, lineCap: .butt, lineJoin: .round, miterLimit: 1))
        if Look.isContrastWanted {
            NSColor.labelColor.setFill()
            return line.fill()
        }
        let colors = (isDark ? [0.55, 0.08, 0.22] : [0.95, 0.2, 0.5]).map { NSColor(white: 1, alpha: $0) }
        NSGradient(colors: colors, atLocations: [0, 0.55, 1], colorSpace: .sRGB)?.draw(in: line, angle: -65)
    }

    /// Width a label may take without touching its neighbours.
    private func room(_ sweep: CGFloat, _ radius: CGFloat) -> CGFloat { sweep >= .pi ? 200 : 2 * radius * sin(sweep / 2) - 4 }

    /// A slice with round corners, a little smaller than its place.
    private func petal(_ middle: CGFloat, _ sweep: CGFloat, _ inner: CGFloat, _ outer: CGFloat) -> NSBezierPath {
        guard sweep < 2 * .pi - 0.001 else {
            let path = circle(outer)
            path.append(circle(inner))
            path.windingRule = .evenOdd
            return path
        }
        // The shape without its corners, then thickened by their radius.
        let corner: CGFloat = 9, low = inner + corner, high = outer - corner, gap = corner + 0.5
        let near = min(asin(gap / low), sweep / 2 - 0.01), far = min(asin(gap / high), sweep / 2 - 0.01), core = CGMutablePath()
        core.addArc(center: center, radius: high, startAngle: middle - sweep / 2 + far, endAngle: middle + sweep / 2 - far, clockwise: false)
        core.addArc(center: center, radius: low, startAngle: middle + sweep / 2 - near, endAngle: middle - sweep / 2 + near, clockwise: true)
        core.closeSubpath()
        return NSBezierPath(cgPath: core.union(core.copy(strokingWithWidth: 2 * corner, lineCap: .round, lineJoin: .round, miterLimit: 1)))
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

    /// The coloured shape of a chosen slice, seen from the wheel's middle.
    struct Slice { var middle, sweep, inner, outer: CGFloat }
    /// Between the words and the edge of their slice.
    static let margin: CGFloat = 4

    /// The distance between a box and the nearest edge of its slice, negative if it stands out. The box is seen from the wheel's middle.
    static func gap(_ text: CGRect, in slice: Slice) -> CGFloat {
        let corners = [text.minX, text.maxX].flatMap { x in [text.minY, text.maxY].map { CGPoint(x: x, y: $0) } }
        let nearest = hypot(max(text.minX, 0, -text.maxX), max(text.minY, 0, -text.maxY))
        var gaps = [nearest - slice.inner] + corners.map { slice.outer - hypot($0.x, $0.y) }
        if slice.sweep < .pi {
            gaps += corners.map { corner in
                let turn = atan2(corner.y, corner.x) - slice.middle, aside = abs(atan2(sin(turn), cos(turn)))
                return hypot(corner.x, corner.y) * sin(max(-.pi / 2, slice.sweep / 2 - aside))
            }
        }
        return gaps.min() ?? 0
    }

    /// Where the words go, and how large they are. They stand below their icon, the two together around `point`, which is seen from the
    /// wheel's middle. Where they would touch the edge of their slice, both move a little, and only if that isn't enough the letters get smaller.
    static func place(at point: CGPoint, icon: CGSize, size wanted: CGFloat, in slice: Slice?, measure: (CGFloat) -> CGSize) -> (size: CGFloat, text: CGRect) {
        var size = wanted
        while true {
            let box = measure(size), text = CGRect(x: point.x - box.width / 2, y: point.y - (icon.height + 2 + box.height) / 2, width: box.width, height: box.height)
            guard let slice, gap(text, in: slice) < margin else { return (size, text) }
            let picture = CGRect(x: point.x - icon.width / 2, y: text.maxY + 2, width: icon.width, height: icon.height), room = min(gap(picture, in: slice), 0)
            var best = (place: text, gap: gap(text, in: slice), way: CGFloat(0))
            for x in stride(from: CGFloat(-10), through: 10, by: 1) {
                for y in stride(from: CGFloat(-10), through: 10, by: 1) where gap(picture.offsetBy(dx: x, dy: y), in: slice) >= room {
                    let place = text.offsetBy(dx: x, dy: y), gap = min(gap(place, in: slice), margin), way = hypot(x, y)
                    if gap > best.gap || gap == best.gap && way < best.way { best = (place, gap, way) }
                }
            }
            if best.gap >= margin || size <= 10 { return (size, best.place) }
            size = max(10, size - 0.5)
        }
    }

    private func drawLabel(_ text: String, symbol: String, at point: CGPoint, symbolSize: CGFloat, textSize: CGFloat, in slice: Slice? = nil, color: NSColor) {
        func styled(_ size: CGFloat) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color])
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .regular)
            .applying(.init(paletteColors: [color]))
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: text)?.withSymbolConfiguration(configuration)
        let iconSize = icon?.size ?? .zero
        let (size, box) = Self.place(at: CGPoint(x: point.x - center.x, y: point.y - center.y), icon: iconSize, size: textSize, in: slice) { styled($0).size() }
        styled(size).draw(at: CGPoint(x: center.x + box.minX, y: center.y + box.minY))
        icon?.draw(in: NSRect(x: center.x + box.midX - iconSize.width / 2, y: center.y + box.maxY + 2, width: iconSize.width, height: iconSize.height))
    }
}
