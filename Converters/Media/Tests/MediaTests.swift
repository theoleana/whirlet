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

    /// A video whose picture is red for a second, then green, then blue.
    private func colours(_ name: String = "colours.mp4") throws -> URL {
        let url = folder.appendingPathComponent(name)
        var arguments = ["-v", "error"]
        for name in ["red", "lime", "blue"] { arguments += ["-f", "lavfi", "-i", "color=\(name):size=320x180:rate=30:duration=1"] }
        arguments += ["-f", "lavfi", "-i", "sine=frequency=440:duration=3", "-filter_complex", "[0][1][2]concat=n=3[v]", "-map", "[v]", "-map", "3:a"]
        try tool(FFmpeg.tool.locate().path, arguments + h264 + ["-g", "300", url.path])
        return url
    }

    /// "red", "green" or "blue" at a moment, read by Apple's framework.
    private func colour(_ url: URL, at seconds: Double) throws -> String {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let done = expectation(description: "picture")
        var image: CGImage?
        generator.generateCGImageAsynchronously(for: CMTime(seconds: seconds, preferredTimescale: 600)) { picture, _, _ in image = picture; done.fulfill() }
        wait(for: [done], timeout: 20)
        var pixel = [UInt8](repeating: 0, count: 4)
        CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            .draw(try XCTUnwrap(image), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return ["red", "green", "blue"][pixel[0..<3].indices.max { pixel[$0] < pixel[$1] }!]
    }

    private func trimmed(_ file: URL, _ start: Double, _ end: Double?) throws -> URL { try convert(file, option: "trim", timeRange: TimeRange(start: start, end: end)) }

    func testTrimIsExact() throws {
        let file = try colours()
        let middle = try trimmed(file, 1, 2)
        XCTAssertEqual(middle.lastPathComponent, "colours trimmed.mp4")
        XCTAssertEqual(try facts(middle).seconds, 1, accuracy: 0.08)
        XCTAssertEqual(try colour(middle, at: 0), "green")
        XCTAssertEqual(try colour(middle, at: 0.9), "green")
        XCTAssertTrue(try facts(middle).sound)
        let rest = try trimmed(file, 1.5, nil)
        XCTAssertEqual(try facts(rest).seconds, 1.5, accuracy: 0.08)
        XCTAssertEqual(try colour(rest, at: 0.1), "green")
        XCTAssertEqual(try colour(rest, at: 1), "blue")
        expectFailure(.trimBeyondEnd, file, option: "trim", timeRange: TimeRange(start: 5))
        // The shortest video of the drop sets the limit, and a damaged one doesn't stop the others.
        let long = try sample("long.mp4", seconds: 5, h264), junk = try write("not a video", "junk.mp4")
        XCTAssertEqual(try XCTUnwrap(question([long, file, junk], option: "trim")?.time?.length), 3, accuracy: 0.1)
    }

    func testMuteKeepsThePictureExactly() throws {
        for (name, codec) in [("a.mp4", ["-c:v", "libx264", "-pix_fmt", "yuv420p"]), ("b.mov", ["-c:v", "libx265", "-pix_fmt", "yuv420p", "-tag:v", "hvc1"])] {
            let file = try sample(name, codec + ["-c:a", "aac"])
            let result = try convert(file, option: "mute")
            XCTAssertTrue(result.lastPathComponent.hasSuffix(" muted.mp4"))
            let (before, after) = (try facts(file), try facts(result))
            XCTAssertFalse(after.sound)
            XCTAssertEqual(after.codec, before.codec)
            XCTAssertEqual(after.seconds, 2, accuracy: 0.1)
            expectFailure(.alreadySilent, result, option: "mute")
        }
        XCTAssertEqual(try facts(convert(sample("c.webm", seconds: 1, ["-c:v", "libvpx-vp9", "-deadline", "realtime", "-c:a", "libopus"]), option: "mute")).codec, "avc1")
    }

    func testSpeedKeepsThePitch() throws {
        let file = try colours()
        for (option, name, seconds) in [("speed-2", "colours 2x.mp4", 1.5), ("speed-1-5", "colours 1.5x.mp4", 2.0)] {
            let result = try convert(file, option: option)
            XCTAssertEqual(result.lastPathComponent, name)
            XCTAssertEqual(try facts(result).seconds, seconds, accuracy: 0.1)
            XCTAssertEqual(try colour(result, at: seconds / 2), "green")
            XCTAssertEqual(try colour(result, at: seconds * 0.9), "blue")
            XCTAssertEqual(try pitch(convert(result, option: "wav")), 440, accuracy: 12)
        }
        let silent = try sample("silent.mp4", tone: false, ["-c:v", "libx264", "-pix_fmt", "yuv420p"])
        XCTAssertEqual(try facts(convert(silent, option: "speed-2")).seconds, 1, accuracy: 0.1)
    }

    /// Low, then high: the order must follow the names, whatever order the files arrive in.
    func testJoin() throws {
        func tone(_ name: String, _ frequency: Int, _ options: [String] = []) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try tool(FFmpeg.tool.locate().path, ["-v", "error", "-f", "lavfi", "-i", "sine=frequency=\(frequency):duration=2"] + options + [url.path])
            return url
        }
        let ten = try tone("memo 10.m4a", 880), two = try tone("memo 2.wav", 440, ["-ar", "16000"]), junk = try write("not sound", "memo 3.mp3")
        let results = run([ten, junk, two], option: "join")
        XCTAssertEqual(results.count, 2)
        let joined = try results[0].outcome.get().url
        XCTAssertEqual(joined.lastPathComponent, "Joined.m4a")
        XCTAssertThrowsError(try results[1].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .damaged) }
        XCTAssertEqual(try facts(joined).seconds, 4, accuracy: 0.15)
        for (start, frequency) in [("0.5", 440.0), ("2.5", 880.0)] {
            let piece = folder.appendingPathComponent("piece \(start).wav")
            try tool(FFmpeg.tool.locate().path, ["-v", "error", "-ss", start, "-t", "1", "-i", joined.path, piece.path])
            XCTAssertEqual(try pitch(piece), frequency, accuracy: 10)
        }
        XCTAssertEqual(try run([tone("a.mp3", 440), tone("b.mp3", 440)], option: "join")[0].outcome.get().url.lastPathComponent, "Joined.mp3")
        XCTAssertEqual(run([two, junk], option: "join").compactMap { try? $0.outcome.get() }.count, 0)
    }

    func testGIF() throws {
        let result = try convert(sample("clip.mp4", h264), option: "gif")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(result as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "com.compuserve.gif")
        XCTAssertEqual(CGImageSourceGetCount(source), 24, accuracy: 2)
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.height, 360)
        expectFailure(.tooLongForGIF, try sample("long.mp4", seconds: 61, size: "64x36", h264), option: "gif")
    }

    func testSoundSettings() throws {
        // Noise, so that the bit rate is really used.
        func noise(_ name: String, rate: Int = 48000, _ options: [String]) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try tool(FFmpeg.tool.locate().path, ["-v", "error", "-f", "lavfi", "-i", "anoisesrc=duration=6:sample_rate=\(rate):amplitude=0.4", "-ac", "2"] + options + [url.path])
            return url
        }
        func rate(_ file: URL, _ type: String, _ choice: String?) throws -> Double {
            let result = try output(file, option: type, settings: choice.map { ["audio-to-\(type)/quality": $0] } ?? [:]).url
            return Double(try bytes(result)) * 8 / 6000
        }
        let wav = try noise("a.wav", [])
        XCTAssertEqual(try rate(wav, "mp3", "smaller"), 128, accuracy: 6)
        XCTAssertEqual(try rate(wav, "mp3", "best"), 320, accuracy: 12)
        XCTAssertEqual(try rate(wav, "mp3", "standard"), try rate(wav, "mp3", nil), accuracy: 0.5)
        let rates = try ["smaller", "standard", "best"].map { try rate(wav, "m4a", $0) }
        print("m4a rates \(rates)")
        XCTAssertLessThan(rates[0], rates[1] * 0.85)
        XCTAssertLessThan(rates[1], rates[2] * 0.9)
        XCTAssertEqual(rates[1], try rate(wav, "m4a", nil), accuracy: 0.5)
        // AAC stays as it is, unless a smaller file was asked for and it would really be smaller.
        let large = try noise("large.mov", ["-c:a", "aac_at", "-b:a", "256k"]), small = try noise("small.mov", ["-c:a", "aac_at", "-b:a", "96k"])
        XCTAssertEqual(try rate(large, "m4a", "best"), try rate(large, "m4a", nil), accuracy: 0.5)
        XCTAssertLessThan(try rate(large, "m4a", "smaller"), try rate(large, "m4a", nil) * 0.7)
        XCTAssertEqual(try rate(small, "m4a", "smaller"), try rate(small, "m4a", nil), accuracy: 0.5)
        // Old recordings with few samples a second can't use every bit rate.
        let old = try noise("old.wav", rate: 8000, ["-ac", "1"])
        for type in ["mp3", "m4a"] { for choice in ["smaller", "best"] { XCTAssertGreaterThan(try rate(old, type, choice), 5) } }
    }

    func testVideoSettings() throws {
        let clip = try sample("clip.mp4", h264)
        for (choice, height) in [("small", 240), ("medium", 360), ("large", 360)] {  // Never larger than the video.
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(try output(clip, option: "gif", settings: ["video-to-gif/size": choice]).url as CFURL, nil))
            XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.height, height, choice)
        }
        let big = try sample("big.mov", seconds: 1, size: "2560x1440", ["-c:v", "libx264", "-crf", "8", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac"])
        for (choice, height) in [("full", CGFloat(1440)), ("smaller", 1080)] {
            XCTAssertEqual(try facts(output(big, option: "mp4", settings: ["video-to-mp4/size": choice]).url).size?.height, height, choice)
        }
        let gif = try XCTUnwrap(CGImageSourceCreateWithURL(try output(big, option: "gif", settings: ["video-to-gif/size": "large"]).url as CFURL, nil))
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(gif, 0, nil)?.height, 480)
        let sizes = try [("smaller", CGFloat(720)), ("standard", 1080), ("better", 1080)].map { choice, height in
            let result = try output(big, option: "compress", settings: ["compress-video/quality": choice]).url
            XCTAssertEqual(try facts(result).size?.height, height, choice)
            return try bytes(result)
        }
        XCTAssertEqual(sizes, sizes.sorted())
        XCTAssertEqual(Set(sizes).count, 3)
    }

    func testSpeedSettings() throws {
        let file = try colours()
        for (option, speed, seconds) in [("speed-1-5", "1.25x", 2.4), ("speed-1-5", "1.75x", 1.71), ("speed-2", "3x", 1.0), ("speed-2", "4x", 0.75), ("speed-2", "8x", 0.375)] {
            let result = try output(file, option: option, settings: ["video-\(option)/speed": speed]).url
            XCTAssertEqual(result.lastPathComponent, "colours \(speed).mp4")
            XCTAssertEqual(try facts(result).seconds, seconds, accuracy: 0.1, speed)
            XCTAssertTrue(try facts(result).sound, speed)
            XCTAssertEqual(try colour(result, at: seconds / 2), "green", speed)
            if seconds >= 1 { XCTAssertEqual(try pitch(convert(result, option: "wav")), 440, accuracy: 15, speed) }
        }
        XCTAssertEqual([1.25, 2, 3, 8].map(SpeedUpVideo.tempo), ["atempo=1.25", "atempo=2", "atempo=2,atempo=1.5", "atempo=2,atempo=2,atempo=2"])
        let catalog = Catalog(converters), two = try XCTUnwrap(catalog.options.first { $0.id == "speed-2" })
        XCTAssertEqual(catalog.named(two, [:]), two)
        XCTAssertEqual(catalog.named(two, ["video-speed-2/speed": "3x"]).title, "3x speed")
        XCTAssertEqual(catalog.named(two, ["video-speed-2/speed": "9x"]).title, "2x speed", "a choice that no longer exists")
    }

    func testGIFSmoothness() throws {
        let clip = try sample("clip.mp4", h264)
        let counts = try ["light", "standard", "smooth"].map { choice in
            CGImageSourceGetCount(try XCTUnwrap(CGImageSourceCreateWithURL(output(clip, option: "gif", settings: ["video-to-gif/smoothness": choice]).url as CFURL, nil)))
        }
        for (count, expected) in zip(counts, [16.0, 24, 40]) { XCTAssertEqual(Double(count), expected, accuracy: 2) }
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
        for option in ["mp4", "compress", "mp3", "m4a", "wav", "mute", "speed-2"] {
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
        try checkStoppingLeavesNothing([file], option: "trim", timeRange: TimeRange(start: 1))
        try checkStoppingLeavesNothing([file], option: "size-limit", sizeLimit: 1_000_000)
        _ = try convert(file, option: "size-limit", sizeLimit: 1_000_000)
        let fractions = progress.compactMap(\.fraction)
        XCTAssertGreaterThanOrEqual(fractions.count, 2)
        XCTAssertEqual(fractions, fractions.sorted())
    }
}
