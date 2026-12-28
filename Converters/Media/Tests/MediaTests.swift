import AVFoundation
import ConverterCore
import ImageIO
import TestKit
import XCTest
@testable import MediaConverter

final class MediaTests: ConverterTestCase {
    override var converters: [any Converter] { MediaConverter.converters }

    /// Makes a sample with a moving test picture and a 440 Hz tone.
    private func sample(_ name: String, seconds: Double = 2, size: String? = "640x360", tone: Bool = true, _ options: [String] = []) throws -> URL {
        let url = folder.appendingPathComponent(name)
        var arguments = ["-v", "error"]
        if let size { arguments += ["-f", "lavfi", "-i", "testsrc2=size=\(size):rate=30:duration=\(seconds)"] }
        if tone { arguments += ["-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)"] }
        try self.tool(FFmpeg.tool.locate().path, arguments + options + [url.path])
        return url
    }

    private let h264 = ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac"]

    /// Read with Apple's own framework, so FFmpeg doesn't mark its own work.
    private func facts(_ url: URL) throws -> (seconds: Double, size: CGSize?, codec: String?, sound: Bool) {
        let asset = AVURLAsset(url: url), done = expectation(description: "read")
        var result: (Double, CGSize?, String?, Bool)?
        Task {
            let seconds = try await asset.load(.duration).seconds
            var size: CGSize?, codec: String?
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let (natural, turn, formats) = try await track.load(.naturalSize, .preferredTransform, .formatDescriptions)
                let box = CGRect(origin: .zero, size: natural).applying(turn)
                size = CGSize(width: abs(box.width), height: abs(box.height))
                codec = formats.first.map { d in let c = d.mediaSubType.rawValue; return String([24, 16, 8, 0].map { Character(UnicodeScalar(UInt8(c >> $0 & 255))) }) }
            }
            result = (seconds, size, codec, try await !asset.loadTracks(withMediaType: .audio).isEmpty)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return try XCTUnwrap(result)
    }

