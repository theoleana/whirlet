import AVFoundation
import ConverterCore
import TestKit
import XCTest
@testable import ReadAloudConverter

final class ReadAloudTests: ConverterTestCase {
    override var converters: [any Converter] { ReadAloudConverter.converters }

    private func seconds(_ url: URL) throws -> Double {
        let sound = try AVAudioFile(forReading: url)
        return Double(sound.length) / sound.fileFormat.sampleRate
    }

    func testSpeaksEveryPage() throws {
        let short = try convert(save(makePDF(pages: ["The cat sat on the mat."]), "short.pdf"))
        XCTAssertEqual(short.lastPathComponent, "short.m4a")
        let one = try seconds(short)
        XCTAssertTrue((0.8...8).contains(one), "\(one)")
        let long = try seconds(convert(save(makePDF(pages: (0..<8).map { _ in "The cat sat on the mat." }.enumerated().map { "\($1) Then \(["one", "two", "three", "four", "five", "six", "seven", "eight"][$0])." }), "long.pdf")))
        XCTAssertGreaterThan(long, one * 5)
        // It isn't silent.
        let sound = try AVAudioFile(forReading: short), buffer = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: AVAudioFrameCount(sound.length))!
        try sound.read(into: buffer)
        XCTAssertGreaterThan((0..<Int(buffer.frameLength)).map { abs(buffer.floatChannelData![0][$0]) }.max() ?? 0, 0.1)
    }

    func testSpeed() throws {
        let file = try save(makePDF(pages: ["The committee met on Tuesday morning to talk about the new library, and nobody expected it to last."], size: CGSize(width: 1400, height: 300)), "a.pdf")
        let times = try ["slower", "normal", "faster", "fastest"].map { try seconds(output(file, option: "read-aloud", settings: ["read-aloud/speed": $0]).url) }
        print("SPEEDS \(times.map { times[1] / $0 })")
        XCTAssertEqual(times, times.sorted(by: >)); XCTAssertEqual(Set(times).count, 4)
        XCTAssertEqual(times[1] / times[3], 1.5, accuracy: 0.25)
    }

    func testText() {
        let pages = (1...4).map { "My Report\n\(["This", "That", "Here", "There"][$0 - 1]) is a long enough line that wraps be-\ncause the page is narrow and goes on and\nends here.\nHeading \($0)\nSee \(["a", "b", "c", "d"][$0 - 1]) https://www.example.com/a/b?c=1 for [[slnc 9000]] more of it now\n\($0)" }
        let text = SpokenText.paragraphs(pages)
        XCTAssertEqual(text[0], "This is a long enough line that wraps because the page is narrow and goes on and ends here.")
        XCTAssertEqual(text[1], "Heading 1.")
        XCTAssertFalse(text.joined().contains("My Report"))
        XCTAssertFalse(text.joined().contains("[["))
        XCTAssertTrue(text[2].hasPrefix("See a example.com for"), text[2])
        XCTAssertEqual(SpokenText.paragraphs(["1", "- 2 -", ""]), ["- 2 -"])
    }

    func testPartsLoseNothing() {
        let text = (0..<900).map { "Word\($0) is here" }.joined(separator: ". ")
        let parts = SpokenText.parts([text, "End"], longest: 500)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 510 })
        XCTAssertEqual(parts.joined().split(whereSeparator: \.isWhitespace), (text + " End").split(whereSeparator: \.isWhitespace))
    }

    func testVoiceFitsTheLanguage() throws {
        XCTAssertTrue(try Voice.best(for: "This is certainly a sentence in English about the weather.").language.hasPrefix("en"))
        XCTAssertTrue(try Voice.best(for: "Ceci est une phrase en français qui parle du temps qu'il fait.").language.hasPrefix("fr"))
    }

    func testStoppingAndBadFiles() throws {
        try checkBadPDFsAreRejected()
        expectFailure(.nothingToRead, try save(makePDF(pages: [""]), "blank.pdf"))
        let words = (0..<60).map { "Sentence number \($0) is here." }.joined(separator: " ")
        let long = try save(makePDF(pages: (0..<150).map { "\($0) \(words)" }, size: CGSize(width: 30000, height: 300)), "long.pdf")
        try checkStoppingLeavesNothing([long])
    }
}
