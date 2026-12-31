import AppKit
import XCTest
@testable import ConverterCore
@testable import FileConverter

/// The open apps with made-up ones; none is ever opened.
final class OpenAppsTests: XCTestCase {
    private var panel: WheelPanel!, opened: [String] = [], chosen: [String] = []

    override func setUp() {
        _ = NSApplication.shared
        panel = WheelPanel(segments: [])
        panel.wheel.reducesMotion = { true }
        panel.onOpenApp = { [weak self] in self?.opened.append($0.name) }
    }
    override func tearDown() { panel.orderOut(nil); panel.apps.orderOut(nil) }

    private func apps(_ count: Int) -> [OpenApp] { (0..<count).map { OpenApp(name: "App \($0)", url: URL(fileURLWithPath: "/nowhere/\($0).app"), icon: NSImage(size: NSSize(width: 38, height: 38))) } }
    private func open(_ count: Int = 5, isBeside: Bool = false) {
        panel.offer(FavouriteFolders.options(["One", "Two", "Three"].map { URL(fileURLWithPath: "/nowhere/\($0)", isDirectory: true) }), files: .ring)
        panel.choose(near: NSPoint(x: 400, y: 400), opensFolders: true) { [weak self] in self?.chosen.append($0?.title ?? "cancel") }
        panel.offer(apps: apps(count), isBeside: isBeside)
    }
    private func middle(_ place: Int) -> NSPoint {
        let frame = panel.apps.row.frame(of: place)
        return NSPoint(x: panel.apps.frame.minX + frame.midX, y: panel.apps.frame.minY + frame.midY)
    }
    private func press(_ codes: UInt16...) throws {
        for code in codes { panel.wheel.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))) }
    }

    func testClickAndLettingGo() {
        for isLetGo in [false, true] {
            (opened, chosen) = ([], [])
            open()
            XCTAssertTrue(panel.apps.isVisible)
            panel.apps.row.onPoint?(2)
            XCTAssertEqual(panel.apps.row.chosen, 2)
            XCTAssertEqual(panel.wheel.highlighted, .outside, "only one thing is highlighted")
            panel.wheel.hover(CGPoint(x: 0, y: 80))
            XCTAssertNil(panel.apps.row.chosen, "back on the wheel")
            panel.apps.row.onPoint?(2)
            if isLetGo { panel.letGo(at: middle(2)) } else { panel.apps.row.onOpen?(2) }
            XCTAssertEqual(opened, ["App 2"])
            XCTAssertEqual(chosen, ["cancel"], "no folder opens")
            XCTAssertFalse(panel.apps.isVisible)
            XCTAssertEqual(panel.apps.row.apps, [], "nothing is kept")
        }
        open()
        panel.letGo(at: NSPoint(x: panel.apps.frame.minX + 2, y: panel.apps.frame.midY))
        XCTAssertTrue(panel.isChoosing, "between the apps")
        panel.wheel.click(CGPoint(x: 0, y: 80))
        XCTAssertEqual(chosen.last, "One")
        XCTAssertFalse(panel.apps.isVisible)
    }

    func testKeyboard() throws {
        open(11)
        XCTAssertEqual(panel.apps.row.columns, 6, "two lines")
        try press(124, 125)
        XCTAssertEqual(panel.apps.row.chosen, 0)
        try press(123)
        XCTAssertEqual(panel.apps.row.chosen, 0)
        try press(124, 125)
        XCTAssertEqual(panel.apps.row.chosen, 7)
        try press(126, 126)
        XCTAssertNil(panel.apps.row.chosen, "back to the wheel")
        try press(124, 125, 48, 36)
        XCTAssertEqual(opened, ["App 1"])
        open()
        try press(53)
        XCTAssertFalse(panel.isChoosing)
    }

    func testDraggingAFileOutMakesRoom() {
        open()
        panel.wheel.drag.pretend(0)
        panel.wheel.drag.onMove?(NSPoint(x: panel.frame.midX, y: panel.frame.midY))
        XCTAssertFalse(panel.apps.isVisible)
        panel.wheel.drag.finish(false, NSPoint(x: panel.frame.midX, y: panel.frame.midY))
        XCTAssertTrue(panel.apps.isVisible, "the file came back")
        XCTAssertEqual(panel.apps.row.apps.count, 5)
    }

    func testPlaces() {
        let area = NSRect(x: 0, y: 0, width: 1440, height: 800), row = NSSize(width: 346, height: 82), column = NSSize(width: 82, height: 346)
        func side(_ x: CGFloat, _ y: CGFloat, _ isBeside: Bool) -> OpenAppsPanel.Side { OpenAppsPanel.side(isBeside ? column : row, wheel: NSPoint(x: x, y: y), fullRadius: 236, isBeside: isBeside, inside: area) }
        XCTAssertEqual([side(700, 400, false), side(700, 260, false), side(700, 400, true), side(1180, 400, true)], [.below, .above, .right, .left])
        for x in stride(from: CGFloat(256), through: 1184, by: 32) {
            for y in stride(from: CGFloat(256), through: 544, by: 32) {
                for (size, isBeside) in [(row, false), (column, true)] {
                    let place = OpenAppsPanel.place(size, wheel: NSPoint(x: x, y: y), radius: 236, on: side(x, y, isBeside), inside: area), frame = NSRect(origin: place, size: size)
                    XCTAssertTrue(area.contains(frame))
                    let near = CGPoint(x: min(max(x, frame.minX), frame.maxX), y: min(max(y, frame.minY), frame.maxY))
                    XCTAssertGreaterThanOrEqual(hypot(near.x - x, near.y - y), 236, "never over the wheel, also with the ring open")
                }
            }
        }
        // It moves away with the ring.
        XCTAssertEqual(OpenAppsPanel.place(row, wheel: NSPoint(x: 700, y: 400), radius: 130, on: .below, inside: area), NSPoint(x: 527, y: 176))
    }

    func testScreenshotIsNotCutOff() {
        let width = NSAttributedString(string: OpenApp.screenshot.name, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).size().width
        XCTAssertLessThan(width, OpenAppsView.cell)
    }

    func testRealApps() {
        let apps = OpenApp.all()
        XCTAssertLessThanOrEqual(apps.count, OpenApp.limit)
        XCTAssertFalse(apps.contains { $0.name.isEmpty })
    }

    func testSettings() {
        let name = "OpenAppsTests \(UUID())", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults), shortcuts = Shortcuts(settings)
        settings.folderCombination = KeyCombination(code: 106, held: [.control, .option, .shift, .command])  // F16
        XCTAssertEqual(settings.openAppsPlace, .off, "takes no keys from someone without folders")
        shortcuts.apply()
        XCTAssertNil(shortcuts.folderKey.combination)
        let model = SettingsModel(catalog: Catalog([]), settings: settings, login: LoginItem(defaults: defaults, isAllowed: false, build: "x"))
        model.onFavouritesChange = { shortcuts.apply() }
        XCTAssertFalse(model.hasFolderWheel)
        model.setAppsPlace(.beside)
        XCTAssertTrue(model.hasFolderWheel)
        XCTAssertNotNil(shortcuts.folderKey.combination)
        model.setAppsPlace(.off)
        XCTAssertNil(shortcuts.folderKey.combination)
        let other = UserDefaults(suiteName: name + "2")!
        defer { other.removePersistentDomain(forName: name + "2") }
        AppSettings(other).favouriteFolders = [URL(fileURLWithPath: "/nowhere/One")]
        XCTAssertEqual(AppSettings(other).openAppsPlace, .below)
    }
}
