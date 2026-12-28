import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import FileConverter

/// The windows are never put in front, and the clicks and keys go straight to them.
final class PagesWindowTests: ConverterTestCase {
    private var answers: [[PageChoice]?] = []

    /// Numbered pages, some with a picture-like pattern. `sizes` are used in turn.
    static func pdf(pages: Int, sizes: [CGSize] = [CGSize(width: 420, height: 594)]) -> Data {
        let data = NSMutableData()
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: nil, nil)!
        for page in 0..<pages {
            let size = sizes[page % sizes.count]
            var box = CGRect(origin: .zero, size: size)
            context.beginPage(mediaBox: &box)
            context.setFillColor(NSColor(hue: CGFloat(page % 12) / 12, saturation: 0.5, brightness: 0.9, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: size.height * 0.85, width: size.width, height: size.height * 0.15))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(page + 1)", attributes: [.font: NSFont.boldSystemFont(ofSize: min(size.width, size.height) * 0.4)]))
            context.textPosition = CGPoint(x: size.width * 0.2, y: size.height * 0.35)
            CTLineDraw(line, context)
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    private func window(_ file: URL) -> PagesWindow {
        _ = NSApplication.shared
        answers = []
        let request = InputRequest.pages(of: file, title: "Edit pages")
        return PagesWindow(request, request.pages!) { [weak self] _, answer in
            if case .pages(let pages) = answer { self?.answers.append(pages) } else { self?.answers.append(nil) }
        }
    }

    private func opened(_ count: Int, sizes: [CGSize] = [CGSize(width: 420, height: 594)]) throws -> PagesWindow {
        let window = window(try save(Self.pdf(pages: count, sizes: sizes), "pages.pdf"))
        wait { window.list.pages.count == count }
        window.window.layoutIfNeeded()
        return window
    }

    private func wait(_ seconds: TimeInterval = 20, line: UInt = #line, until done: () -> Bool) {
        let limit = Date().addingTimeInterval(seconds)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), line: line)
    }

    private func order(_ window: PagesWindow) -> [Int] { window.list.pages.map(\.index) }

    private func visible(_ window: PagesWindow) -> [PageItem] { window.grid.visibleItems().compactMap { $0 as? PageItem } }

    private func allDrawn(_ window: PagesWindow) -> Bool {
        let items = visible(window)
        return !items.isEmpty && items.allSatisfy { $0.page.picture != nil }
    }

    private func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: PagesWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.window.windowNumber, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    private func click(_ place: Int, _ flags: NSEvent.ModifierFlags = [], in window: PagesWindow) {
        let frame = window.grid.frameForItem(at: place), point = window.grid.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        window.window.sendEvent(event(.leftMouseDown))
        window.window.sendEvent(event(.leftMouseUp))
    }

    func testAnswer() throws {
        let one = try opened(5)
        XCTAssertFalse(one.action.isEnabled, "nothing changed yet")
        XCTAssertFalse(one.buttons[.left]!.isEnabled)
        one.grid.select([0])
        one.buttons[.right]!.performClick(nil)
        XCTAssertTrue(one.action.isEnabled)
        one.buttons[.undo]!.performClick(nil)
        XCTAssertFalse(one.action.isEnabled)
        one.buttons[.redo]!.performClick(nil)
        one.grid.select([1, 3])
        one.buttons[.delete]!.performClick(nil)
        one.move(places: [2], to: 0)
        XCTAssertEqual(one.status.stringValue, "3 pages, 1 selected")
        one.action.performClick(nil)
        XCTAssertEqual(answers, [[PageChoice(index: 4), PageChoice(index: 0, turn: 90), PageChoice(index: 2)]])
        one.window.close()
        XCTAssertEqual(answers.count, 1, "only one answer")
    }

    func testDeletingEverythingAndKeepingOnlyTheSelected() throws {
        let one = try opened(4)
        one.grid.selectAll(nil)
        XCTAssertEqual(one.list.places, [0, 1, 2, 3])
        XCTAssertFalse(one.buttons[.keep]!.isEnabled)
        one.perform(.delete)
        XCTAssertFalse(one.action.isEnabled)
        XCTAssertEqual(one.status.stringValue, "No pages left. Undo, or cancel.")
        one.perform(.undo)
        one.grid.select([2])
        one.perform(.keep)
        XCTAssertEqual(order(one), [2])
        XCTAssertTrue(one.action.isEnabled)
        one.window.close()
        XCTAssertEqual(answers, [nil], "closing cancels")
    }

    func testClicksAndKeys() throws {
        let one = try opened(12)
        // Clicks need a window on the screen; this one can't be seen, and doesn't come in front of the user's own.
        one.window.alphaValue = 0
        one.window.ignoresMouseEvents = true
        one.window.orderFrontRegardless()
        click(1, in: one)
        XCTAssertEqual(one.list.places, [1])
        click(4, .shift, in: one)
        XCTAssertEqual(one.list.places, [1, 2, 3, 4])
        click(2, .command, in: one)
        XCTAssertEqual(one.list.places, [1, 3, 4])
        click(6, in: one)
        XCTAssertEqual(one.list.places, [6])
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        one.grid.keyDown(with: key(left, 123, [.option, .function, .numericPad], in: one))
        XCTAssertEqual(Array(order(one).prefix(7)), [0, 1, 2, 3, 4, 6, 5])
        one.grid.keyDown(with: key(down, 125, [.option, .function, .numericPad], in: one))
        XCTAssertEqual(order(one).firstIndex(of: 6), 9, "one row of four pages down")
        one.grid.keyDown(with: key("\u{7f}", 51, in: one))
        XCTAssertFalse(order(one).contains(6))
        XCTAssertTrue(one.window.performKeyEquivalent(with: key("z", 6, .command, in: one)))
        XCTAssertTrue(order(one).contains(6))
        XCTAssertTrue(one.window.performKeyEquivalent(with: key("z", 6, [.command, .shift], in: one)))
        XCTAssertFalse(order(one).contains(6))
        XCTAssertTrue(one.window.performKeyEquivalent(with: key("a", 0, .command, in: one)))
        XCTAssertEqual(one.list.places.count, 11)
        XCTAssertTrue(one.window.performKeyEquivalent(with: key("\u{1b}", 53, in: one)))
        XCTAssertEqual(answers, [nil], "Escape cancels")
    }

    func testDragging() throws {
        let one = try opened(8), other = NSPasteboard(name: .init("FileConverterTests.\(UUID().uuidString)"))
        defer { other.releaseGlobally() }
        let delegate = try XCTUnwrap(one.grid.delegate)
        let paths = [6, 2].map { IndexPath(item: $0, section: 0) }
        other.clearContents()
        other.writeObjects(paths.compactMap { delegate.collectionView?(one.grid, pasteboardWriterForItemAt: $0) ?? nil })
        let drag = Drag(source: one.grid, pasteboard: other), foreign = Drag(source: nil, pasteboard: other)
        var target = NSIndexPath(forItem: 1, inSection: 0), operation = NSCollectionView.DropOperation.on
        XCTAssertEqual(delegate.collectionView?(one.grid, validateDrop: foreign, proposedIndexPath: &target, dropOperation: &operation), [])
        XCTAssertEqual(delegate.collectionView?(one.grid, validateDrop: drag, proposedIndexPath: &target, dropOperation: &operation), .move)
        XCTAssertEqual(operation, .before)
        XCTAssertEqual(delegate.collectionView?(one.grid, acceptDrop: drag, indexPath: IndexPath(item: 1, section: 0), dropOperation: .before), true)
        XCTAssertEqual(order(one), [0, 2, 6, 1, 3, 4, 5, 7])
        XCTAssertEqual(one.list.places, [1, 2])
        one.window.close()
    }

    func testVoiceOver() throws {
        let one = try opened(3)
        one.grid.select([2])
        one.perform(.right)
        one.perform(.earlier)
        one.window.layoutIfNeeded()
        let item = try XCTUnwrap(one.grid.item(at: 1) as? PageItem)
        XCTAssertEqual(item.page.accessibilityLabel(), "Page 2 of 3, was page 3, turned right")
        XCTAssertTrue(item.page.isAccessibilitySelected())
        let actions = try XCTUnwrap((one.grid.item(at: 0) as? PageItem)?.page.accessibilityCustomActions())
        XCTAssertEqual(actions.map(\.name), ["Move Earlier", "Move Later", "Rotate Left", "Rotate Right", "Delete"])
        XCTAssertEqual(actions.last?.handler?(), true)
        XCTAssertEqual(order(one), [2, 1], "the action is for its own page, not for the selected one")
        one.window.close()
    }

    func testFileThatGoesOrChanges() throws {
        let one = try opened(3), file = folder.appendingPathComponent("pages.pdf")
        one.grid.select([0])
        one.perform(.delete)
        try FileManager.default.removeItem(at: file)
        one.action.performClick(nil)
        XCTAssertEqual(one.problem.stringValue, "The PDF isn't there any more.")
        XCTAssertFalse(one.action.isEnabled)
        XCTAssertTrue(answers.isEmpty)
        one.window.close()
        XCTAssertEqual(answers, [nil])

        let two = try opened(3)
        two.grid.select([0])
        two.perform(.delete)
        try Self.pdf(pages: 2).write(to: file)
        two.action.performClick(nil)
        XCTAssertEqual(two.problem.stringValue, "The PDF was changed meanwhile. Cancel, and drop it again.")
        two.window.close()

        let gone = window(folder.appendingPathComponent("never.pdf"))
        wait { !gone.problem.stringValue.isEmpty }
        XCTAssertFalse(gone.action.isEnabled)
        gone.window.close()
    }

    func testManyPages() throws {
        let one = try opened(500)
        wait { allDrawn(one) }
        XCTAssertLessThan(one.thumbnails.drawnPages, 80, "only what can be seen")
        let start = Self.memory()
        for place in stride(from: 0, to: 500, by: 12) {
            one.grid.scrollToItems(at: [IndexPath(item: place, section: 0)], scrollPosition: .top)
            one.window.layoutIfNeeded()
            wait { allDrawn(one) }
        }
        XCTAssertGreaterThan(one.thumbnails.drawnPages, 300)
        XCTAssertLessThan(Self.memory() - start, 150_000_000)
        // Flying past pages must not leave a queue of them to be drawn.
        for place in stride(from: 499, through: 0, by: -7) {
            one.grid.scrollToItems(at: [IndexPath(item: place, section: 0)], scrollPosition: .top)
            one.window.layoutIfNeeded()
        }
        wait { allDrawn(one) }
        // Changing the list while pictures are still being drawn.
        one.grid.selectAll(nil)
        one.grid.scrollToItems(at: [IndexPath(item: 250, section: 0)], scrollPosition: .top)
        for _ in 0..<4 { one.perform(.right) }
        one.move(places: Array(240..<260), to: 0)
        one.perform(.delete)
        one.perform(.undo)
        one.window.layoutIfNeeded()
        wait { allDrawn(one) }
        one.window.close()
    }

    func testVeryLargeAndVeryThinPages() throws {
        let one = try opened(6, sizes: [CGSize(width: 14_400, height: 14_400), CGSize(width: 14_400, height: 20), CGSize(width: 20, height: 14_400)])
        wait { allDrawn(one) }
        for item in visible(one) {
            let size = try XCTUnwrap(item.page.picture?.size)
            XCTAssertLessThanOrEqual(max(size.width, size.height), 144)
            XCTAssertGreaterThan(min(size.width, size.height), 0)
            item.page.display()
        }
        one.window.close()
    }

    func testEverythingStopsWithTheWindow() throws {
        weak var gone: PagesWindow?
        weak var thumbnails: PageThumbnails?
        try autoreleasepool {
            let one = try opened(300)
            (gone, thumbnails) = (one, one.thumbnails)
            one.window.close()
            let drawn = one.thumbnails.drawnPages
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            XCTAssertEqual(one.thumbnails.drawnPages, drawn)
        }
        wait(5) { gone == nil && thumbnails == nil }
    }

    private static func memory() -> Int {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Int(info.phys_footprint)
    }
}

private final class Drag: NSObject, NSDraggingInfo {
    let draggingSource: Any?, draggingPasteboard: NSPasteboard
    init(source: Any?, pasteboard: NSPasteboard) { (draggingSource, draggingPasteboard) = (source, pasteboard) }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
