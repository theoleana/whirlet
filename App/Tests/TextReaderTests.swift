import ConverterCore
import ConverterRegistry
import XCTest
@testable import FileConverter
@testable import TextReading

final class TextReaderTests: XCTestCase {
    func testEverySampleIsRead() throws {
        for words in TextReader.samples {
            let found = try TextReader.read(XCTUnwrap(TextReader.picture(words))).compactMap { $0.topCandidates(1).first?.string }
            XCTAssertFalse(found.isEmpty, words)
        }
        XCTAssertNotNil(TextReader.lastUse)
        let done = expectation(description: "prepared")
        TextReader.prepare { XCTAssertTrue($0); done.fulfill() }
        wait(for: [done], timeout: 120)
    }

    func testStopAnswersAtOnce() throws {
        let picture = try XCTUnwrap(TextReader.picture("Hello")), start = Date()
        XCTAssertThrowsError(try TextReader.read(picture, isStopped: { true })) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        // Stopped while others are being read.
        TextReader.prepare { _ in }
        XCTAssertThrowsError(try TextReader.read(picture, isStopped: { Date().timeIntervalSince(start) > 0.001 })) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testPreparesOnceAndOnlyForThoseWhoUseIt() throws {
        let suite = "FileConverterTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite)), settings = AppSettings(defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(TextReaderCare.isDue(settings, "1"))
        settings.uses = ["text": 1]  // From a version that didn't store it.
        XCTAssertTrue(TextReaderCare.isDue(settings, "1"))
        settings.uses = [:]
        XCTAssertFalse(TextReaderCare.isDue(settings, "1"))
        settings.readsText = true
        XCTAssertTrue(TextReaderCare.isDue(settings, "1"))
        settings.textReaderReadyFor = "1"
        XCTAssertFalse(TextReaderCare.isDue(settings, "1"))
        XCTAssertTrue(TextReaderCare.isDue(settings, "2"), "after an update")
    }

    /// A photo must not wait for a recording, although both make "Text".
    func testPhotosAndRecordingsHaveSeparateWorkers() {
        let catalog = Catalog(ConverterRegistry.allConverters)
        func workers(_ names: String...) -> Set<String> { catalog.workers(for: .text, files: names.map { URL(fileURLWithPath: "/x/\($0)") }) }
        XCTAssertEqual(workers("a.png", "b.heic"), ["photo-to-text"])
        XCTAssertTrue(workers("a.pdf").isDisjoint(with: workers("a.png")))
        XCTAssertEqual(workers("a.png", "a.pdf"), workers("a.png").union(workers("a.pdf")))
        XCTAssertTrue(workers("a.png", "what.xyz").isSuperset(of: workers("a.pdf", "a.png")), "in doubt, all of them")
    }
}
