import ConverterCore
import TestKit
import XCTest
@testable import TranscriptConverter

final class TranscriptTests: ConverterTestCase {
    /// English, whatever language this Mac uses, because the samples are spoken in English.
    override var converters: [any Converter] { [Transcript(language: "en-GB"), Subtitles(language: "en-GB")] }

    private let words = "The library opens at nine on Monday. Please bring your student card and a bottle of water."

    /// Spoken by the Mac's own voice.
    private func spoken(_ text: String, _ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try tool("/usr/bin/say", ["-v", "Daniel", "-o", url.path, text])
        return url
    }

    private func ffmpeg(_ arguments: [String]) throws { try tool(Speech.ffmpeg.locate().path, ["-v", "error", "-y"] + arguments) }

    private func assertHeard(_ file: URL, line: UInt = #line) throws {
        let result = try convert(file)
        let text = try String(contentsOf: result, encoding: .utf8).lowercased()
        XCTAssertEqual(result.pathExtension, "txt")
        for word in ["library", "monday", "student card", "bottle of water"] { XCTAssertTrue(text.contains(word), "\(word) is missing from: \(text)", line: line) }
        XCTAssertFalse(text.contains("["), "a short recording needs no times")
    }

    func testWritesDownSpeechFromSoundAndVideo() throws {
        let aiff = try spoken(words, "memo.aiff")
        try assertHeard(aiff)
        for name in ["memo a.m4a", "memo b.mp3", "memo c.ogg"] {
            let copy = folder.appendingPathComponent(name)
            try ffmpeg(["-i", aiff.path, copy.path])
            try assertHeard(copy)
        }
        let video = folder.appendingPathComponent("lecture.mov")
        try ffmpeg(["-f", "lavfi", "-i", "color=size=320x180:rate=10", "-i", aiff.path, "-shortest", "-pix_fmt", "yuv420p", video.path])
        try assertHeard(video)
    }

    func testParagraphsAndTimes() {
        let short = [Speech.Passage(start: 0, end: 2, text: "Hello."), .init(start: 2.5, end: 4, text: " How are you?"), .init(start: 9, end: 10, text: " Next topic.")]
        XCTAssertEqual(Transcript.layOut(short), "Hello. How are you?\n\nNext topic.\n")
        let long = [Speech.Passage(start: 0, end: 2, text: "Start."), .init(start: 3725, end: 3730, text: " End.")]
        XCTAssertEqual(Transcript.layOut(long), "[0:00] Start.\n\n[1:02:05] End.\n")
        XCTAssertEqual(Transcript.layOut([]), "")
    }

    func testTranscriptAndSubtitleSettings() {
        let short = [Speech.Passage(start: 0, end: 2, text: "Hello."), .init(start: 9, end: 10, text: " Next topic.")], long = [Speech.Passage(start: 0, end: 2, text: "Start."), .init(start: 3725, end: 3730, text: " End.")]
        XCTAssertEqual(Transcript.layOut(short, times: "always"), "[0:00] Hello.\n\n[0:09] Next topic.\n")
        XCTAssertEqual(Transcript.layOut(long, times: "never"), "Start.\n\nEnd.\n")
        XCTAssertEqual(Transcript.layOut(long, times: "long"), Transcript.layOut(long))
        let many = (0..<60).map { Speech.Word(start: Double($0) * 0.2, end: Double($0) * 0.2 + 0.2, text: " word") }, cues = Subtitles.cues(many, line: 28)
        XCTAssertGreaterThan(cues.count, Subtitles.cues(many).count)
        let lines = Subtitles.srt(cues, line: 28).split(separator: "\n").filter { $0.contains("word") }
        XCTAssertTrue(lines.allSatisfy { $0.count <= 28 }, "\(lines)")
        XCTAssertEqual(lines.joined(separator: " ").components(separatedBy: "word").count, 61, "no word is lost")
    }

