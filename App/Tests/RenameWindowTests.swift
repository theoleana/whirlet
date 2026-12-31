import AppKit
@testable import ConverterCore
import XCTest
@testable import FileConverter

final class RenameWindowTests: XCTestCase {
    private var root: URL!
    private var answers: [[RenameBatch.Row]?] = []

    override func setUpWithError() throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RenameWindow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func window(_ names: [String]) throws -> RenameWindow {
        let files = names.map { root.appendingPathComponent($0) }
        try files.forEach { try Data().write(to: $0) }
        return RenameWindow(RenameBatch(files)) { _, rows in self.answers.append(rows) }
    }

    private func type(_ text: String, into field: NSTextField, of window: RenameWindow) {
        field.stringValue = text
        window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }

    func testShowsTheNamesFirst() throws {
        try Data().write(to: root.appendingPathComponent("Lecture 9.pdf"))
        let window = try window(["b.pdf", "a.pdf"])
        XCTAssertFalse(window.action.isEnabled, "no name yet")
        XCTAssertEqual(window.rows.map(\.newTitle), ["a.pdf", "b.pdf"])
        type("Lecture", into: window.name, of: window)
        XCTAssertEqual(window.rows.map(\.newTitle), ["Lecture 1.pdf", "Lecture 2.pdf"])
        XCTAssertTrue(window.action.isEnabled)
        type("8", into: window.start, of: window)
        XCTAssertFalse(window.action.isEnabled)
        XCTAssertEqual(window.problem.stringValue, "Lecture 9.pdf: that name is already used in this folder.")
        type("x", into: window.start, of: window)
        XCTAssertFalse(window.action.isEnabled)
        type("3", into: window.start, of: window)
        window.order.selectItem(at: 0)
        window.action.performClick(nil)
        XCTAssertEqual(answers.count, 1)
        XCTAssertEqual(answers[0]?.map(\.newTitle), ["Lecture 3.pdf", "Lecture 4.pdf"])
        window.panel.close()
        XCTAssertEqual(answers.count, 1, "only one answer")
    }

    func testOneFileAndCancel() throws {
        let window = try window(["Draft.pdf"])
        XCTAssertEqual(window.name.stringValue, "Draft")
        XCTAssertNil(window.start.superview)
        XCTAssertFalse(window.action.isEnabled, "still the same name")
        type("a:b", into: window.name, of: window)
        XCTAssertFalse(window.action.isEnabled)
        type("Final", into: window.name, of: window)
        XCTAssertTrue(window.action.isEnabled)
        window.panel.close()
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Draft.pdf").path))
    }

    /// Runs only with SNAPSHOT_DIR set.
    func testPictures() throws {
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("no SNAPSHOT_DIR") }
        try Data().write(to: root.appendingPathComponent("Lecture 12.pdf"))
        let batch = try window((1...12).map { "scan_2026-10-\($0) from the big lecture hall.pdf" }), one = try window(["Draft.pdf"])
        type("Lecture", into: batch.name, of: batch)
        type("Essay", into: one.name, of: one)
        for (name, window) in [("batch", batch), ("one", one)] {
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                window.panel.appearance = NSAppearance(named: look)
                let view = try XCTUnwrap(window.panel.contentView)
                view.layoutSubtreeIfNeeded()
                let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: picture)
                try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(folder)/rename-\(name)-\(look == .aqua ? "light" : "dark").png"))
            }
        }
    }
}
