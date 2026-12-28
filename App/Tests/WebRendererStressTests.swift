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
        return (made, late, failed)
    }

    func testManyAtOnce() {
        let result = render(Array(repeating: 90, count: 60))
        XCTAssertEqual(result.made, 60)
    }

    func testStoppingAtAnyMoment() {
        let result = render((0..<150).map { Double($0 % 50) * 0.008 })
        XCTAssertGreaterThan(result.late, 10)
        XCTAssertEqual(result.failed, 0)
    }
}
