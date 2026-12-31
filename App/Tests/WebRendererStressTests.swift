import ConverterCore
import XCTest
@testable import WebPDF

/// macOS reports that a page has been printed on a thread of its own, which once met stop() on the main thread and crashed.
final class WebRendererStressTests: XCTestCase {
    private let page = "<h1>Title</h1>" + String(repeating: "<p>Some words in a paragraph.</p>", count: 60)

    /// Each limit in turn; returns how many pages were made. Limits this short stop it while loading, printing or finishing.
    private func render(_ limits: [TimeInterval]) -> (made: Int, late: Int, failed: Int) {
        let counts = NSLock(), finished = expectation(description: "All stopped"), page = page
        var made = 0, late = 0, failed = 0
        DispatchQueue.global().async {
            DispatchQueue.concurrentPerform(iterations: limits.count) { index in
                let result = Result { try WebRenderer.pdf(page, folder: nil, job: Job(), timeout: limits[index]) }
                counts.lock()
                defer { counts.unlock() }
                switch result {
                case .success: made += 1
                case .failure(let error): if "\(error)" == "\(ConversionError.timedOut)" { late += 1 } else { failed += 1 }
                }
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 100)
        // Reports that arrive after stop() must find nothing to break.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(WebRenderer.wentToPrinter, "once, a page stopped at the wrong moment went to the printer")
        return (made, late, failed)
    }

    func testManyAtOnce() {
        let result = render(Array(repeating: 90, count: 60))
        XCTAssertEqual(result.made, 60)
    }

    func testLeavesNothingBehind() throws {
        func folders() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("whirlet-work-\(getpid())-") } }
        let before = try folders()
        // Gone at once, not only when macOS lets go of the page: quitting right after a conversion would leave it behind.
        let page = page, finished = expectation(description: "Made")
        var after: [String]?
        DispatchQueue.global().async {
            if (try? WebRenderer.pdf(page, folder: nil, job: Job())) != nil { after = try? folders() }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 100)
        XCTAssertEqual(after, before)
        XCTAssertEqual(render([90, 90, 0.1, 0.2]).failed, 0)
        XCTAssertEqual(try folders(), before)
    }

    func testStoppingAtAnyMoment() {
        let result = render((0..<150).map { Double($0 % 50) * 0.008 })
        XCTAssertGreaterThan(result.late, 10)
        XCTAssertEqual(result.failed, 0)
    }
}
