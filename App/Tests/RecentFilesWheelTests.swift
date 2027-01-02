import AppKit
import XCTest
@testable import ConverterCore
@testable import FileConverter

/// The folder wheel with made-up files, beyond the edge of the screen.
final class RecentFilesWheelTests: XCTestCase {
    private var panel: WheelPanel!, looked: [String] = [], chosen: [String] = []
    private let looks = NSLock()

    override func setUp() {
        _ = NSApplication.shared
        panel = WheelPanel(segments: [])
        panel.wheel.reducesMotion = { true }
        panel.bin.bin.reducesMotion = { true }
        panel.wheel.shelf.find = { [weak self] folder in
            guard let self else { return [] }
            self.looks.lock(); self.looked.append(folder.lastPathComponent); self.looks.unlock()
            return folder.lastPathComponent == "Empty" ? [] : (0..<3).map { RecentFile(url: folder.appendingPathComponent("\($0).txt"), date: Date()) }
        }
    }
    override func tearDown() { panel.orderOut(nil); panel.files.orderOut(nil); panel.bin.orderOut(nil) }

    private func open(_ style: RecentFilesStyle) {
        panel.offer(FavouriteFolders.options(["One", "Two", "Empty", "Four"].map { URL(fileURLWithPath: "/nowhere/\($0)", isDirectory: true) }), files: style)
        panel.choose(near: .zero, opensFolders: true) { [weak self] in self?.chosen.append($0?.title ?? "cancel") }
        panel.setFrameOrigin(NSPoint(x: -9000, y: -9000))
    }
    /// Degrees clockwise from the top.
    private func at(_ degrees: Double, _ distance: Double) -> CGPoint { CGPoint(x: sin(degrees * .pi / 180) * distance, y: cos(degrees * .pi / 180) * distance) }
    private func wait(_ seconds: TimeInterval = 3, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    func testRestingShowsTheFiles() {
        open(.ring)
        let wheel = panel.wheel, size = panel.frame.size
        wheel.hover(at(0, 80))
        wait(0.1)
        wheel.hover(at(90, 80))
        XCTAssertEqual(looked, [], "a quick move never looks at a folder")
        wait { !wheel.files.isEmpty }
        XCTAssertEqual(looked, ["Two"])
        XCTAssertEqual(wheel.files.map(\.name), ["0.txt", "1.txt", "2.txt"])
        XCTAssertEqual(panel.frame.size, size, "the window had room from the start")
        wheel.hover(at(180, 80))
        XCTAssertEqual(wheel.files.count, 3, "still there on the way past another folder")
        wait { wheel.files.isEmpty }
        XCTAssertEqual(looked, ["Two", "Empty"])
        wheel.hover(at(90, 80))
        wait { !wheel.files.isEmpty }
        XCTAssertEqual(looked, ["Two", "Empty"], "remembered while the wheel is open")

        var opened: [String] = []
        panel.onOpenFile = { opened.append($0.lastPathComponent) }
        wheel.click(at(90, 180))
        XCTAssertEqual(opened, ["1.txt"])
        XCTAssertEqual(chosen, ["cancel"], "the folder itself doesn't open")
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(wheel.files.isEmpty)
    }

    func testAFolderStillOpens() {
        open(.ring)
        panel.wheel.hover(at(0, 80))
        wait { !panel.wheel.files.isEmpty }
        panel.wheel.click(at(0, 80))
        XCTAssertEqual(chosen, ["One"])
        open(.off)
        panel.wheel.hover(at(0, 80))
        wait(0.6)
        XCTAssertEqual(looked, ["One"], "off means that nothing is looked at")
    }

    func testList() {
        open(.list)
        let wheel = panel.wheel
        wheel.hover(at(90, 80))
        wait { panel.files.isVisible }
        XCTAssertEqual(panel.files.list.items.count, 3)
        wheel.leaveWheel()
        XCTAssertTrue(panel.files.isVisible)
        wheel.pointAtFile(2)
        XCTAssertEqual(panel.files.list.chosen, 2)
        XCTAssertNotNil(wheel.listFrame(2))
        var opened: [String] = []
        panel.onOpenFile = { opened.append($0.lastPathComponent) }
        panel.files.list.onOpen?(2)
        XCTAssertEqual(opened, ["2.txt"])
        XCTAssertFalse(panel.files.isVisible)

        let area = NSRect(x: 0, y: 0, width: 1500, height: 900), size = NSSize(width: 250, height: 276)
        func x(_ middle: CGFloat, _ onLeft: Bool) -> CGFloat { FileListPanel.place(size, beside: NSRect(x: middle - 130, y: 300, width: 260, height: 260), onLeft: onLeft, inside: area).x }
        XCTAssertEqual([x(700, true), x(700, false), x(150, true), x(1350, false)], [306, 844, 294, 956])
    }

    func testLettingGoOverAFile() {
        for style in [RecentFilesStyle.ring, .list] {
            var opened: [String] = []
            panel.onOpenFile = { opened.append($0.lastPathComponent) }
            open(style)
            chosen = []
            let wheel = panel.wheel
            wheel.hover(at(90, 80))
            wait { !wheel.files.isEmpty }
            let rows = panel.files
            if style == .list { rows.setFrameOrigin(NSPoint(x: -8000, y: -9000)) }
            let row = rows.list.frame(of: 1), spot = at(90, 180)
            let place = style == .list ? NSPoint(x: rows.frame.minX + row.midX, y: rows.frame.minY + row.midY) : NSPoint(x: panel.frame.midX + spot.x, y: panel.frame.midY + spot.y)
            wheel.drag.pretend(0)
            panel.letGo(at: place)
            XCTAssertEqual(opened, [], "not while a file is dragged out")
            wheel.drag.finish(false, NSPoint(x: panel.frame.midX, y: panel.frame.midY))
            wait(0.05)
            if style == .list { rows.setFrameOrigin(NSPoint(x: -8000, y: -9000)) }
            panel.letGo(at: place)
            XCTAssertEqual(opened, ["1.txt"])
            XCTAssertEqual(chosen, ["cancel"])
        }
    }

    func testKeyboard() throws {
        open(.list)
        func press(_ code: UInt16) throws { panel.wheel.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))) }
        try press(124)
        try press(126)  // Up: outwards.
        wait { panel.wheel.tracker.file != nil }
        XCTAssertEqual(panel.wheel.tracker.file, 0)
        try press(125)
        XCTAssertEqual(panel.wheel.tracker.file, 1)
        try press(126)
        try press(126)
        XCTAssertEqual(panel.wheel.highlighted, .segment(0), "back to the folder")
        try press(36)
        XCTAssertEqual(chosen, ["One"])
    }

    func testDraggingOut() {
        for (style, wasTaken) in [(RecentFilesStyle.ring, true), (.list, true), (.ring, false)] {
            chosen = []
            open(style)
            panel.offerBin()
            let wheel = panel.wheel
            wheel.hover(at(0, 80))
            wait { !wheel.files.isEmpty }
            let middle = NSPoint(x: panel.frame.midX, y: panel.frame.midY), start = style == .list ? NSPoint(x: panel.files.frame.midX, y: panel.files.frame.midY) : middle
            wheel.drag.pretend(1)
            panel.resignKey()
            XCTAssertTrue(panel.isChoosing, "stays open although another app has the keyboard")
            wheel.drag.onMove?(start)
            XCTAssertFalse(panel.bin.isVisible)
            wheel.drag.onMove?(NSPoint(x: middle.x, y: middle.y - 700))
            XCTAssertTrue(panel.bin.isVisible)
            wheel.drag.finish(wasTaken, wasTaken ? .zero : middle)
            XCTAssertFalse(panel.bin.isVisible)
            XCTAssertEqual(panel.isChoosing, !wasTaken)
            XCTAssertEqual(chosen, wasTaken ? ["cancel"] : [])
            wait(0.05)
            XCTAssertFalse(panel.isDraggingOut)
        }
        let session = panel.wheel.drag
        XCTAssertFalse(session.mask(.outsideApplication).contains(.delete))
        XCTAssertTrue(session.mask(.outsideApplication).isSuperset(of: [.move, .generic, .copy]))
        XCTAssertFalse(session.mask(.withinApplication).contains(.move))
        session.copies = true
        XCTAssertEqual(session.mask(.outsideApplication), .copy, "nothing can move the original")
        XCTAssertTrue(session.mask(.withinApplication).contains(.generic), "the bin takes it all the same")
    }

    /// Shift on the way out: the folders go, and the wheel that converts treats the file like one from Finder.
    func testShiftWhileDraggingOut() {
        for style in [RecentFilesStyle.ring, .list] {
            chosen = []
            open(style)
            let wheel = panel.wheel, drag = wheel.drag
            wheel.hover(at(0, 80))
            wait { !wheel.files.isEmpty }
            drag.copies = true
            drag.pretend(1)
            XCTAssertFalse(wheel.keepsOriginal)
            panel.handOverDrag()
            XCTAssertEqual(chosen, ["cancel"])
            XCTAssertFalse(panel.isChoosing || panel.isDraggingOut || panel.files.isVisible)
            panel.offer([WheelOption(id: "jpg", title: "JPG", symbol: "photo", order: 1)])
            panel.show(near: .zero)
            panel.setFrameOrigin(NSPoint(x: -9000, y: -9000))
            XCTAssertTrue(wheel.keepsOriginal, "recent files are to be copied, also into a favourite folder")
            drag.onMove?(.zero)
            drag.finish(true, .zero)
            XCTAssertTrue(panel.isVisible, "the drop decides when it closes")
            wait(0.05)
            XCTAssertFalse(wheel.keepsOriginal, "not for the next file")
            panel.orderOut(nil)
        }
    }
}
