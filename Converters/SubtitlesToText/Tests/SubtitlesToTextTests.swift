import ConverterCore
import TestKit
import XCTest
@testable import SubtitlesToTextConverter

final class SubtitlesToTextTests: ConverterTestCase {
    override var converters: [any Converter] { SubtitlesToTextConverter.converters }

    private func text(_ srt: String, _ name: String = "a.srt") throws -> String {
        try String(contentsOf: convert(write(srt, name)), encoding: .utf8)
    }

    // `convert` also checks that the original stays byte-identical.
    func testKeepsOnlyTheWords() throws {
        let srt = """
        1
        00:00:01,000 --> 00:00:03,000
        <i>Welcome to the</i>
        {\\an8}garden. It was

        2
        00:00:03,100 --> 00:00:05,000 X1:10 X2:20
        <font color="#ffffff">planted in</font>

        3
        00:00:05,100 --> 00:00:06,000
        1984

        4
        00:00:06,100 --> 00:00:08,000
        by Tom &amp; Ana. I <3 it.

        5
        00:00:08,100 --> 00:00:10,000
        - Who?
        - Ana.

        6
        00:00:20,000 --> 00:00:22,000
        [birds singing]
        """
        let expected = "Welcome to the garden. It was planted in 1984 by Tom & Ana. I <3 it.\n- Who?\n- Ana.\n[birds singing]\n"
        XCTAssertEqual(try text(srt), expected)
        XCTAssertEqual(try text(srt.replacingOccurrences(of: "\n", with: "\r\n"), "windows.srt"), expected)
    }

    func testUntidyFiles() throws {
        XCTAssertEqual(try text("\u{FEFF}00:01.5 --> 00:02\nNo number.\n2\n0:00:03.000-->0:00:04.000\nNo gap.\n\n\nStill here."),
                       "No number.\nNo gap. Still here.\n")
    }

    func testWithoutSentenceEndsEachSubtitleIsALine() throws {
        XCTAssertEqual(try text(srt(["so today", "we look at", "bees"])), "so today\nwe look at\nbees\n")
    }

    func testLongPauseStartsANewLine() {
        let cues = [SRT.Cue(start: 0, end: 1, lines: ["And then"]), SRT.Cue(start: 9, end: 10, lines: ["it rained."])]
        XCTAssertEqual(SRT.lines(cues), ["And then", "it rained."])
    }

    func testScrollingCaptionsAreKeptOnce() throws {
        XCTAssertEqual(try text(srt(["one", "one\ntwo", "two", "two\nthree", "three\nfour"])), "one\ntwo\nthree\nfour\n")
        // Someone who repeats themselves is not scrolling.
        XCTAssertEqual(try text(srt(["No.", "No.", "Yes.", "Fine.", "Good."]), "b.srt"), "No.\nNo.\nYes.\nFine.\nGood.\n")
    }

    func testOtherLanguagesAndEncodings() throws {
        XCTAssertEqual(try text(srt(["今日は\n雨です。"])), "今日は雨です。\n")
        let french = srt(["Déjà vu à la fenêtre.", "Ça va très bien, merci."])
        for (name, encoding) in [("old.srt", String.Encoding.windowsCP1252), ("wide.srt", .utf16)] {
            let result = try convert(save(try XCTUnwrap(french.data(using: encoding)), name))
            XCTAssertEqual(try String(contentsOf: result, encoding: .utf8), "Déjà vu à la fenêtre.\nÇa va très bien, merci.\n")
        }
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.txt")
        XCTAssertEqual(try convert(write(srt(["Hello."]), "a.srt")).lastPathComponent, "a 2.txt")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        expectFailure(.empty, try save(Data(), "empty.srt"))
        expectFailure(.empty, try write("\n \n", "blank.srt"))
        expectFailure(.damaged, try save(Data([1, 0, 2, 0, 0, 7]), "binary.srt"))
        expectFailure(.noSubtitles, try write("Just a letter.", "letter.srt"))
        expectFailure(.noWords, try write(srt(["<i></i>"]), "silent.srt"))
        XCTAssertEqual(try names, ["binary.srt", "blank.srt", "empty.srt", "letter.srt", "silent.srt"])
    }

    func testLongFileIsQuick() throws {
        let long = srt((0..<20_000).map { "Sentence \($0) goes\nover two lines." })
        XCTAssertEqual(try text(long).split(separator: "\n").count, 20_000)
    }

    private func srt(_ texts: [String]) -> String {
        texts.enumerated().map { index, text in
            func clock(_ s: Int) -> String { String(format: "%02d:%02d:%02d,000", s / 3600, s / 60 % 60, s % 60) }
            return "\(index + 1)\n\(clock(index)) --> \(clock(index + 1))\n\(text)\n"
        }.joined(separator: "\n")
    }
}
