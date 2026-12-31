import AppKit
import Carbon.HIToolbox
import ConverterRegistry
import XCTest
@testable import ConverterCore
@testable import FileConverter

final class FolderWheelTests: XCTestCase {
    private var defaults: UserDefaults!, suite = ""

    override func setUp() {
        _ = NSApplication.shared
        suite = "FileConverterTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testKeys() {
        XCTAssertTrue(KeyCombination.usual.words.hasPrefix("⌃⌥"))
        XCTAssertEqual(KeyCombination(stored: KeyCombination.usual.stored), .usual)
        XCTAssertEqual(KeyCombination(code: 49, held: [.command, .shift, .capsLock]).words, "⇧⌘Space")
        for damaged in [[], [1], [500, 256], [13, 0], [13, 512], [1, 2, 3]] { XCTAssertNil(KeyCombination(stored: damaged)) }
        let settings = AppSettings(defaults)
        XCTAssertEqual(settings.folderCombination, .usual)
        settings.folderCombination = nil
        XCTAssertNil(settings.folderCombination, "switched off stays off")
        defaults.set([999, 1], forKey: "FolderKeys")
        XCTAssertEqual(settings.folderCombination, .usual)
    }

    func testSettings() {
        let model = SettingsModel(catalog: Catalog([]), settings: AppSettings(defaults), login: LoginItem(defaults: defaults, isAllowed: false, build: "x")), there = FileManager.default.temporaryDirectory
        var changes = 0, tried: [KeyCombination?] = [], isFree = true
        model.onFavouritesChange = { changes += 1 }
        model.tryKeys = { tried.append($0); return isFree }
        for path in ["/nowhere/One", there.path, "/nowhere/Two"] { model.pickFavourite = { URL(fileURLWithPath: path, isDirectory: true) }; model.addFavourite() }
        model.addFavourite()
        XCTAssertEqual(model.favourites.map(\.folder.path), ["/nowhere/One", there.path, "/nowhere/Two"], "nothing twice")
        XCTAssertEqual(model.favourites.map(\.isThere), [false, true, false])
        model.setCopies(there, true)
        model.setBinPlace(.folders)
        XCTAssertEqual(model.copying, [there.path])
        XCTAssertEqual(AppSettings(defaults).binPlace, .folders)
        model.moveFavourite("/nowhere/Two", to: 0)
        model.moveFavourite("/nowhere/Two", to: -1)
        model.removeFavourite(there)
        XCTAssertEqual(AppSettings(defaults).favouriteFolders.map(\.path), ["/nowhere/Two", "/nowhere/One"])
        XCTAssertEqual(model.copying, [])
        XCTAssertGreaterThan(changes, 4)

        model.startRecording()
        XCTAssertEqual(tried, [nil], "the present keys must not open the wheel now")
        model.record(KeyCombination(code: 0, held: .shift))
        XCTAssertNotNil(model.keyProblem)
        model.record(KeyCombination(code: 13, held: [.control, .command]))
        XCTAssertTrue(model.isRecording, "opens the wheel for files")
        let free = KeyCombination(code: 111, held: [.control, .option, .shift, .command])
        isFree = false
        model.record(free)
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(AppSettings(defaults).folderCombination, .usual)
        isFree = true
        model.record(free)
        XCTAssertFalse(model.isRecording)
        XCTAssertEqual(model.folderKeys, free)
        model.startRecording()
        model.record(KeyCombination(code: 53, held: []))
        XCTAssertEqual(model.folderKeys, free, "Escape")
        model.startRecording()
        model.record(KeyCombination(code: 51, held: []))
        XCTAssertNil(model.folderKeys)
    }

    /// Registers rare keys for a moment, and sends the event that macOS would send.
    func testHotKey() throws {
        let first = HotKey(), second = HotKey(), rare = KeyCombination(code: kVK_F16, held: [.control, .option, .shift, .command])
        var presses = 0
        first.onPress = { presses += 1 }
        XCTAssertTrue(first.use(rare))
        XCTAssertFalse(second.use(rare), "taken")
        XCTAssertNil(second.combination)
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
        SendEventToEventTarget(try XCTUnwrap(event), GetEventDispatcherTarget())
        ReleaseEvent(event)
        XCTAssertEqual(presses, 1)
        XCTAssertTrue(first.use(nil))
        XCTAssertTrue(second.use(rare), "free again")
        XCTAssertTrue(second.use(nil))
    }

    func testWhereTheWindowOpens() {
        let area = NSRect(x: 0, y: 0, width: 1500, height: 940), size = NSSize(width: 800, height: 400)
        XCTAssertEqual(FolderWindow.bounds(size, at: NSPoint(x: 700, y: 500), inside: area, top: 980), [300, 280, 1100, 680])
        XCTAssertEqual(FolderWindow.bounds(size, at: NSPoint(x: 1490, y: 935), inside: area, top: 980), [700, 40, 1500, 440], "below the menu bar")
        let left = NSRect(x: -1000, y: 200, width: 1000, height: 700)
        XCTAssertEqual(FolderWindow.bounds(size, at: NSPoint(x: -990, y: 210), inside: left, top: 980), [-1000, 380, -200, 780], "another screen")
        XCTAssertEqual(FolderWindow.bounds(NSSize(width: 3000, height: 3000), at: .zero, inside: area, top: 980), [0, 40, 1500, 980], "too big")
    }

    func testMenu() {
        let menu = StatusMenu()
        menu.contents = { StatusMenu.Contents(undo: "a.pdf", undoWords: "Puts it back.", folderShortcut: "⌃⌥W") }
        menu.rebuild()
        XCTAssertEqual(menu.items[0].toolTip, "Puts it back.")
        XCTAssertTrue(menu.items.contains { $0.title == "Press ⌃⌥W for your folders" })
    }
}