    /// How often the sound swings per second: about 440 for the test tone.
    private func pitch(_ url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        let middle = samples[(samples.count / 4)..<(samples.count * 3 / 4)]
        let rises = zip(middle, middle.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        return Double(rises) / (Double(middle.count) / file.processingFormat.sampleRate)
    }

    private func bytes(_ url: URL) throws -> Int { try Data(contentsOf: url).count }

    func testMovWithH264IsRepackedWithoutLoss() throws {
        let file = try sample("clip.mov", h264)
        let result = try convert(file, option: "mp4")
        let facts = try facts(result)
        XCTAssertEqual(result.lastPathComponent, "clip.mp4")
        XCTAssertEqual(facts.codec, "avc1")
        XCTAssertEqual(facts.size, CGSize(width: 640, height: 360))
        XCTAssertEqual(facts.seconds, 2, accuracy: 0.1)
        XCTAssertTrue(facts.sound)
        XCTAssertEqual(Double(try bytes(result)), Double(try bytes(file)), accuracy: Double(try bytes(file)) * 0.05)
    }

    func testOtherKindsBecomeH264() throws {
        let samples: [(String, [String])] = [
            ("a.webm", ["-c:v", "libvpx-vp9", "-deadline", "realtime", "-c:a", "libopus"]), ("b.mkv", ["-c:v", "libx265", "-c:a", "flac"]),
            ("c.avi", ["-c:v", "mpeg4", "-c:a", "libmp3lame"]), ("d.mov", ["-c:v", "libx265", "-tag:v", "hvc1", "-c:a", "aac"]),
        ]
        for (name, options) in samples {
            let facts = try facts(convert(sample(name, seconds: 1, options), option: "mp4"))
            XCTAssertEqual(facts.codec, "avc1", name)
            XCTAssertEqual(facts.seconds, 1, accuracy: 0.15, name)
            XCTAssertTrue(facts.sound, name)
        }
    }

    func testSidewaysAndHDRVideos() throws {
        let flat = try sample("flat.mp4", seconds: 1, h264)
        let turned = folder.appendingPathComponent("turned.mov")
        try tool(FFmpeg.tool.locate().path, ["-v", "error", "-display_rotation", "90", "-i", flat.path, "-c", "copy", turned.path])
        XCTAssertEqual(try facts(convert(turned, option: "mp4")).size, CGSize(width: 360, height: 640))
        let hdr = try sample("hdr.mov", seconds: 1, ["-c:v", "libx265", "-pix_fmt", "yuv420p10le", "-tag:v", "hvc1", "-c:a", "aac",
                                                     "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc",
                                                     "-x265-params", "colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc"])
        XCTAssertTrue(try XCTUnwrap(Media(hdr, job: Job()).video).isHDR)
        let result = try convert(hdr, option: "mp4")
        let video = try XCTUnwrap(Media(result, job: Job()).video)
        XCTAssertFalse(video.isHDR)
        XCTAssertTrue(video.isPlain)
    }

    func testCompress() throws {
        let file = try sample("big.mp4", seconds: 2, size: "2560x1440", ["-c:v", "libx264", "-crf", "8", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac"])
        let output = try output(file, option: "compress")
        XCTAssertEqual(output.url.lastPathComponent, "big compressed.mp4")
        XCTAssertTrue(output.note?.contains("→") ?? false)
        XCTAssertEqual(try facts(output.url).size, CGSize(width: 1920, height: 1080))
        XCTAssertLessThan(try bytes(output.url), try bytes(file) / 2)
        let tiny = try sample("tiny.mp4", seconds: 1, size: "160x90", ["-c:v", "libx264", "-crf", "45", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "24k"])
        expectFailure(.videoAlreadySmall, tiny, option: "compress")
    }

    func testSizeLimit() throws {
        let file = try sample("long.mp4", seconds: 8, size: "1280x720", ["-c:v", "libx264", "-crf", "8", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac"])
        for limit in [2_000_000, 300_000] {
            let output = try output(file, option: "size-limit", sizeLimit: limit)
            XCTAssertLessThanOrEqual(try bytes(output.url), limit)
            XCTAssertGreaterThan(try bytes(output.url), limit * 6 / 10, "needlessly small")
            let facts = try facts(output.url)
            XCTAssertEqual(facts.seconds, 8, accuracy: 0.2)
            XCTAssertTrue(facts.sound)
        }
        expectFailure(.videoLimitTooSmall, file, option: "size-limit", sizeLimit: 20_000)
        expectFailure(.videoFits, file, option: "size-limit", sizeLimit: 900_000_000)
        let size = try XCTUnwrap(question([file], option: "size-limit")?.size)
        XCTAssertNil(size.check(100_000))
        XCTAssertEqual(size.check(50_000), "Even the smallest version of long.mp4 is about 0.1 MB.")
    }

    func testGIF() throws {
        let result = try convert(sample("clip.mp4", h264), option: "gif")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(result as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "com.compuserve.gif")
        XCTAssertEqual(CGImageSourceGetCount(source), 24, accuracy: 2)
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.height, 360)
        expectFailure(.tooLongForGIF, try sample("long.mp4", seconds: 61, size: "64x36", h264), option: "gif")
    }

    func testEveryAudioKind() throws {
        let video = try sample("talk.mp4", h264)
        for type in ["mp3", "m4a", "wav"] {
            for file in [video] + (try ["flac", "ogg", "opus", "aiff"].map { try sample("tone \(type).\($0)", size: nil) }) {
                let result = try convert(file, option: type)
                XCTAssertEqual(result.pathExtension, type)
                XCTAssertEqual(try pitch(result), 440, accuracy: 5, "\(file.lastPathComponent) to \(type)")
                XCTAssertEqual(try facts(result).seconds, 2, accuracy: 0.15)
                XCTAssertNil(try facts(result).size)
            }
        }
    }

    func testTitleAndCoverAreKept() throws {
        let cover = try save(Data(), "cover.png")
        try tool(FFmpeg.tool.locate().path, ["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=64x64", "-frames:v", "1", cover.path])
        let song = folder.appendingPathComponent("song.m4a")
        try tool(FFmpeg.tool.locate().path, ["-v", "error", "-f", "lavfi", "-i", "sine=duration=1", "-i", cover.path, "-map", "0", "-map", "1", "-c:a", "aac",
                                             "-c:v", "copy", "-disposition:v:0", "attached_pic", "-metadata", "title=My Song", song.path])
        let result = try convert(song, option: "mp3")
        XCTAssertTrue(try Media(result, job: Job()).hasCover)
        XCTAssertNotNil(try Data(contentsOf: result).range(of: Data("My Song".utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] })) ?? Data(contentsOf: result).range(of: Data("My Song".utf8)))
    }

    func testMissingPicturesOrSoundAreExplained() throws {
        expectFailure(.noSound, try sample("silent.mp4", tone: false, ["-c:v", "libx264", "-pix_fmt", "yuv420p"]), option: "mp3")
        let sound = try sample("sound.m4a", size: nil)
        let renamed = try save(Data(contentsOf: sound), "sound.mov")
        for option in ["mp4", "gif", "compress"] { expectFailure(.noVideo, renamed, option: option) }
    }

    func testBadFilesFailCleanly() throws {
        let whole = try Data(contentsOf: sample("whole.mkv", h264)), movie = try Data(contentsOf: sample("whole.mov", h264))
        let bad = [try save(whole.prefix(whole.count / 2), "cut.mkv"), try save(movie.prefix(movie.count / 2), "cut.mov"), try write("not a video", "junk.mov"),
                   try write("#EXTM3U\n#EXTINF:1,\nhttps://example.com/a.ts\n", "playlist.mov")]
        let empty = try save(Data(), "empty.mov")
        let before = try names
        for option in ["mp4", "compress", "mp3", "m4a", "wav"] {
            for file in bad { expectFailure(.damaged, file, option: option) }
            expectFailure(.empty, empty, option: option)
        }
        XCTAssertEqual(try names, before)
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.mp3")
        XCTAssertEqual(try convert(sample("a.wav", seconds: 1, size: nil), option: "mp3").lastPathComponent, "a 2.mp3")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testProgressAndStopping() throws {
        let file = try sample("long.mov", seconds: 20, size: "1920x1080", ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv444p", "-c:a", "aac"])
        try checkStoppingLeavesNothing([file], option: "compress")
        try checkStoppingLeavesNothing([file], option: "size-limit", sizeLimit: 1_000_000)
        _ = try convert(file, option: "size-limit", sizeLimit: 1_000_000)
        let fractions = progress.compactMap(\.fraction)
        XCTAssertGreaterThanOrEqual(fractions.count, 2)
        XCTAssertEqual(fractions, fractions.sorted())
    }
}
