import AppKit
import ConverterCore
import XCTest
@testable import FileConverter

final class FinderMenuTests: XCTestCase {
    private func options(_ count: Int, _ groups: [WheelGroup] = [.convert, .tools]) -> [WheelOption] {
        (0..<count).map { WheelOption(id: "o\($0)", title: "O\($0)", symbol: "doc", order: $0, group: groups[$0 % groups.count]) }
    }

    func testService() throws {
        let service = FinderService(), pasteboard = NSPasteboard(name: .init("FileConverterTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        var received: [URL] = [], problem: NSString = ""
        service.onFiles = { received = $0 }
        pasteboard.clearContents()
        received = [URL(fileURLWithPath: "/x")]
        service.convertFiles(pasteboard, userData: "", error: &problem)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(received, [], "the app then says that nothing is selected")
        let files = ["/tmp/a b.pdf", "/tmp/é.jpg"].map { URL(fileURLWithPath: $0) }
        pasteboard.writeObjects(files as [NSURL])
        service.convertFiles(pasteboard, userData: "", error: &problem)
        XCTAssertEqual(problem, "")
        XCTAssertTrue(received.isEmpty, "Finder mustn't wait for the menu")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(received.map(\.path), files.map(\.path))
    }

    func testInfoPlistNamesTheService() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Resources/Info.plist")
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        let service = try XCTUnwrap((info["NSServices"] as? [[String: Any]])?.first)
        XCTAssertEqual(service["NSPortName"] as? String, info["CFBundleName"] as? String)
        // Shortcuts without Command only work in Finder after its Services menu was opened once.
        XCTAssertEqual((service["NSKeyEquivalent"] as? [String: String])?["default"], "^@w")
        XCTAssertTrue(FinderService().responds(to: Selector("\(service["NSMessage"] as! String):userData:error:")))
    }

    private func wheel(_ options: [WheelOption]) -> (WheelPanel, () -> [String?]) {
        _ = NSApplication.shared
        let panel = WheelPanel(segments: [])
        var chosen: [String?] = []
        panel.wheel.reducesMotion = { true }
        panel.offer(options)
        panel.choose(near: NSPoint(x: -9000, y: -9000)) { chosen.append($0?.id) }
        return (panel, { chosen })
    }

    private func press(_ panel: WheelPanel, _ keys: UInt16...) {
        for key in keys {
            panel.wheel.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)!)
        }
    }
    private let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126, enter: UInt16 = 36, escape: UInt16 = 53

    func testKeysOnOneRing() {
        let (panel, chosen) = wheel(options(3))
        XCTAssertTrue(panel.canBecomeKey)
        press(panel, enter)
        XCTAssertEqual(chosen(), [], "nothing is highlighted yet")
        press(panel, right, right, left, left, left)
        XCTAssertEqual(panel.wheel.highlighted, .segment(1))
        press(panel, enter)
        XCTAssertEqual(chosen(), ["o1"])
        XCTAssertFalse(panel.canBecomeKey, "a drag never takes the keyboard")
        press(panel, enter, escape)
        XCTAssertEqual(chosen(), ["o1"], "answered once")
    }

    func testKeysInGroups() {
        let (panel, chosen) = wheel(options(12))
        press(panel, right)
        XCTAssertEqual(panel.wheel.tracker.openGroup, 0)
        press(panel, enter)
        XCTAssertEqual(panel.wheel.highlighted, .outer(0), "a group is entered, not chosen")
        press(panel, left, down, right, up, right)
        XCTAssertEqual(panel.wheel.tracker.option?.id, "o3")
        press(panel, enter)
        XCTAssertEqual(chosen(), ["o3"])
    }

    func testLeavingWithoutAChoice() {
        for leave in [{ (panel: WheelPanel) in self.press(panel, self.right, self.escape) }, { $0.wheel.click(.zero) }, { $0.wheel.click(CGPoint(x: 0, y: 5000)) }, { $0.resignKey() }, { $0.offer(self.options(2)) }] {
            let (panel, chosen) = wheel(options(12))
            leave(panel)
            XCTAssertEqual(chosen(), [nil])
        }
    }

    func testClicks() {
        let (panel, chosen) = wheel(options(12)), ring = panel.wheel.tracker.ring, middle = (ring.hubRadius + ring.outerRadius) / 2
        panel.wheel.click(CGPoint(x: 0, y: middle))
        XCTAssertEqual(panel.wheel.tracker.openGroup, 0)
        panel.wheel.hover(CGPoint(x: 0, y: -middle))
        XCTAssertEqual(panel.wheel.tracker.openGroup, 0, "it may only be passing")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(panel.wheel.tracker.openGroup, 1, "resting there opens it")
        panel.wheel.click(CGPoint(x: 0, y: middle))
        XCTAssertEqual(panel.wheel.tracker.openGroup, 0, "a click doesn't wait")
        XCTAssertEqual(chosen(), [])
        let fan = panel.wheel.tracker.fan!, angle = fan.midAngle(of: 2), out = (fan.innerRadius + fan.outerRadius) / 2
        panel.wheel.click(CGPoint(x: cos(angle) * out, y: sin(angle) * out))
        XCTAssertEqual(chosen(), ["o4"])
    }

    func testVoiceOver() throws {
        let (panel, chosen) = wheel(options(12))
        var items: [WheelItem] { panel.wheel.accessibilityChildren() as? [WheelItem] ?? [] }
        XCTAssertEqual(items.map { $0.accessibilityLabel() }, ["Convert, group of 6", "Tools, group of 6", "Cancel"])
        XCTAssertTrue(items[1].accessibilityPerformPress())
        XCTAssertEqual(items.count, 9)
        XCTAssertEqual((panel.wheel.accessibilityFocusedUIElement as? WheelItem)?.accessibilityLabel(), "O1")
        XCTAssertTrue(try XCTUnwrap(items.first { $0.accessibilityLabel() == "O5" }).accessibilityPerformPress())
        XCTAssertEqual(chosen(), ["o5"])
        XCTAssertFalse(panel.wheel.isAccessibilityElement())
    }

    func testShortcutWords() {
        let service: [String: Any] = ["NSKeyEquivalent": ["default": "^@w"]]
        XCTAssertEqual(FinderShortcut.words(service, status: nil), "⌃⌘W")
        XCTAssertEqual(FinderShortcut.words(service, status: ["key_equivalent": "@~$k"]), "⌥⇧⌘K")
        XCTAssertEqual(FinderShortcut.words(service, status: ["key_equivalent": "@K"]), "⇧⌘K")
        XCTAssertEqual(FinderShortcut.words(service, status: ["key_equivalent": "~ "]), "⌥Space")
        XCTAssertEqual(FinderShortcut.words(service, status: ["key_equivalent": "~Space"]), "⌥Space")
        XCTAssertEqual(FinderShortcut.words(service, status: ["key_equivalent": "^@@"]), "⌃⌘@")
        XCTAssertNil(FinderShortcut.words(service, status: ["key_equivalent": ""]))
        XCTAssertNil(FinderShortcut.words(service, status: ["presentation_modes": ["ServicesMenu": 0]]))
        XCTAssertNil(FinderShortcut.words(service, status: ["enabled_services_menu": 0]))
        XCTAssertNil(FinderShortcut.words([:], status: nil))
    }

    /// What macOS really had after the update from 1.4 to 1.5.
    func testShortcutThatMacOSDidNotPickUp() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Resources/Info.plist")
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any])
        let service = try XCTUnwrap((info["NSServices"] as? [[String: Any]])?.first), app = "/Applications/Whirlet.app"
        var old = service
        old["NSKeyEquivalent"] = nil
        func list(_ services: [[String: Any]]) -> [String: Any] { ["ServicesCache": [app: ["vers": "5", "service_dicts": services]]] }
        XCTAssertTrue(FinderShortcut.isMissing(service, in: list([old]), app: app))
        XCTAssertFalse(FinderShortcut.isMissing(service, in: list([service]), app: app))
        XCTAssertFalse(FinderShortcut.isMissing(service, in: list([]), app: app))
        XCTAssertFalse(FinderShortcut.isMissing(service, in: list([old]), app: "/elsewhere"))
        XCTAssertFalse(FinderShortcut.isMissing(service, in: [:], app: app))
        // Set by hand in System Settings: that one works.
        XCTAssertEqual(FinderShortcut.words(old, status: ["key_equivalent": "^@w"]), "⌃⌘W")
        XCTAssertNil(FinderShortcut.words(old, status: nil))
    }

    /// With a stand-in: tests never touch macOS's real list.
    func testServicesAreRefreshedOncePerVersion() throws {
        let name = "FileConverterTests.\(UUID().uuidString)", settings = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        var count = 0
        func start(_ version: String?) { ServiceRefresh.afterUpdate(to: version, settings: settings) { count += 1 } }
        start(nil)
        XCTAssertEqual(count, 0)
        start("7")
        start("7")
        XCTAssertEqual(count, 1)
        start("8")
        start("8")
        XCTAssertEqual(count, 2)
    }
}
