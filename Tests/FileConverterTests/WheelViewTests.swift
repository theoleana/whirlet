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
        panel = WheelPanel(segments: Segment.all)
        pasteboard = NSPasteboard.withUniqueName()
    }

    override func tearDown() { pasteboard.releaseGlobally() }

    private let onSegment = NSPoint(x: 120, y: 200), onHub = NSPoint(x: 120, y: 120), inCorner = NSPoint(x: 3, y: 3)

    func testDropOnSegmentHandsOverEveryFile() {
        let files = ["/tmp/one photo.jpg", "/tmp/two.png"].map { URL(fileURLWithPath: $0) }
        pasteboard.writeObjects(files as [NSURL])
        var received: [URL] = [], title = ""
        panel.wheel.onDrop = { title = $0.title; received = $1 }
        let drag = FakeDrag(pasteboard, panel, onSegment)

        XCTAssertEqual(panel.wheel.draggingEntered(drag), .copy)
        XCTAssertEqual(panel.wheel.highlighted, .segment(0))
        XCTAssertTrue(panel.wheel.performDragOperation(drag))
        XCTAssertEqual(title, "PDF")
        XCTAssertEqual(received.map(\.path), files.map(\.path))
    }

    func testHubAndCornersRefuseTheDrop() {
        pasteboard.writeObjects([NSURL(fileURLWithPath: "/tmp/a.jpg")])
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

    /// Set SNAPSHOT_DIR to save pictures of the wheel and messages.
    func testSnapshots() throws {
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("no SNAPSHOT_DIR") }
        func save(_ view: NSView, _ name: String) throws {
            view.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        try save(panel.wheel, "wheel")
        _ = panel.wheel.draggingUpdated(FakeDrag(pasteboard, panel, onSegment))
        try save(panel.wheel, "wheel-highlighted")
        let four = WheelView(segments: ["PDF", "JPG", "PNG", "HEIC"].map { Segment(title: $0, symbol: "doc") { $0 } })
        try save(four, "wheel-four")
        let message = MessagePanel.makeView(
            Feedback(title: "Saved 1 of 2 files", details: ["notes.txt: not a JPG, PNG or HEIC image"], isFailure: true),
            symbol: "exclamationmark.triangle.fill")
        message.setFrameSize(message.fittingSize)
        try save(message, "message")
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
