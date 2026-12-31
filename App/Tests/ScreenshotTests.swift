import AppKit
import CoreText
import TestKit
import XCTest
@testable import ConverterCore
@testable import FileConverter
@testable import TextReading

/// The screen is never pictured here, and macOS is never asked: a stand-in writes a made-up picture.
final class ScreenshotTests: XCTestCase {
    private var defaults: UserDefaults!, suite = "", folder: URL!
    private var shots: Screenshots!, board: NSPasteboard!
    private var messages: [Feedback] = [], asked: [InputRequest] = [], written: [URL] = []

    override func setUpWithError() throws {
        _ = NSApplication.shared
        suite = "FileConverterTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenshotTests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        board = NSPasteboard(name: NSPasteboard.Name(suite))
        shots = Screenshots(AppSettings(defaults))
        shots.isAllowed = { true }
        shots.askMacOS = { XCTFail("asked macOS") }
        shots.openSystemSettings = { XCTFail("opened System Settings") }
        shots.clipboard = board
        shots.onMessage = { [unowned self] feedback, _, _ in messages.append(feedback) }
        let picture = try png("Hello, this is text")
        shots.select = { [unowned self] file, done in
            written.append(file)
            try? picture.write(to: file)
            DispatchQueue.global().async(execute: done)
        }
    }

