import ConverterCore
import Foundation

/// Runs FFmpeg on local files only.
enum FFmpeg {
    static let tool = Tool.bundled(folder: "Media", name: "ffmpeg", path: "ffmpeg")

    /// The file kinds it may open. Leaves out playlists and scripts, which could point at other files or the internet.
    private static let formats = "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,asf,flv,live_flv,mpeg,mpegts,mpegvideo,mp3,wav,w64,aac,flac,aiff,ogg,caf,amr"

    static func input(_ file: URL) -> [String] { ["-protocol_whitelist", "file", "-format_whitelist", formats, "-i", "file:\(file.path)"] }

    /// Makes `result` from `media`. Everything is written to a temporary folder first.
    static func make(_ result: URL, from media: Media, _ arguments: [String], job: Job, saying text: String, part: ClosedRange<Double> = 0...1,
                     start: Double = 0, length: Double? = nil) throws {
        // Before the input, "-ss" skips quickly and still starts at the exact picture.
        try run((start > 0 ? ["-ss", String(start)] : []) + input(media.file) + arguments + ["file:\(result.path)"], length: length ?? media.duration, job: job, saying: text, part: part)
        guard let size = try? result.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { throw ConversionError.mediaFailed }
    }

    /// `length` is how many seconds the result will last, if known. `part` is the share of the whole job that this run is, for the progress display.
    static func run(_ arguments: [String], length: Double?, job: Job, saying text: String, part: ClosedRange<Double> = 0...1) throws {
        job.report(part.lowerBound > 0 ? part.lowerBound : nil, text)
        // Allows far slower than real time, but never hangs for good.
        let timeout = min(6 * 3600, 600 + (length ?? 1800) * 10)
        var furthest = 0.0  // FFmpeg sometimes steps back a little at the end.
        let done = try job.run(tool.locate(), ["-hide_banner", "-nostdin", "-y", "-v", "error", "-nostats", "-stats_period", "0.2", "-progress", "pipe:1"] + arguments, timeout: timeout) { line in
            guard let total = length, total > 0, line.hasPrefix("out_time_us="), let done = Double(line.dropFirst(12)), done > 0 else { return }
            furthest = max(furthest, min(done / 1_000_000 / total, 1))
            job.report(part.lowerBound + furthest * (part.upperBound - part.lowerBound), text)
        }
        let errors = String(decoding: done.errors, as: UTF8.self)
        if errors.contains("ended prematurely") || errors.contains("partial file") { throw ConversionError.damaged }
        if errors.contains("No space left") { throw ConversionError.cannotWrite("the disk is full") }
        guard done.status == 0 else { throw ConversionError.mediaFailed }
    }
}

/// What is inside a video or audio file.
struct Media {
    struct Video { let codec: String, width: Int, height: Int, framesPerSecond: Double, isHDR: Bool, isPlain: Bool }

    let file: URL
    /// In seconds. Some recordings don't say.
    var duration: Double?
    let video: Video?
    let audioCodec: String?
    /// In kilobits a second, if the file says so.
    let audioRate: Int?
    let hasCover: Bool
    let size: Int

    init(_ file: URL, job: Job) throws {
        self.file = file
        size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0 else { throw ConversionError.empty }
        // Without an output FFmpeg only describes the file, and reports that as a failure.
        let result = try job.run(FFmpeg.tool.locate(), ["-hide_banner", "-nostdin"] + FFmpeg.input(file), timeout: 60)
        let text = String(decoding: result.errors, as: UTF8.self)
        guard text.contains("Input #0") else { throw ConversionError.damaged }

        duration = Self.match(#"Duration: (\d+):(\d+):([\d.]+)"#, text).map { parts in
            parts.compactMap(Double.init).reduce(0.0) { $0 * 60 + $1 }
        }
        let streams = text.components(separatedBy: "\n").filter { $0.contains("Stream #0:") }
        let pictures = streams.filter { $0.contains(": Video: ") }
        hasCover = pictures.contains { $0.contains("(attached pic)") }
        let sound = streams.first { line in Self.match(#": Audio: (\w+)"#, line).map { $0[0] != "none" } ?? false }
        audioCodec = sound.flatMap { Self.match(#": Audio: (\w+)"#, $0)?[0] }
        audioRate = sound.flatMap { Self.match(#", (\d+) kb/s"#, $0)?[0] }.flatMap { Int($0) }
        video = pictures.first { !$0.contains("(attached pic)") }.flatMap { line in
            guard let codec = Self.match(#": Video: (\w+)"#, line)?[0], let size = Self.match(#", (\d+)x(\d+)"#, line) else { return nil }
            return Video(codec: codec, width: Int(size[0]) ?? 0, height: Int(size[1]) ?? 0,
                         framesPerSecond: Self.match(#", ([\d.]+) fps"#, line).flatMap { Double($0[0]) } ?? 30,
                         isHDR: line.contains("smpte2084") || line.contains("arib-std-b67"),
                         isPlain: line.contains(", yuv420p(") || line.contains(", yuv420p,"))
        }
    }

    func needVideo() throws -> Video {
        guard let video, video.width > 0, video.height > 0 else { throw ConversionError.noVideo }
        return video
    }

    /// A result much shorter than the original means the original was cut off.
    func checkLength(of result: URL, expected: Double? = nil, job: Job) throws {
        guard let duration = expected ?? duration, let made = try Media(result, job: job).duration else { return }
        if made < duration * 0.95 - 1 { throw ConversionError.damaged }
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern), let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}

extension ConversionError {
    static let mediaFailed = ConversionError("it couldn't be converted; the file may be damaged or of an unusual kind")
    static let noVideo = ConversionError("it has no video")
    static let noSound = ConversionError("it has no sound")
}
