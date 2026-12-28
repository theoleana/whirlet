import AppKit
import XCTest
@testable import FileConverter

final class WorkingMessageTests: XCTestCase {
    private func views(_ root: NSView?) -> [NSView] { root.map { [$0] + $0.subviews.flatMap { views($0) } } ?? [] }
    private func texts(_ panel: NSPanel) -> String { views(panel.contentView).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "|") }

    /// The panel is fully transparent here, so nothing appears on the owner's screen.
    func testSaysSoWhenWorkTakesLonger() {
        _ = NSApplication.shared
        let panel = MessagePanel()
        panel.alphaValue = 0
        panel.showWorking("Working on 1 file…", near: .zero, patience: 0.05)
        XCTAssertEqual(texts(panel), "Working on 1 file…")
        XCTAssertTrue(views(panel.contentView).contains { $0 is NSProgressIndicator })
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(texts(panel).contains("Still working"))
        panel.showWorking("Working on 2 files…", near: .zero, patience: 0.05)
        panel.orderOut(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(panel.isVisible, "a dismissed message must stay away")
    }
}
