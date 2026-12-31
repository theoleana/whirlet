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

        model.startRecording(.folders)
        XCTAssertEqual(tried, [nil], "the present keys must not open the wheel now")
        model.record(KeyCombination(code: 0, held: .shift))
        XCTAssertNotNil(model.keyProblem)
        let free = KeyCombination(code: 111, held: [.control, .option, .shift, .command])
        isFree = false
        model.record(free)
        XCTAssertTrue(model.isRecording)
        XCTAssertEqual(AppSettings(defaults).folderCombination, .usual)
        isFree = true
        model.record(free)
        XCTAssertFalse(model.isRecording)
        XCTAssertEqual(model.folderKeys, free)
        model.startRecording(.folders)
        model.record(KeyCombination(code: 53, held: []))
        XCTAssertEqual(model.folderKeys, free, "Escape")
        model.startRecording(.folders)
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
        XCTAssertEqual(presses, 0, "not said which")
        XCTAssertTrue(second.isRefused)
        try send(second, kEventHotKeyPressed)
        XCTAssertEqual(presses, 0, "another one")
        var releases = 0
        first.onRelease = { releases += 1 }
        try send(first, kEventHotKeyPressed)
        try send(first, kEventHotKeyPressed)
        XCTAssertEqual(presses, 1, "held down")
        try send(first, kEventHotKeyReleased)
        try send(first, kEventHotKeyPressed)
        XCTAssertEqual([presses, releases], [2, 1])
        XCTAssertTrue(first.use(nil))
        XCTAssertTrue(second.use(rare), "free again")
        XCTAssertTrue(second.use(nil))
    }

    /// As macOS sends it.
    private func send(_ key: HotKey, _ kind: Int) throws {
        var event: EventRef?, id = key.id
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(), EventAttributes(kEventAttributeNone), &event)
        SetEventParameter(try XCTUnwrap(event), EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetEventDispatcherTarget())
        ReleaseEvent(event)
    }

    /// With rare keys, and without asking the real Finder anything. Tests run side by side, and only one can have a key at a time.
    private final class Stage {
        let settings: AppSettings, shortcuts: Shortcuts
        var log: [String] = [], isFinder = true, selection = Finder.Selection.files([]), isAsking: Bool?, now = 0.0, pointer = NSPoint.zero, isButtonDown = false
        let folderKeys: KeyCombination, fileKeys = KeyCombination(code: kVK_F18, held: [.control, .option, .shift, .command])

        init(_ defaults: UserDefaults, _ code: Int) {
            folderKeys = KeyCombination(code: code, held: [.control, .option, .shift, .command])
            settings = AppSettings(defaults)
            settings.favouriteFolders = [URL(fileURLWithPath: "/nowhere/One", isDirectory: true)]
            settings.folderCombination = folderKeys
            shortcuts = Shortcuts(settings)
            shortcuts.onFolders = { [unowned self] in log.append("folders") }
            shortcuts.onFiles = { [unowned self] in log.append("files \($0.count)") }
            shortcuts.onRefused = { [unowned self] in log.append("refused") }
            shortcuts.isFinderInFront = { [unowned self] in isFinder }
            shortcuts.selection = { [unowned self] asking, _, use in isAsking = asking; use(selection) }
            shortcuts.serviceWords = { "⌃⌘W" }
            shortcuts.clock = { [unowned self] in now }
            shortcuts.pointer = { [unowned self] in pointer }
            shortcuts.isButtonDown = { [unowned self] in isButtonDown }
            shortcuts.heldNow = { [.control, .option, .shift, .command] }
        }
    }

    func testSeparateShortcuts() throws {
        let stage = Stage(defaults, kVK_F17), one = [URL(fileURLWithPath: "/x/a.pdf")]
        stage.shortcuts.apply()
        XCTAssertNotNil(stage.shortcuts.folderKey.combination)
        XCTAssertNil(stage.shortcuts.fileKey.combination, "macOS has the usual one")
        stage.selection = .files(one)
        try send(stage.shortcuts.folderKey, kEventHotKeyPressed)
        XCTAssertEqual(stage.log, ["folders"], "whatever is selected")
        XCTAssertNil(stage.isAsking)
        stage.settings.fileCombination = stage.fileKeys
        stage.isFinder = false
        stage.shortcuts.apply()
        XCTAssertNil(stage.shortcuts.fileKey.combination, "other apps keep the keys")
        stage.isFinder = true
        stage.shortcuts.apply()
        for selection in [Finder.Selection.files(one), .files([]), .noAnswer, .notAllowed] {
            stage.selection = selection
            try send(stage.shortcuts.fileKey, kEventHotKeyPressed)
            try send(stage.shortcuts.fileKey, kEventHotKeyReleased)
        }
        XCTAssertEqual(stage.log, ["folders", "files 1", "files 0", "files 0", "refused"])
        XCTAssertEqual(stage.isAsking, true)
        XCTAssertTrue(stage.shortcuts.try(nil))
        XCTAssertNil(stage.shortcuts.fileKey.combination)
    }

    func testOneShortcutForBoth() throws {
        let stage = Stage(defaults, kVK_F19), one = [URL(fileURLWithPath: "/x/a.pdf")]
        stage.settings.fileCombination = stage.folderKeys
        stage.shortcuts.apply()
        XCTAssertNil(stage.shortcuts.fileKey.combination, "registered once")
        func press() throws {
            try send(stage.shortcuts.folderKey, kEventHotKeyPressed)
            try send(stage.shortcuts.folderKey, kEventHotKeyReleased)
        }
        for selection in [Finder.Selection.files(one), .files([]), .noAnswer, .notAllowed] {
            stage.selection = selection
            try press()
        }
        XCTAssertEqual(stage.log, ["files 1", "folders", "folders", "folders"])
        XCTAssertEqual(stage.isAsking, false, "never a question from macOS in the way")
        (stage.log, stage.selection, stage.isFinder) = ([], .files(one), false)
        try press()
        stage.isFinder = true
        stage.shortcuts.isWheelOpen = { true }
        try press()
        XCTAssertEqual(stage.log, ["folders", "folders"], "in another app, and to close it again")
        stage.isButtonDown = true
        try press()
        XCTAssertEqual(stage.log.count, 2, "not during a drag")
        // The keys that macOS has for the files, chosen for the folders too.
        (stage.isButtonDown, stage.shortcuts.isWheelOpen, stage.settings.fileCombination) = (false, { false }, nil)
        let words = stage.folderKeys.words
        stage.shortcuts.serviceWords = { words }
        try press()
        XCTAssertEqual(stage.log.last, "files 1")
        XCTAssertTrue(stage.shortcuts.try(nil))
    }

    func testLettingGo() throws {
        let stage = Stage(defaults, kVK_F20)
        stage.shortcuts.apply()
        var chosen = 0
        func hold(_ seconds: Double, _ distance: CGFloat, button: Bool = false, opensLate: Bool = false) throws -> Int {
            (chosen, stage.pointer, stage.isButtonDown) = (0, .zero, false)
            try send(stage.shortcuts.folderKey, kEventHotKeyPressed)
            if opensLate { try send(stage.shortcuts.folderKey, kEventHotKeyReleased) }
            stage.shortcuts.wheelOpened { _ in chosen += 1 }
            stage.now += seconds
            stage.pointer.x += distance
            stage.isButtonDown = button
            try send(stage.shortcuts.folderKey, kEventHotKeyReleased)
            try send(stage.shortcuts.folderKey, kEventHotKeyReleased)
            return chosen
        }
        XCTAssertEqual(try hold(0.5, 60), 1, "once")
        XCTAssertEqual(try hold(0.1, 60), 0, "a tap")
        XCTAssertEqual(try hold(2, 0), 0, "not moved")
        XCTAssertEqual(try hold(0.5, 60, button: true), 0, "dragging")
        XCTAssertEqual(try hold(0.5, 60, opensLate: true), 0, "let go before Finder answered")
        stage.settings.letGoOpens = false
        XCTAssertEqual(try hold(0.5, 60), 0, "switched off")
        XCTAssertTrue(stage.shortcuts.try(nil))
    }

    func testLettingGoOverAFolder() {
        let folders = FavouriteFolders.options(["/a/One", "/a/Two", "/a/Three"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        for (distance, expected) in [(0.6, "One"), (0.0, nil), (5, nil)] as [(CGFloat, String?)] {
            let panel = WheelPanel(segments: [])
            var chosen: [String?] = []
            panel.wheel.reducesMotion = { true }
            panel.offer(folders)
            panel.choose(near: NSPoint(x: 400, y: 400), opensFolders: true) { chosen.append($0?.title) }
            panel.letGo(at: NSPoint(x: panel.frame.midX, y: panel.frame.midY + panel.wheel.tracker.ring.outerRadius * distance))
            XCTAssertEqual(chosen, [expected])
        }
    }

    func testTheOtherShortcutInSettings() {
        let model = SettingsModel(catalog: Catalog([]), settings: AppSettings(defaults), login: LoginItem(defaults: defaults, isAllowed: false, build: "x"))
        var asked = 0, isAllowed = false
        model.readShortcut = { "⌃⌘W" }
        model.askForFinder = { asked += 1; $0(isAllowed) }
        model.pickFavourite = { URL(fileURLWithPath: "/nowhere/One", isDirectory: true) }
        model.addFavourite()
        let own = KeyCombination(code: 111, held: [.control, .option, .shift, .command]), usual = KeyCombination(code: 13, held: [.control, .command])
        func record(_ shortcut: SettingsModel.Shortcut, _ keys: KeyCombination) { model.startRecording(shortcut); model.record(keys); XCTAssertFalse(model.isRecording) }
        record(.files, own)
        XCTAssertEqual(model.fileKeys, own)
        XCTAssertTrue(model.isFinderRefused)
        XCTAssertFalse(model.isOneForBoth)
        isAllowed = true
        record(.folders, own)
        XCTAssertTrue(model.isOneForBoth)
        XCTAssertFalse(model.isFinderRefused)
        XCTAssertEqual(asked, 2)
        record(.files, usual)
        XCTAssertNil(model.fileKeys, "macOS has these already")
        XCTAssertFalse(model.isOneForBoth)
        XCTAssertEqual(asked, 2, "needs no permission")
        record(.folders, usual)
        XCTAssertTrue(model.isOneForBoth)
        model.isFolderKeyTaken = { true }
        model.refresh()
        XCTAssertTrue(model.areFolderKeysTaken, "Settings must not claim that it works")
        record(.folders, KeyCombination(code: 51, held: []))
        XCTAssertFalse(model.areFolderKeysTaken, "off")
        XCTAssertTrue(model.letGoOpens)
        model.useLetGo(false)
        XCTAssertFalse(AppSettings(defaults).letGoOpens)
    }

    func testFilesFromFinder() {
        let list = NSAppleEventDescriptor.list(), files = ["/tmp/a b.pdf", "/tmp/é.jpg"].map { URL(fileURLWithPath: $0) }
        for (index, file) in files.enumerated() { list.insert(NSAppleEventDescriptor(fileURL: file), at: index + 1) }
        XCTAssertEqual(Finder.files(list).map(\.path), files.map(\.path))
        XCTAssertEqual(Finder.files(NSAppleEventDescriptor(fileURL: files[0])).map(\.path), [files[0].path])
        XCTAssertEqual(Finder.files(nil), [])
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
