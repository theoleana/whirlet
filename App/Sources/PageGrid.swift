import AppKit
import ConverterCore

/// The scrolling grid of pages. It only shows; every change goes through the window's list.
final class PageGrid: NSCollectionView {
    weak var owner: PagesWindow?
    fileprivate var pages: [PageChoice] = []
    private let source = PageSource()
    /// Where a Shift-click starts from.
    fileprivate var anchor = 0
    fileprivate static let dragType = NSPasteboard.PasteboardType("local.personal.file-converter.pages")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 132, height: 178)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        collectionViewLayout = layout
        isSelectable = true
        allowsMultipleSelection = true
        backgroundColors = [.underPageBackgroundColor]
        register(PageItem.self, forItemWithIdentifier: PageItem.id)
        registerForDraggedTypes([Self.dragType])
        setDraggingSourceOperationMask(.move, forLocal: true)
        setDraggingSourceOperationMask([], forLocal: false)
        dataSource = source
        delegate = source
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ pages: [PageChoice], selected: [Int]) {
        self.pages = pages
        reloadData()
        let paths = Set(selected.map { IndexPath(item: $0, section: 0) })
        selectionIndexPaths = paths
        anchor = selected.first ?? 0
        guard let first = selected.first else { return }
        layoutSubtreeIfNeeded()
        // Only scroll if none of them can be seen.
        if !selected.contains(where: { frameForItem(at: $0).intersects(visibleRect) }) {
            scrollToItems(at: [IndexPath(item: first, section: 0)], scrollPosition: .centeredVertically)
        }
    }

    func show(_ picture: NSImage, of page: Int) {
        guard let place = pages.firstIndex(where: { $0.index == page }) else { return }
        (item(at: IndexPath(item: place, section: 0)) as? PageItem)?.page.picture = picture
    }

    /// VoiceOver's actions on one page: on the selection if the page is part of it, else on that page.
    fileprivate func act(_ command: PagesWindow.Command, on place: Int) {
        if !selectionIndexPaths.contains(IndexPath(item: place, section: 0)) { select([place]) }
        owner?.perform(command)
    }

    // MARK: Selecting

    func select(_ places: Set<Int>) {
        selectionIndexPaths = Set(places.map { IndexPath(item: $0, section: 0) })
        report()
    }

    fileprivate func report() { owner?.selected(places: Set(selectionIndexPaths.map(\.item))) }

    override func selectAll(_ sender: Any?) { select(Set(pages.indices)) }

    /// Everything from the last clicked page to this one, as in Finder's lists.
    func extendSelection(to place: Int) {
        let from = min(anchor, pages.count - 1)
        select(Set(min(from, place)...max(from, place)))
    }

    /// The window floats above others, so a click on a page counts even while another app is active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let place = indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item
        if event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.command), let place { return extendSelection(to: place) }
        super.mouseDown(with: event)
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.specialKey, flags) {
        case (.delete, []), (.deleteForward, []), (.backspace, []): owner?.perform(.delete)
        case (.leftArrow, .option): owner?.perform(.earlier)
        case (.rightArrow, .option): owner?.perform(.later)
        case (.upArrow, .option): owner?.moveSelection(by: -perRow)
        case (.downArrow, .option): owner?.moveSelection(by: perRow)
        case (.leftArrow, []), (.rightArrow, []), (.upArrow, []), (.downArrow, []):
            if selectionIndexPaths.isEmpty, !pages.isEmpty { select([0]) } else { super.keyDown(with: event) }
        default: super.keyDown(with: event)
        }
    }

    private var perRow: Int {
        guard pages.count > 1 else { return 1 }
        let top = frameForItem(at: 0).minY
        return max(pages.indices.prefix { $0 < 60 && abs(frameForItem(at: $0).minY - top) < 1 }.count, 1)
    }
}

