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
            self.answers.append(answer?.reveal())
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
}
