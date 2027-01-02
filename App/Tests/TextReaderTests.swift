import ConverterCore
import ConverterRegistry
import Vision
import XCTest
@testable import FileConverter
@testable import TextReading

final class TextReaderTests: XCTestCase {
    func testEverySampleIsRead() throws {
        for words in TextReader.samples {
            let found = try TextReader.read(XCTUnwrap(TextReader.picture(words))).map(\.text)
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
        let ended = expectation(description: "prepared")
        TextReader.prepare { _ in ended.fulfill() }
        XCTAssertThrowsError(try TextReader.read(picture, isStopped: { Date().timeIntervalSince(start) > 0.001 })) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        wait(for: [ended], timeout: 120)  // The next test would have to wait for it.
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

    /// The app itself, which the tests are built beside.
    private var program: URL { Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("FileConverter") }

    private func page(_ lines: [String]) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1500, height: 100 * lines.count + 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1500, height: 2000))
        for (place, line) in lines.enumerated() {
            context.textPosition = CGPoint(x: 40, y: 70 + 100 * place)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 44)])), context)
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// The helper finds the same as this program, and does several pictures in a row.
    func testHelperReadsTheSame() throws {
        let helper = try ReadingHelper(program), pictures = [try page(["Call 020 7946 0958 now", "Straße zum Café"]), try page(["Another page"]), try page([" "])]
        for (place, picture) in pictures.enumerated() {
            let wish = Recognizer.Wish(corrects: place == 0), lines = try XCTUnwrap(helper.read(picture, wish))
            XCTAssertEqual(lines.map(\.text), try Recognizer.read(picture, wish).map(\.text))
            XCTAssertEqual(lines.isEmpty, place == 2)
        }
        let line = try XCTUnwrap(helper.read(pictures[1], .init())?.first), range = try XCTUnwrap(line.text.range(of: "page"))
        let whole = line.corners.box, word = try XCTUnwrap(line.corners(of: range)).box
        XCTAssertGreaterThan(word.minX, whole.midX - 0.02)
        XCTAssertEqual(word.maxX, whole.maxX, accuracy: 0.02)
        helper.close()
    }

    /// Positions of words and of parts of them are those that macOS gives.
    func testPositionsAreThoseOfMacOS() throws {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        _ = try Recognizer.read(page(["Ready"]), .init())
        try VNImageRequestHandler(cgImage: page(["Call 020 7946 0958 now", "Straße zum Café, naïve"])).perform([request])
        let found = try XCTUnwrap(request.results)
        XCTAssertEqual(found.count, 2)
        for observation in found {
            let line = try XCTUnwrap(TextLine(observation)), best = try XCTUnwrap(observation.topCandidates(1).first), places = Array(best.string.indices)
            for first in places.indices { for last in first..<places.count where !best.string[places[first]].isWhitespace && !best.string[places[last]].isWhitespace {
                let range = places[first]..<best.string.index(after: places[last])
                let theirs = try XCTUnwrap(best.boundingBox(for: range)).boundingBox, ours = try XCTUnwrap(line.corners(of: range)).box
                XCTAssertLessThan(max(abs(theirs.minX - ours.minX), abs(theirs.maxX - ours.maxX), abs(theirs.minY - ours.minY), abs(theirs.maxY - ours.maxY)), 0.005, String(best.string[range]))
            } }
            XCTAssertNil(line.corners(of: best.string.startIndex..<best.string.startIndex))
        }
    }

    /// Black out covers this box. Numbers in Arabic and Hebrew can be read in another order than they stand in.
    func testBoxesCoverWhatMacOSFinds() throws {
        var checked = 0
        for words in ["الهاتف 050 123 4567 شكرا", "الاسم محمد 4111 1111 1111 1111 الرياض", "Call 020 7946 0958 now"] {
            let picture = try XCTUnwrap(TextReader.picture(words)), request = VNRecognizeTextRequest()
            (request.usesLanguageCorrection, request.automaticallyDetectsLanguage) = (false, true)
            _ = try Recognizer.read(picture, .init(corrects: false))
            try VNImageRequestHandler(cgImage: picture).perform([request])
            for observation in request.results ?? [] {
                let line = try XCTUnwrap(TextLine(observation)), best = try XCTUnwrap(observation.topCandidates(1).first), places = Array(best.string.indices)
                for first in places.indices { for last in first..<places.count where !best.string[places[first]].isWhitespace && !best.string[places[last]].isWhitespace {
                    let range = places[first]..<best.string.index(after: places[last])
                    let theirs = try XCTUnwrap(best.boundingBox(for: range)).boundingBox, ours = try XCTUnwrap(line.box(of: range))
                    XCTAssertTrue(ours.insetBy(dx: -0.007, dy: -0.007).contains(theirs), String(best.string[range]))
                    checked += 1
                } }
            }
        }
        XCTAssertGreaterThan(checked, 100)
    }

    private func helpers() throws -> [Int32] {
        let list = Process(), output = Pipe()
        (list.executableURL, list.arguments, list.standardOutput) = (URL(fileURLWithPath: "/usr/bin/pgrep"), ["-P", "\(getpid())", "-f", "read-text"], output)
        try list.run()
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").compactMap { Int32($0) }
    }

    /// Through the helper, which quits by itself. If it is ended from outside, another one takes over.
    func testHelperComesAndGoes() throws {
        TextReader.program = program
        defer { TextReader.program = nil }
        let picture = try page(["Come and go"])
        XCTAssertEqual(try TextReader.read(picture).map(\.text), ["Come and go"])
        let first = try helpers()
        XCTAssertEqual(first.count, 1)
        first.forEach { kill($0, SIGKILL) }
        XCTAssertEqual(try TextReader.read(picture).map(\.text), ["Come and go"])
        XCTAssertEqual(try TextReader.read(picture).map(\.text), ["Come and go"], "the same helper again")
        let second = try helpers()
        XCTAssertEqual(second.count, 1)
        XCTAssertNotEqual(first, second)
        Thread.sleep(forTimeInterval: TextReader.rest + 1.5)
        XCTAssertEqual(try helpers(), [])
        TextReader.program = URL(fileURLWithPath: "/does/not/exist")
        XCTAssertEqual(try TextReader.read(picture).map(\.text), ["Come and go"], "without a helper, here")
    }

    /// It stands still without ending. Then it is replaced, and the one who waits still gets the words.
    func testFrozenHelperIsReplaced() throws {
        TextReader.program = program
        let usual = ReadingHelper.patience
        defer { (TextReader.program, ReadingHelper.patience) = (nil, usual) }
        let picture = try page(["Wake up"])
        XCTAssertEqual(try TextReader.read(picture).map(\.text), ["Wake up"])
        let frozen = try helpers()
        XCTAssertEqual(frozen.count, 1)
        frozen.forEach { kill($0, SIGSTOP) }
        ReadingHelper.patience = 10  // Enough for the next one to start and read.
        let start = Date()
        XCTAssertEqual(try TextReader.read(picture).map(\.text), ["Wake up"])
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 8, "it really was frozen")
        XCTAssertNotEqual(try helpers(), frozen)
    }

    /// The real thing: the helper ends in the middle of it, and reading works again afterwards.
    func testStoppingRealPreparation() throws {
        TextReader.program = program
        defer { TextReader.program = nil }
        let ended = expectation(description: "stopped"), start = Date()
        TextReader.prepare { XCTAssertFalse($0); ended.fulfill() }
        Thread.sleep(forTimeInterval: 0.05)
        TextReader.stopPreparing()
        wait(for: [ended], timeout: 5)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertEqual(try TextReader.read(page(["After that"])).map(\.text), ["After that"])
    }

    func testPreparingStopsWhenUnplugged() throws {
        let suite = "FileConverterTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite)), settings = AppSettings(defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        settings.readsText = true
        let care = TextReaderCare(settings, version: "1")
        var saves = true, begun = 0, stopped = 0, finish: (Bool) -> Void = { _ in }
        care.savesPower = { saves }
        care.lastUse = { nil }
        care.prepare = { finish = $0; begun += 1 }
        care.stopPreparing = { stopped += 1; finish(false) }
        func settle(_ seconds: Double = 0.3) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        care.check(after: 0); settle()
        XCTAssertEqual(begun, 0, "on battery")
        saves = false
        care.check(after: 0); settle()
        XCTAssertEqual(begun, 1)
        care.powerChanged()
        XCTAssertEqual(stopped, 0, "still plugged in")
        saves = true
        care.powerChanged(); settle()
        XCTAssertEqual(stopped, 1)
        XCTAssertFalse(care.isPreparing)
        XCTAssertTrue(TextReaderCare.isDue(settings, "1"))
        saves = false
        care.check(after: 0); settle()
        finish(true); settle()
        XCTAssertEqual(begun, 2)
        XCTAssertFalse(TextReaderCare.isDue(settings, "1"))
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