    func testSubtitles() throws {
        let sound = try spoken(words + " The gym is closed, but the swimming pool stays open until eight in the evening on weekdays.", "talk.aiff")
        let video = folder.appendingPathComponent("talk.mov")
        try ffmpeg(["-f", "lavfi", "-i", "color=size=320x180:rate=10", "-i", sound.path, "-shortest", "-pix_fmt", "yuv420p", video.path])
        let result = try convert(video, option: "subtitles")
        XCTAssertEqual(result.lastPathComponent, "talk.srt")
        let text = try String(contentsOf: result, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("1\n00:00:0"), text)
        XCTAssertTrue(text.replacingOccurrences(of: "\n", with: " ").contains("swimming pool"), text)
        let blocks = text.components(separatedBy: "\n\n")
        XCTAssertGreaterThanOrEqual(blocks.count, 3)
        for block in blocks {
            let lines = block.split(separator: "\n")
            XCTAssertTrue((3...4).contains(lines.count), block)
            XCTAssertTrue(lines.dropFirst(2).allSatisfy { $0.count <= 42 }, block)
        }
    }

    func testSubtitleTimes() {
        let words = [Speech.Word(start: 0.5, end: 0.8, text: "Hello"), .init(start: 0.8, end: 1, text: " there"), .init(start: 4, end: 4.2, text: " Next"), .init(start: 4.2, end: 4.5, text: " one.")]
        XCTAssertEqual(Subtitles.srt(Subtitles.cues(words)), "1\n00:00:00,500 --> 00:00:01,700\nHello there\n\n2\n00:00:04,000 --> 00:00:05,200\nNext one.\n")
        XCTAssertEqual(Subtitles.clock(3725.25), "01:02:05,250")
        let many = (0..<60).map { Speech.Word(start: Double($0) * 0.2, end: Double($0) * 0.2 + 0.2, text: " word") }
        let cues = Subtitles.cues(many)
        XCTAssertTrue(zip(cues, cues.dropFirst()).allSatisfy { $0.end <= $1.start })
        XCTAssertTrue(cues.allSatisfy { $0.end - $0.start <= 6.01 && Subtitles.wrapped($0.text) != nil })
    }

    func testNoSpeechOrSound() throws {
        let silence = folder.appendingPathComponent("silence.wav"), mute = folder.appendingPathComponent("mute.mp4")
        try ffmpeg(["-f", "lavfi", "-i", "anullsrc=r=16000:cl=mono", "-t", "3", silence.path])
        try ffmpeg(["-f", "lavfi", "-i", "color=size=64x64:duration=1", "-pix_fmt", "yuv420p", mute.path])
        expectFailure(.noSpeech, silence)
        expectFailure(.nothingToHear, mute)
    }

    func testUnknownLanguageIsExplained() throws {
        let file = try spoken("Hello there.", "a.aiff")
        XCTAssertThrowsError(try Transcript(language: "eo").convert(file, job: Job())) { XCTAssertEqual($0 as? ConversionError, .noSpeechModel("Esperanto")) }
    }

    func testBadFilesFailCleanly() throws {
        let junk = try write("not a recording", "junk.m4a"), empty = try save(Data(), "empty.m4a")
        // A playlist in disguise could make FFmpeg go online.
        let playlist = try write("#EXTM3U\n#EXTINF:1,\nhttps://example.com/a.ts\n", "playlist.mp4")
        let whole = folder.appendingPathComponent("whole.m4a")
        try ffmpeg(["-f", "lavfi", "-i", "sine=duration=3", whole.path])
        let data = try Data(contentsOf: whole), cut = try save(data.prefix(data.count / 2), "cut.m4a")
        let before = try names
        expectFailure(.damaged, junk)
        expectFailure(.damaged, playlist)
        expectFailure(.damaged, cut)
        expectFailure(.empty, empty)
        XCTAssertEqual(try names, before)
    }

    func testProgressAndStopping() throws {
        let once = try spoken(words, "once.aiff"), long = folder.appendingPathComponent("long.m4a")
        try ffmpeg(["-stream_loop", "80", "-i", once.path, long.path])
        try checkStoppingLeavesNothing([long])
        _ = try convert(long)
        XCTAssertGreaterThan(progress.compactMap(\.fraction).count, 3)
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "memo.txt")
        XCTAssertEqual(try convert(spoken(words, "memo.aiff")).lastPathComponent, "memo 2.txt")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }
}
