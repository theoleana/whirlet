import ConverterCore
import CoreGraphics
import Foundation
import ImageIO

/// A video on disk, read with FFmpeg. Only local files, never playlists or scripts, which could point at other files or the internet.
struct VideoFile: Sendable {
    static let ffmpeg = Tool.bundled(folder: "CropAndRotate", name: "ffmpeg", path: "ffmpeg")
    private static let formats = "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,asf,flv,live_flv,mpeg,mpegts,mpegvideo"

    let file: URL
    /// In pixels, as people see it: turned upright, with square pixels.
    let size: CGSize
    /// In seconds. Some recordings don't say.
    let length: Double?
    private let isHDR: Bool, hasAAC: Bool

    init(_ file: URL, job: Job) throws {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > 0 else { throw ConversionError.empty }
        // Without an output FFmpeg only describes the file, and reports that as a failure.
        let text = String(decoding: try job.run(Self.ffmpeg.locate(), ["-hide_banner", "-nostdin"] + Self.input(file), timeout: 60).errors, as: UTF8.self)
        guard text.contains("Input #0") else { throw ConversionError.damaged }
        let streams = text.components(separatedBy: "\n").filter { $0.contains("Stream #0:") }
        guard let line = streams.first(where: { $0.contains(": Video: ") && !$0.contains("(attached pic)") }) else { throw ConversionError.noVideo }
        self.file = file
        length = Self.match(#"Duration: (\d+):(\d+):([\d.]+)"#, text).map { $0.compactMap(Double.init).reduce(0) { $0 * 60 + $1 } }
        isHDR = line.contains("smpte2084") || line.contains("arib-std-b67")
        hasAAC = streams.first { $0.contains(": Audio: ") }?.contains(": Audio: aac") ?? false
        // The description gives neither the turned size nor square pixels, so look at a picture.
        let first = try Self.picture(file, at: 0, filter: Self.square, job: job)
        size = CGSize(width: first.width, height: first.height)
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern), let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    private static func input(_ file: URL) -> [String] { ["-protocol_whitelist", "file", "-format_whitelist", formats, "-i", "file:\(file.path)"] }

    /// FFmpeg turns the picture upright by itself, before any filter.
    private static let square = "scale=w='max(1,round(iw*sar))':h=ih,setsar=1"
    /// Without this, HDR looks grey and washed out.
    private var normalColors: String { isHDR ? ",zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p" : "" }

    /// The upright picture at a time, at most `side` pixels long.
    func picture(at seconds: Double, side: Int, job: Job) throws -> CGImage {
        let filter = Self.square + ",scale=w='min(iw,\(side))':h='min(ih,\(side))':force_original_aspect_ratio=decrease" + normalColors
        // The last moments may have no picture of their own.
        for time in [seconds, seconds - 0.2, seconds - 1] where time > 0 { if let found = try? Self.picture(file, at: time, filter: filter, job: job) { return found } }
        return try Self.picture(file, at: 0, filter: filter, job: job)
    }

    private static func picture(_ file: URL, at seconds: Double, filter: String, job: Job) throws -> CGImage {
        let run = try job.run(ffmpeg.locate(), ["-hide_banner", "-nostdin", "-v", "error"] + (seconds > 0 ? ["-ss", String(seconds)] : []) + input(file)
            + ["-map", "0:V:0", "-frames:v", "1", "-vf", filter, "-c:v", "png", "-compression_level", "1", "-f", "image2pipe", "pipe:1"], timeout: 60)
        guard let source = CGImageSourceCreateWithData(run.output as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw ConversionError.damaged }
        return image
    }

    /// The steps for one crop: turn, straighten, cut, and at most 4K.
    func filter(_ crop: PictureCrop) -> String {
        let turned = crop.turned(size), frame = crop.frame(in: size)
        var steps = [Self.square] + ([90: ["transpose=clock"], 180: ["hflip", "vflip"], 270: ["transpose=cclock"]][crop.turn] ?? [])
        var room = turned
        if crop.angle != 0 {
            let angle = crop.angle * .pi / 180, c = abs(cos(angle)), s = abs(sin(angle))
            room = CGSize(width: ((turned.width * c + turned.height * s) / 2).rounded(.up) * 2, height: ((turned.width * s + turned.height * c) / 2).rounded(.up) * 2)
            steps.append("rotate=\(angle):ow=\(Int(room.width)):oh=\(Int(room.height)):bilinear=1")
        }
        // H.264 needs even sizes, and macOS can't play fewer than 16 pixels.
        func even(_ side: Double, _ least: Double = 2) -> Int { max(2, Int(max(side, least).rounded()) / 2 * 2) }
        let (width, height) = crop.pixels(of: size), w = even(Double(width), min(16, room.width)), h = even(Double(height), min(16, room.height))
        // Straightening made the picture larger around the same middle.
        let x = frame.midX - turned.width / 2 + room.width / 2 - Double(w) / 2, y = frame.midY - turned.height / 2 + room.height / 2 - Double(h) / 2
        steps.append("crop=\(w):\(h):\(max(0, min(Int(x.rounded()), Int(room.width) - w))):\(max(0, min(Int(y.rounded()), Int(room.height) - h)))")
        if min(w, h) > 2160 {
            let scale = 2160 / Double(min(w, h))
            steps.append("scale=\(even(Double(w) * scale)):\(even(Double(h) * scale)):flags=bicubic")
        }
        return steps.joined(separator: ",") + normalColors
    }

    func save(_ crop: PictureCrop, to result: URL, job: Job) throws {
        let text = "Cropping the video", total = length
        job.report(nil, text)
        var furthest = 0.0  // FFmpeg sometimes steps back a little at the end.
        let run = try job.run(Self.ffmpeg.locate(), ["-hide_banner", "-nostdin", "-y", "-v", "error", "-nostats", "-stats_period", "0.2", "-progress", "pipe:1"] + Self.input(file)
            + ["-map", "0:V:0", "-map", "0:a:0?", "-sn", "-dn", "-c:v", "libx264", "-preset", "fast", "-crf", "19", "-vf", filter(crop)]
            + (hasAAC ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k", "-ac", "2"])
            + ["-pix_fmt", "yuv420p", "-movflags", "+faststart", "file:\(result.path)"],
            timeout: min(6 * 3600, 600 + (length ?? 1800) * 10)) { line in  // Allows far slower than real time, but never hangs for good.
            guard let total, total > 0, line.hasPrefix("out_time_us="), let done = Double(line.dropFirst(12)), done > 0 else { return }
            furthest = max(furthest, min(done / 1_000_000 / total, 1))
            job.report(furthest, text)
        }
        let errors = String(decoding: run.errors, as: UTF8.self)
        if errors.contains("ended prematurely") || errors.contains("partial file") { throw ConversionError.damaged }
        if errors.contains("No space left") { throw ConversionError.cannotWrite("the disk is full") }
        guard run.status == 0 else { throw ConversionError.videoFailed }
    }
}

extension ConversionError {
    static let videoFailed = ConversionError("it couldn't be cropped; the file may be damaged or of an unusual kind")
    static let noVideo = ConversionError("it has no video")
}
