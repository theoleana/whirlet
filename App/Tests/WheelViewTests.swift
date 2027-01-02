import AppKit
import XCTest
@testable import ConverterCore
@testable import FileConverter

/// Feeds the real wheel view simulated drags (the physical Finder gesture itself is not covered here).
final class WheelViewTests: XCTestCase {
    private var panel: WheelPanel!
    private var pasteboard: NSPasteboard!

    override func setUp() {
        _ = NSApplication.shared
        panel = WheelPanel(segments: [.pdf])
        // Not withUniqueName(): its names can clash between test processes that start at the same moment.
        pasteboard = NSPasteboard(name: .init("file-converter-test-\(UUID().uuidString)"))
    }

    override func tearDown() { pasteboard.releaseGlobally() }

    private func fill(_ files: [URL]) throws { XCTAssertTrue(pasteboard.writeObjects(files as [NSURL])) }

    private let onSegment = NSPoint(x: 150, y: 230), onHub = NSPoint(x: 150, y: 150), inCorner = NSPoint(x: 3, y: 3)

    func testNamesKeepClearOfTheEdges() {
        func measure(_ text: String) -> (CGFloat) -> CGSize { { (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: $0, weight: .medium)]) } }
        for count in 5...8 {
            for index in 0..<count {
                let turn = 2 * CGFloat.pi / CGFloat(count), slice = WheelFace.Slice(middle: .pi / 2 - turn * CGFloat(index), sweep: turn, inner: 124, outer: 196)
                let point = CGPoint(x: cos(slice.middle) * 160, y: sin(slice.middle) * 160)
                let (size, box) = WheelFace.place(at: point, icon: CGSize(width: 24, height: 20), size: 13, in: slice, measure: measure("PowerPoint"))
                XCTAssertGreaterThanOrEqual(WheelFace.gap(box, in: slice), WheelFace.margin, "slice \(index) of \(count)")
                XCTAssertGreaterThanOrEqual(size, 10)
                XCTAssertEqual(WheelFace.place(at: point, icon: CGSize(width: 24, height: 20), size: 13, in: slice, measure: measure("PDF")).size, 13, "short names stay large")
            }
        }
        // Straight up, right at the edges: 2 from the round one, and a corner outside.
        let slice = WheelFace.Slice(middle: .pi / 2, sweep: .pi / 2, inner: 40, outer: 100)
        XCTAssertEqual(WheelFace.gap(CGRect(x: 0, y: 60, width: 0, height: 38), in: slice), 2, accuracy: 0.001)
        XCTAssertLessThan(WheelFace.gap(CGRect(x: -60, y: 50, width: 120, height: 10), in: slice), 0)
    }

    func testDropOnSegmentHandsOverEveryFile() throws {
        let files = ["/tmp/one photo.jpg", "/tmp/two.png"].map { URL(fileURLWithPath: $0) }
        try fill(files)
        var received: [URL] = [], title = ""
        panel.wheel.onDrop = { title = $0.title; received = $1 }
        let drag = FakeDrag(pasteboard, panel, onSegment)

        XCTAssertEqual(panel.wheel.draggingEntered(drag), .copy)
        XCTAssertEqual(panel.wheel.highlighted, .segment(0))
        XCTAssertTrue(panel.wheel.performDragOperation(drag))
        XCTAssertEqual(title, "PDF")
        XCTAssertEqual(received.map(\.path), files.map(\.path))
    }

    func testHubAndCornersRefuseTheDrop() throws {
        try fill([URL(fileURLWithPath: "/tmp/a.jpg")])
        panel.wheel.onDrop = { _, _ in XCTFail("must not convert") }
        for point in [onHub, inCorner] {
            let drag = FakeDrag(pasteboard, panel, point)
            XCTAssertEqual(panel.wheel.draggingUpdated(drag), [])
            XCTAssertFalse(panel.wheel.performDragOperation(drag))
        }
    }

    func testNeverOffersToMoveTheOriginal() {
        let drag = FakeDrag(pasteboard, panel, onSegment)
        drag.draggingSourceOperationMask = [.move, .delete]
        XCTAssertEqual(panel.wheel.draggingUpdated(drag), [])
    }

    /// Whirlet moves it itself, so the other app must not.
    func testAFavouriteFolderShowsNoPlusSign() throws {
        try fill([URL(fileURLWithPath: "/tmp/a.pdf")])
        panel.offer(FavouriteFolders.options([URL(fileURLWithPath: "/a/Invoices", isDirectory: true)]))
        let drag = FakeDrag(pasteboard, panel, onSegment)
        XCTAssertEqual(panel.wheel.draggingUpdated(drag), .generic)
        drag.draggingSourceOperationMask = [.move, .delete]
        XCTAssertEqual(panel.wheel.draggingUpdated(drag), [])
        panel.offer(FavouriteFolders.options([URL(fileURLWithPath: "/a/Invoices", isDirectory: true)], copying: ["/a/Invoices"]))
        XCTAssertEqual(panel.wheel.draggingUpdated(FakeDrag(pasteboard, panel, onSegment)), .copy, "this one gets a copy")
        panel.offer([BinPlace.slice.option!])
        XCTAssertEqual(panel.wheel.draggingUpdated(FakeDrag(pasteboard, panel, onSegment)), .generic)
    }

    // MARK: The bin beside the wheel

    func testBinTakesOnlyWhatItShowed() throws {
        let files = [URL(fileURLWithPath: "/tmp/a.pdf")]
        try fill(files)
        let window = BinPanel(), bin = window.bin, middle = NSPoint(x: bin.bounds.midX, y: bin.bounds.midY)
        var now = 10.0, received: [URL] = []
        bin.clock = { now }
        bin.onDrop = { received = $0 }
        bin.begin()
        let drag = FakeDrag(pasteboard, window, middle)
        XCTAssertEqual(bin.draggingEntered(drag), [], "it has only just appeared")
        XCTAssertFalse(bin.performDragOperation(drag))
        now += BinView.pause + 0.01
        XCTAssertEqual(bin.draggingUpdated(FakeDrag(pasteboard, window, NSPoint(x: 3, y: 3))), [], "beside it")
        XCTAssertFalse(bin.performDragOperation(drag))
        XCTAssertEqual(bin.draggingUpdated(drag), .generic, "no plus sign")
        XCTAssertTrue(bin.performDragOperation(drag))
        XCTAssertEqual(received, files)
        drag.draggingSourceOperationMask = [.move, .delete]
        XCTAssertEqual(bin.draggingUpdated(drag), [])
    }

    /// Beyond the edge of the screen, so nothing is seen.
    func testBinAppearsOffTheWheelAndGoesWithIt() {
        panel.wheel.reducesMotion = { true }
        panel.bin.bin.reducesMotion = { true }
        panel.offer([.pdf, .share])
        panel.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let middle = NSPoint(x: panel.frame.midX, y: panel.frame.midY), off = NSPoint(x: middle.x + 145, y: middle.y)
        panel.follow(middle)
        panel.follow(off)
        XCTAssertFalse(panel.bin.isVisible, "not offered")
        panel.offerBin()
        panel.follow(middle)
        XCTAssertFalse(panel.bin.isVisible)
        panel.follow(off)
        XCTAssertTrue(panel.bin.isVisible)
        XCTAssertTrue(panel.takesDrop(at: NSPoint(x: panel.bin.frame.midX, y: panel.bin.frame.midY)))
        panel.follow(middle)
        XCTAssertFalse(panel.bin.isVisible, "back on the wheel")
        panel.follow(off)
        panel.fadeOut()
        XCTAssertFalse(panel.bin.isVisible)
        panel.follow(off)
        XCTAssertFalse(panel.bin.isVisible, "Escape closed it")
    }

    /// Finder puts the same kind of file link on the drag clipboard whatever the type, also for types macOS doesn't know.
    func testMediaFilesReachTheWheelByTheirExtension() throws {
        struct Media: FileConverter {
            let info = ConverterInfo(id: "media", option: .compress, accepts: ["mkv", "webm", "flac", "ogg", "opus", "mov", "mp3"], produces: ["mp4"])
            func convert(_ file: URL, job: Job) throws -> Output { throw ConversionError.unsupported }
        }
        let files = ["a.MKV", "b.webm", "c.flac", "d.ogg", "e.opus", "f.mov", "g.mp3"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        try fill(files)
        XCTAssertTrue(pasteboard.types?.contains(.fileURL) ?? false, "what DragWatcher looks for")
        XCTAssertEqual(Catalog([Media()]).options(for: WheelView.files(on: pasteboard)), [.compress])
        panel.offer([.compress])
        XCTAssertEqual(panel.wheel.draggingEntered(FakeDrag(pasteboard, panel, onSegment)), .copy)
    }

    // MARK: Two levels

    private func many(_ count: Int) -> [WheelOption] {
        let groups: [WheelGroup] = [.convert, .pages, .tools]
        return (0..<count).map { WheelOption(id: "o\($0)", title: "Option \($0)", symbol: "doc", order: $0, group: groups[$0 % 3]) }
    }

    private func drag(_ degrees: Double, _ distance: Double) -> FakeDrag {
        let a = degrees * .pi / 180, size = panel.wheel.wantedSize
        return FakeDrag(pasteboard, panel, NSPoint(x: size.width / 2 + sin(a) * distance, y: size.height / 2 + cos(a) * distance))
    }

    func testGroupsOpenAndOnlyTheirOptionsTakeADrop() throws {
        try fill([URL(fileURLWithPath: "/tmp/a.pdf")])
        var now = 0.0, dropped: [String] = []
        panel.wheel.clock = { now }
        panel.wheel.onDrop = { option, _ in dropped.append(option.id) }
        panel.offer(many(12))
        XCTAssertEqual(panel.wheel.draggingEntered(drag(0, 70)), [], "a group must refuse the drop")
        XCTAssertFalse(panel.wheel.performDragOperation(drag(0, 70)))
        XCTAssertTrue(dropped.isEmpty)
        XCTAssertEqual(panel.wheel.draggingUpdated(drag(-20, 150)), .copy)
        XCTAssertTrue(panel.wheel.performDragOperation(drag(-20, 150)))
        XCTAssertEqual(dropped, ["o3"])
        XCTAssertEqual(panel.wheel.draggingUpdated(drag(0, 10)), [], "the centre cancels")
        XCTAssertFalse(panel.wheel.performDragOperation(drag(0, 10)))
        now = 5
        panel.wheel.draggingExited(nil)
        XCTAssertFalse(panel.wheel.performDragOperation(drag(-20, 150)), "nothing is highlighted after leaving")
    }

    func testWindowSizeAndScreenEdges() {
        let area = NSScreen.main?.visibleFrame ?? .zero
        for (count, side) in [(1, 300), (6, 300), (7, 352), (8, 352), (9, 420), (12, 420), (16, 420), (2, 300)] {
            panel.offer(many(count))
            XCTAssertEqual(panel.frame.size, NSSize(width: side, height: side), "\(count) options")
            let glass = panel.wheel.subviews[0].frame
            XCTAssertEqual(glass.midX, CGFloat(side) / 2)
            for corner in [NSPoint(x: area.minX, y: area.minY), NSPoint(x: area.maxX, y: area.maxY), NSPoint(x: area.minX, y: area.maxY)] {
                let frame = WheelGeometry.frame(size: panel.frame.size, near: corner, inside: area)
                XCTAssertTrue(area.contains(frame), "\(count) options at \(corner)")
            }
        }
    }

    func testGrowsOnceAndAtOnceWithReduceMotion() {
        panel.offer(many(12))
        let glass = panel.wheel.subviews[0]
        XCTAssertEqual(glass.frame.width, 208)
        panel.wheel.reducesMotion = { true }
        _ = panel.wheel.draggingUpdated(drag(0, 70))
        XCTAssertEqual(glass.frame.width, 380)
        panel.offer(many(12))
        XCTAssertEqual(glass.frame.width, 208, "the next drag starts small again")
        panel.wheel.reducesMotion = { false }
        _ = panel.wheel.draggingUpdated(drag(0, 70))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(glass.frame.width, 380)
        XCTAssertEqual(panel.wheel.faceForTesting.bounds.width, 380, "the drawing must follow the glass")
    }

    func testCancelLightsUpOnlyAfterLeavingIt() {
        panel.offer(many(12))
        _ = panel.wheel.draggingUpdated(drag(0, 5))
        XCTAssertFalse(panel.wheel.isCancelling, "the wheel opens under the pointer")
        _ = panel.wheel.draggingUpdated(drag(0, 70))
        XCTAssertFalse(panel.wheel.isCancelling)
        _ = panel.wheel.draggingUpdated(drag(0, 5))
        XCTAssertTrue(panel.wheel.isCancelling)
        XCTAssertTrue(panel.wheel.faceForTesting.isCancelling)
        panel.offer(many(12))
        XCTAssertFalse(panel.wheel.isCancelling, "the next drag starts afresh")
    }

    func testClosing() {
        panel.wheel.reducesMotion = { false }
        panel.offer(many(12))
        panel.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        panel.orderFrontRegardless()
        panel.fadeOut()
        XCTAssertTrue(panel.isClosing)
        XCTAssertEqual(panel.wheel.draggingUpdated(drag(-20, 150)), [], "no drop while it closes")
        XCTAssertFalse(panel.wheel.performDragOperation(drag(-20, 150)))
        panel.fadeOut()
        panel.offer(many(12))  // Another drag begins before it is gone.
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.wheel.isFolding)
        XCTAssertEqual(panel.alphaValue, 1)
        XCTAssertEqual(panel.wheel.subviews[1].frame.width, 208)
        panel.fadeOut(cancelled: true)
        XCTAssertTrue(panel.wheel.isCancelling, "red also if the pointer never left it")
        panel.wheel.draggingExited(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.wheel.isCancelling, "and it stays red")
        XCTAssertLessThan(panel.wheel.subviews[1].frame.width, 208)
        XCTAssertEqual(panel.alphaValue, 1, "it must be seen shrinking")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.isClosing)
        panel.wheel.reducesMotion = { true }
        panel.offer(many(12))
        panel.orderFrontRegardless()
        panel.fadeOut()
        XCTAssertFalse(panel.isVisible, "at once")
    }

    func testPanelNeverTakesFocus() {
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertTrue(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
    }

    func testUsesLiquidGlassWhereTheSystemHasIt() {
        if #available(macOS 26, *) {
            XCTAssertTrue(GlassBackground.isLiquidGlassAvailable)
            XCTAssertEqual(String(describing: type(of: panel.wheel.subviews[0])), "NSGlassEffectView")
        } else {
            XCTAssertTrue(panel.wheel.subviews[0] is NSVisualEffectView)
        }
    }
}

private final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    var draggingSourceOperationMask: NSDragOperation = [.copy, .move, .link, .generic]

    init(_ pasteboard: NSPasteboard, _ window: NSWindow, _ location: NSPoint) {
        draggingPasteboard = pasteboard
        draggingDestinationWindow = window
        draggingLocation = location
    }

    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