    override func tearDown() {
        shots.panel?.onClose()
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func png(_ words: String) throws -> Data {
        try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(TextReader.picture(words))).representation(using: .png, properties: [:]))
    }

    private func wait(_ seconds: TimeInterval = 10, until done: () -> Bool) {
        let limit = Date().addingTimeInterval(seconds)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func taken() throws -> ScreenshotPanel {
        shots.begin()
        wait { shots.panel != nil }
        let panel = try XCTUnwrap(shots.panel)
        panel.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        return panel
    }

    func testNothingIsKept() throws {
        let panel = try taken()
        XCTAssertFalse(FileManager.default.fileExists(atPath: written[0].deletingLastPathComponent().path), "read and removed at once")
        XCTAssertNil(panel.file)
        panel.closeButton.performClick(nil)
        XCTAssertNil(shots.panel)
        XCTAssertNil(panel.picture)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertNil(board.string(forType: .string))
    }

    func testEscape() {
        var isDone = false
        shots.select = { _, done in done(); isDone = true }
        shots.begin()
        wait { isDone }
        wait(0.1) { false }
        XCTAssertNil(shots.panel)
        XCTAssertTrue(messages.isEmpty)
    }

    func testOnlyOneAtATime() throws {
        var finish: [() -> Void] = []
        shots.select = { _, done in finish.append(done) }
        shots.begin()
        wait { finish.count == 1 }
        shots.begin()
        wait(0.6) { false }
        XCTAssertEqual(finish.count, 1)
        finish[0]()
    }

    func testPermission() {
        shots.isAllowed = { false }
        shots.select = { _, _ in XCTFail("pictured the screen") }
        var answer: ((InputAnswer?) -> Void)?, macOS = 0, settings = 0
        shots.onAsk = { [unowned self] in asked.append($0); answer = $1 }
        shots.askMacOS = { macOS += 1 }
        shots.openSystemSettings = { settings += 1 }
        shots.begin()
        answer?(nil)
        XCTAssertEqual([macOS, settings], [0, 0], "Cancel changes nothing")
        shots.begin()
        answer?(.agreed)
        XCTAssertEqual([macOS, settings], [1, 0])
        shots.begin()
        answer?(.agreed)
        XCTAssertEqual([macOS, settings], [1, 1], "macOS asks only once, so then its settings")
        XCTAssertEqual(asked.map(\.button), ["Continue", "Continue", "Open System Settings"])
        XCTAssertTrue(asked.allSatisfy(\.isAgreement))
        XCTAssertNil(shots.panel)
    }

    func testCopyText() throws {
        let gate = DispatchSemaphore(value: 0)
        shots.read = { image, waits in waits(true); gate.wait(); return try TextReader.read(image) }
        let panel = try taken()
        panel.textButton.performClick(nil)
        XCTAssertFalse(panel.textButton.isEnabled)
        gate.signal()
        wait(120) { !messages.isEmpty }
        XCTAssertEqual(board.string(forType: .string), "Hello, this is text")
        XCTAssertEqual(messages.map(\.title), ["Copied the text"])
        XCTAssertNil(shots.panel)
        XCTAssertNil(panel.picture)
    }

    func testNoText() throws {
        board.setString("before", forType: .string)
        shots.read = { _, _ in [] }
        let panel = try taken()
        panel.textButton.performClick(nil)
        wait { !panel.isReading }
        XCTAssertTrue(shots.panel === panel, "it can still be saved")
        XCTAssertEqual(board.string(forType: .string), "before")
        shots.read = { _, _ in throw ConversionError.textUnread }
        panel.textButton.performClick(nil)
        wait { !panel.isReading }
        XCTAssertTrue(shots.panel === panel)
    }

    func testClosedWhileReading() throws {
        let gate = DispatchSemaphore(value: 0)
        board.setString("before", forType: .string)
        shots.read = { image, _ in gate.wait(); return try TextReader.read(image) }
        let panel = try taken()
        panel.textButton.performClick(nil)
        panel.closeButton.performClick(nil)
        gate.signal()
        wait(120) { !panel.isReading }
        XCTAssertEqual(board.string(forType: .string), "before", "closing it means no")
    }

    func testSave() throws {
        let settings = AppSettings(defaults)
        settings.saveFolder = folder
        shots.now = { Date(timeIntervalSince1970: 1_000_000_000) }
        var records: [Undoable?] = [], titles: [String] = []
        shots.onSave = { work, _ in DispatchQueue.global().async { let (feedback, record) = work(Job()); DispatchQueue.main.async { titles.append(feedback.title); records.append(record) } } }
        for count in 1...2 {
            let panel = try taken(), picture = panel.picture
            panel.saveButton.performClick(nil)
            wait { titles.count == count }
            XCTAssertNil(shots.panel)
            XCTAssertNil(panel.picture)
            let name = Screenshots.name(shots.now()) + (count == 1 ? "" : " 2") + ".png"
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), picture, "never overwrites")
        }
        XCTAssertEqual(titles, ["Saved the screenshot", "Saved the screenshot"])
        XCTAssertEqual(records.compactMap { $0?.name }.count, 2, "Undo works")
    }

    func testDragOut() throws {
        let usual = ScreenshotPanel.grace
        ScreenshotPanel.grace = 0.2
        defer { ScreenshotPanel.grace = usual }
        let panel = try taken(), first = try XCTUnwrap(panel.makeFile())
        XCTAssertTrue(first.lastPathComponent.hasPrefix("Screenshot "))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: first.deletingLastPathComponent().path)[.posixPermissions] as? Int, 0o700)
        panel.dragEnded(false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(shots.panel === panel, "open for another try")
        let second = try XCTUnwrap(panel.makeFile())
        panel.dragEnded(true)
        XCTAssertNil(shots.panel)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path), "the other app may still be reading it")
        wait { !FileManager.default.fileExists(atPath: second.path) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.deletingLastPathComponent().path))
    }

    func testOnTheWheel() {
        let folders = FavouriteFolders.options((1...8).map { URL(fileURLWithPath: "/nowhere/Folder \($0)", isDirectory: true) })
        for count in [1, 3, 8] {
            for bin in [BinPlace.below, .folders, .slice] {
                let slices = WheelMenu(folders.prefix(count) + [.screenshot] + [bin.option].compactMap { $0 }).slices
                XCTAssertEqual(slices[count], .option(.screenshot), "after the folders, never in a group")
                XCTAssertEqual(slices.count, count + (bin == .below ? 1 : 2))
            }
        }
        XCTAssertNil(FavouriteFolders.folder(.screenshot))
        let settings = AppSettings(defaults)
        XCTAssertTrue(settings.offersScreenshot)
        settings.offersScreenshot = false
        XCTAssertFalse(settings.offersScreenshot)
    }

    /// Pictures of it, to look at. Runs only with SNAPSHOT_DIR set.
    func testPictures() throws {
        guard let place = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("no SNAPSHOT_DIR") }
        func draw(_ view: NSView, _ name: String, dark: Bool) throws {
            let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: view.frame.width, height: view.frame.height), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(place)/screenshot-\(name)-\(dark ? "dark" : "light").png"))
        }
        for dark in [false, true] {
            for (name, words) in [("usual", nil), ("waiting", TextReader.patience), ("none", "No text was found in it.")] as [(String, String?)] {
                let panel = try XCTUnwrap(ScreenshotPanel(png("Hello, this is text"), name: "x"))
                if let words { panel.say(words) }
                let view = panel.contentView!
                view.setFrameSize(panel.frame.size)
                panel.contentView = nil
                try draw(view, name, dark: dark)
            }
        }
    }
}