/// What the grid shows and allows. Apart from the grid, because NSCollectionView passes some of these calls on to its delegate:
/// as its own delegate it would call itself forever.
private final class PageSource: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    func collectionView(_ grid: NSCollectionView, numberOfItemsInSection section: Int) -> Int { (grid as? PageGrid)?.pages.count ?? 0 }

    func collectionView(_ grid: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard let grid = grid as? PageGrid else { return NSCollectionViewItem() }
        let item = grid.makeItem(withIdentifier: PageItem.id, for: indexPath)
        if let item = item as? PageItem { item.show(grid.pages[indexPath.item], at: indexPath.item, of: grid.pages.count, picture: grid.owner?.thumbnails.picture(of: grid.pages[indexPath.item].index)) { [weak grid] in grid?.act($0, on: indexPath.item) } }
        return item
    }

    func collectionView(_ grid: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        guard let grid = grid as? PageGrid else { return }
        guard let choice = (item as? PageItem)?.choice, !grid.indexPathsForVisibleItems().contains(where: { grid.pages.indices.contains($0.item) && grid.pages[$0.item].index == choice.index }) else { return }
        grid.owner?.thumbnails.forget(choice.index)
    }

    func collectionView(_ grid: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let grid = grid as? PageGrid else { return }
        if grid.selectionIndexPaths.count == 1 { grid.anchor = grid.selectionIndexPaths.first?.item ?? 0 }
        grid.report()
    }

    func collectionView(_ grid: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        guard let grid = grid as? PageGrid else { return }
        grid.report()
    }

    func collectionView(_ grid: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(indexPath.item), forType: PageGrid.dragType)
        return item
    }

    func collectionView(_ grid: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        session.animatesToStartingPositionsOnCancelOrFail = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func collectionView(_ grid: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo, proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        // Only from this very window: another one may show another PDF.
        guard draggingInfo.draggingSource as? PageGrid === grid else { return [] }
        dropOperation.pointee = .before
        return .move
    }

    func collectionView(_ grid: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo, indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        guard let grid = grid as? PageGrid else { return false }
        let places = (draggingInfo.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: PageGrid.dragType).flatMap(Int.init) }
        grid.owner?.move(places: places, to: indexPath.item)
        return !places.isEmpty
    }
}

final class PageItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("page")
    private(set) var choice: PageChoice?
    var page: PageView { view as! PageView }

    override func loadView() { view = PageView() }

    func show(_ choice: PageChoice, at place: Int, of count: Int, picture: NSImage?, act: @escaping (PagesWindow.Command) -> Void) {
        self.choice = choice
        page.picture = picture
        page.turn = choice.turn
        page.number = "\(place + 1)"
        page.before = choice.index == place ? nil : "was \(choice.index + 1)"
        let turned = [90: ", turned right", 180: ", upside down", 270: ", turned left"][choice.turn] ?? ""
        page.setAccessibilityLabel("Page \(place + 1) of \(count)" + (choice.index == place ? "" : ", was page \(choice.index + 1)") + turned)
        page.setAccessibilityCustomActions([PagesWindow.Command.earlier, .later, .left, .right, .delete].map { command in
            NSAccessibilityCustomAction(name: command.rawValue) { act(command); return true }
        })
    }

    override var isSelected: Bool { didSet { page.isPicked = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { page.isPicked = highlightState == .forSelection || (isSelected && highlightState != .forDeselection) } }
}

/// One page with its number under it.
final class PageView: NSView {
    var picture: NSImage? { didSet { needsDisplay = true } }
    var turn = 0 { didSet { needsDisplay = true } }
    var number = "" { didSet { needsDisplay = true } }
    /// Its place in the original, if that is another one.
    var before: String? { didSet { needsDisplay = true } }
    var isPicked = false {
        didSet {
            needsDisplay = true
            setAccessibilitySelected(isPicked)
        }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 132, height: 178))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let area = NSRect(x: 6, y: 30, width: bounds.width - 12, height: bounds.height - 36)
        if isPicked {
            NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8).fill()
        }
        // Until the picture is there, an empty sheet of paper.
        let sideways = turn % 180 != 0
        let natural = picture?.size ?? NSSize(width: 100, height: 141)
        let turned = sideways ? NSSize(width: natural.height, height: natural.width) : natural
        let scale = min((area.width - 8) / turned.width, (area.height - 8) / turned.height)
        let sheet = NSRect(x: area.midX - turned.width * scale / 2, y: area.midY - turned.height * scale / 2, width: turned.width * scale, height: turned.height * scale)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setFill()
        sheet.fill()
        NSGraphicsContext.restoreGraphicsState()
        if let picture {
            NSGraphicsContext.saveGraphicsState()
            let move = NSAffineTransform()
            move.translateX(by: sheet.midX, yBy: sheet.midY)
            move.rotate(byDegrees: CGFloat(-turn))
            move.concat()
            let size = NSSize(width: natural.width * scale, height: natural.height * scale)
            picture.draw(in: NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            NSGraphicsContext.restoreGraphicsState()
        }
        (isPicked ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        let frame = NSBezierPath(rect: sheet)
        frame.lineWidth = isPicked ? 2 : 1
        frame.stroke()

        let words = NSMutableAttributedString(string: number, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor])
        if let before { words.append(NSAttributedString(string: "  \(before)", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])) }
        let size = words.size()
        words.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: 9))
    }
}
