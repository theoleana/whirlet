import XCTest
@testable import ConverterCore

final class WorkLineTests: XCTestCase {
    func testOnlyTheSameConverterWaits() {
        let line = WorkLine()
        var started: [String] = []
        line.enter(["recording"]) { started.append("long recording") }
        line.enter(["photo"]) { started.append("photo") }
        line.enter(["photo", "pdf"]) { started.append("photo and pdf") }
        XCTAssertEqual(started, ["long recording", "photo"])
        // Its turn comes after the one that was there first, although nothing uses "pdf" now.
        line.enter(["pdf"]) { started.append("pdf") }
        line.leave(["recording"])
        XCTAssertEqual(started, ["long recording", "photo"])
        line.leave(["photo"])
        XCTAssertEqual(started, ["long recording", "photo", "photo and pdf"])
        line.leave(["photo", "pdf"])
        XCTAssertEqual(started.last, "pdf")
        line.leave(["pdf"])
        line.enter(["pdf"]) { started.append("again") }
        XCTAssertEqual(started.last, "again")
    }
}
