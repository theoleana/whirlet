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
        pasteboard = NSPasteboard.withUniqueName()
    }

    override func tearDown() { pasteboard.releaseGlobally() }

    /// macOS now and then refuses to fill a new clipboard when many tests run at once; then use another.
    private func fill(_ files: [URL]) throws {
        for _ in 0..<10 {
            if pasteboard.writeObjects(files as [NSURL]) { return }
            pasteboard.releaseGlobally()
            pasteboard = NSPasteboard.withUniqueName()
        }
        XCTFail("could not fill the test clipboard")
    }

    private let onSegment = NSPoint(x: 150, y: 230), onHub = NSPoint(x: 150, y: 150), inCorner = NSPoint(x: 3, y: 3)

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
