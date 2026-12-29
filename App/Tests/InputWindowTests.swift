import AppKit
@testable import ConverterCore
import XCTest
@testable import FileConverter

final class InputWindowTests: XCTestCase {
    private var answers: [String?] = []

    private func window(confirm: Bool, check: @escaping @Sendable (Secret) -> String? = { _ in nil }) -> InputWindow {
        _ = NSApplication.shared
        answers = []
        return InputWindow(.password(title: "Add a password", hint: "You will need it to open the PDF.", confirm: confirm, button: "Add", check: check)) { _, answer in
            if case .password(let secret) = answer { self.answers.append(secret.reveal()) } else { self.answers.append(nil) }
        }
    }

    private func type(_ first: String, _ second: String = "", into window: InputWindow) {
        window.first.stringValue = first
        window.second.stringValue = second
        window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }

    private func wait(until done: () -> Bool) {
        let limit = Date().addingTimeInterval(5)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done())
    }

    func testAnswer() {
        let one = window(confirm: false)
        XCTAssertNil(one.second.superview)
        XCTAssertFalse(one.action.isEnabled)
        type("tiger-42", into: one)
        XCTAssertTrue(one.action.isEnabled)
        one.action.performClick(nil)
        wait { !answers.isEmpty }
        XCTAssertEqual(answers, ["tiger-42"])
        XCTAssertEqual(one.first.stringValue, "", "the field must be emptied")
        one.panel.close()
        XCTAssertEqual(answers.count, 1, "only one answer")
    }

    /// Nothing is downloaded without a click on Download.
    func testAskingBeforeADownload() {
        for agree in [true, false] {
            _ = NSApplication.shared
            var given: [Bool] = []
            let window = InputWindow(.downloads([.pandoc, .libreOffice])) { _, answer in
                if case .agreed = answer { given.append(true) } else { given.append(false) }
            }
            XCTAssertTrue(window.action.isEnabled)
            XCTAssertEqual(window.action.title, "Download")
            XCTAssertNil(window.first.superview, "nothing to type")
            if agree { window.action.performClick(nil) } else { window.panel.close() }
            wait { !given.isEmpty }
            XCTAssertEqual(given, [agree])
        }
    }

    func testConfirmation() {
        let two = window(confirm: true)
        type("tiger-42", "tiger-4", into: two)
        XCTAssertFalse(two.action.isEnabled)
        XCTAssertEqual(two.problem.stringValue, "The passwords don't match.")
        type("tiger-42", "tiger-42", into: two)
        XCTAssertTrue(two.action.isEnabled)
        XCTAssertEqual(two.problem.stringValue, "")
    }

    func testWrongPasswordCanBeTriedAgain() {
        let one = window(confirm: false) { $0.reveal() == "right-42" ? nil : "That password isn't right." }
        type("wrong-42", into: one)
        one.action.performClick(nil)
        wait { !one.problem.stringValue.isEmpty }
        XCTAssertEqual(one.problem.stringValue, "That password isn't right.")
        XCTAssertTrue(answers.isEmpty)
        type("right-42", into: one)
        XCTAssertEqual(one.problem.stringValue, "")
        one.action.performClick(nil)
        wait { !answers.isEmpty }
        XCTAssertEqual(answers, ["right-42"])
    }

    func testCancelWhileCheckingWins() {
        let gate = DispatchSemaphore(value: 0)
        let one = window(confirm: false) { _ in gate.wait(); return nil }
        type("tiger-42", into: one)
        one.action.performClick(nil)
        XCTAssertFalse(one.action.isEnabled)
        one.panel.close()
        gate.signal()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(answers, [nil])
    }

    func testClosingTheWindowCancels() {
        let one = window(confirm: false)
        type("tiger-42", into: one)
        one.panel.close()
        XCTAssertEqual(answers, [nil])
    }

    func testSizeLimit() {
        _ = NSApplication.shared
        var limits: [Int?] = []
        let window = InputWindow(.sizeLimit { $0 < 3_000_000 ? "It can't get below 3 MB." : nil }) { _, answer in
            if case .sizeLimit(let bytes) = answer { limits.append(bytes) } else { limits.append(nil) }
        }
        func type(_ text: String) {
            window.amount.stringValue = text
            window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        XCTAssertEqual([window.amount.stringValue, window.presets.label(forSegment: 1)], ["10", "10 MB"])
        XCTAssertEqual(window.presets.selectedSegment, 1)
        XCTAssertTrue(window.action.isEnabled)
        window.presets.selectedSegment = 2
        _ = window.presets.target?.perform(window.presets.action)
        XCTAssertEqual(window.amount.stringValue, "25")
        type("abc")
        XCTAssertFalse(window.action.isEnabled)
        XCTAssertFalse(window.problem.stringValue.isEmpty)
        type("2")
        XCTAssertEqual(window.presets.selectedSegment, -1)
        window.action.performClick(nil)
        wait { !window.problem.stringValue.isEmpty }
        XCTAssertEqual(window.problem.stringValue, "It can't get below 3 MB.")
        type("7,5 MB")
        window.action.performClick(nil)
        wait { !limits.isEmpty }
        XCTAssertEqual(limits, [7_500_000])
    }

    func testText() {
        _ = NSApplication.shared
        var texts: [String?] = []
        let window = InputWindow(.text(title: "Add a watermark", placeholder: "Such as Draft", suggested: "Confidential") { $0 == "no" ? "Not that." : nil }) { _, answer in
            if case .text(let text) = answer { texts.append(text) } else { texts.append(nil) }
        }
        func type(_ text: String) {
            window.line.stringValue = text
            window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        XCTAssertNil(window.first.superview)
        XCTAssertEqual(window.line.stringValue, "Confidential")
        XCTAssertTrue(window.action.isEnabled)
        type("  ")
        XCTAssertFalse(window.action.isEnabled)
        XCTAssertEqual(window.problem.stringValue, "")
        type(String(repeating: "x", count: 201))
        XCTAssertFalse(window.action.isEnabled)
        XCTAssertEqual(window.problem.stringValue, "Use at most 200 characters. This is 201.")
        type("no")
        window.action.performClick(nil)
        wait { !window.problem.stringValue.isEmpty }
        XCTAssertEqual(window.problem.stringValue, "Not that.")
        type(" Draft 2 ")
        window.action.performClick(nil)
        wait { !texts.isEmpty }
        XCTAssertEqual(texts, ["Draft 2"])
    }

    func testTimeRange() {
        _ = NSApplication.shared
        var ranges: [TimeRange?] = []
        let window = InputWindow(.timeRange(title: "Trim", length: 75.46) { $0.start == 5 ? "Not from 5." : nil }) { _, answer in
            if case .timeRange(let range) = answer { ranges.append(range) } else { ranges.append(nil) }
        }
        func type(_ from: String, _ to: String) {
            window.from.stringValue = from
            window.to.stringValue = to
            window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        XCTAssertFalse(window.action.isEnabled)
        XCTAssertEqual([window.lengths.stringValue, window.problem.stringValue], ["Length: 1:15.4.", ""])
        type("1:75", "")
        XCTAssertFalse(window.action.isEnabled)
        XCTAssertEqual(window.problem.stringValue, "After a colon, use 0 to 59, such as 1:30.")
        type("0:12", "")
        XCTAssertEqual(window.lengths.stringValue, "Length: 1:15.4. Keeps 1:03.4.")
        type("5", "")
        window.action.performClick(nil)
        wait { !window.problem.stringValue.isEmpty }
        type("", "0:42,5")
        window.action.performClick(nil)
        wait { !ranges.isEmpty }
        XCTAssertEqual(ranges, [TimeRange(start: 0, end: 42.5)])
    }

    func testChoice() {
        _ = NSApplication.shared
        var ids: [String?] = []
        func window(_ suggested: String?) -> InputWindow {
            InputWindow(.choice(title: "Join", choices: ["row", "column", "grid"].map { Choice(id: $0, title: $0, symbol: "photo") }, suggested: suggested)) { _, answer in
                if case .choice(let id) = answer { ids.append(id) } else { ids.append(nil) }
            }
        }
        func arrow(_ key: Int, _ code: UInt16, _ window: InputWindow) {
            let text = String(UnicodeScalar(key)!)
            window.panel.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: 0, context: nil,
                                                        characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
        }
        let one = window("column")
        XCTAssertEqual(one.radios.map(\.state), [.off, .on, .off])
        for _ in 0..<3 { arrow(NSDownArrowFunctionKey, 125, one) }
        XCTAssertEqual(one.radios.map(\.state), [.off, .off, .on])
        one.radios[0].performClick(nil)
        XCTAssertEqual(one.radios.map(\.state), [.on, .off, .off])
        arrow(NSRightArrowFunctionKey, 124, one)
        one.action.performClick(nil)
        wait { !ids.isEmpty }
        window(nil).action.performClick(nil)
        let last = window(nil)
        XCTAssertEqual(last.radios[0].state, .on)
        last.panel.close()
        XCTAssertEqual(ids, ["column", nil])
    }

    func testPictureSize() {
        _ = NSApplication.shared
        var sizes: [PictureSize?] = []
        let presets = [SizePreset(title: "Portrait", width: 1080, height: 1350), SizePreset(title: "Story", width: 1080, height: 1920), SizePreset(title: "Reel", width: 1080, height: 1920)]
        let window = InputWindow(.pictureSize(presets: presets, original: (4032, 3024)) { $0.width == 13 ? "Not 13." : nil }) { _, answer in
            if case .pictureSize(let size) = answer { sizes.append(size) } else { sizes.append(nil) }
        }
        func type(_ width: String, _ height: String) {
            (window.width.stringValue, window.height.stringValue) = (width, height)
            window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        XCTAssertFalse(window.action.isEnabled)
        XCTAssertFalse(window.fit.isEnabled)
        window.sizes.selectItem(at: 3)
        _ = window.sizes.target?.perform(window.sizes.action)
        XCTAssertEqual([window.width.stringValue, window.height.stringValue], ["1080", "1920"])
        XCTAssertEqual(window.sizes.indexOfSelectedItem, 3, "not the other one of the same size")
        XCTAssertTrue(window.fit.isEnabled)
        type("1080", "1350")
        XCTAssertEqual(window.sizes.indexOfSelectedItem, 1)
        type("20001", "")
        XCTAssertEqual(window.problem.stringValue, "Use 1 to 20000 pixels.")
        XCTAssertFalse(window.action.isEnabled)
        type("13", "")
        XCTAssertEqual(window.sizes.indexOfSelectedItem, 0)
        window.action.performClick(nil)
        wait { !window.problem.stringValue.isEmpty }
        XCTAssertFalse(window.fit.isEnabled, "one side keeps the shape")
        type("500", "400")
        window.fit.selectedSegment = 1
        window.action.performClick(nil)
        wait { !sizes.isEmpty }
        XCTAssertEqual(sizes, [PictureSize(width: 500, height: 400, fit: .border)])
    }

    func testOptionalPassword() {
        _ = NSApplication.shared
        var answers: [String?] = []
        let window = InputWindow(.password(title: "Zip", confirm: true, button: "Zip", optional: true) { _ in "Wrong" }) { _, answer in
            if case .password(let secret) = answer { answers.append(secret.reveal()) } else { answers.append(nil) }
        }
        XCTAssertTrue(window.action.isEnabled)
        type("a", "", into: window)
        XCTAssertFalse(window.action.isEnabled)
        type("", "", into: window)
        window.action.performClick(nil)
        wait { !answers.isEmpty }
        XCTAssertEqual(answers, [""], "nothing to check")
    }
}
