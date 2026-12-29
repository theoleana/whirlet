import AppKit
import XCTest
@testable import ConverterCore
@testable import FileConverter

final class WorkingMessageTests: XCTestCase {
    /// The panel is fully transparent here, so nothing appears on the owner's screen.
    private func panel(patience: TimeInterval = 60, onStop: @escaping () -> Void = {}) -> MessagePanel {
        _ = NSApplication.shared
        let panel = MessagePanel()
        panel.alphaValue = 0
        panel.showWorking("Working on 1 file…", near: .zero, patience: patience, onStop: onStop)
        return panel
    }

    func testSaysSoWhenWorkTakesLonger() throws {
        let panel = panel(patience: 0.05), view = try XCTUnwrap(panel.working)
        XCTAssertEqual(view.title.stringValue, "Working on 1 file…")
        XCTAssertTrue(view.bar.isIndeterminate)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(view.detail.stringValue.contains("Still working"))
        view.hide.performClick(nil)
        XCTAssertFalse(panel.isVisible)
        view.show(JobProgress(file: 1, files: 1, fraction: 0.5, text: nil))
        XCTAssertFalse(panel.isVisible, "a hidden message must stay away")
    }

    func testProgressAndCancel() throws {
        var stopped = 0
        let panel = panel { stopped += 1 }, view = try XCTUnwrap(panel.working)
        view.show(JobProgress(file: 2, files: 3, fraction: 0.5, text: "Making the video smaller"))
        XCTAssertEqual(view.title.stringValue, "Working on file 2 of 3…")
        XCTAssertEqual(view.detail.stringValue, "Making the video smaller")
        XCTAssertFalse(view.bar.isIndeterminate)
        XCTAssertEqual(view.bar.doubleValue, 0.5)
        XCTAssertTrue(view.stop.acceptsFirstMouse(for: nil), "one click must do, as the app isn't active")
        view.stop.performClick(nil)
        view.show(JobProgress(file: 2, files: 3, fraction: 0.6, text: nil))
        XCTAssertEqual(view.title.stringValue, "Stopping…")
        XCTAssertEqual(stopped, 1)
        panel.show(Feedback(title: "Stopped"), symbol: "xmark.circle.fill", near: .zero, for: 1)
        XCTAssertNil(panel.working)
        panel.orderOut(nil)
    }

    func testTheRingRestsWhenItCannotBeSeenOrHasANumber() throws {
        let panel = panel(), ring = try XCTUnwrap(panel.working?.bar)
        ring.doubleValue = 0.4
        ring.isIndeterminate = false
        XCTAssertFalse(ring.isTicking)
        panel.orderOut(nil)
        ring.isIndeterminate = true
        XCTAssertFalse(ring.isTicking, "nothing may keep running out of sight")
        XCTAssertFalse(ProgressRing(frame: .zero).isTicking)
    }
}
