import ConverterCore
import Foundation

enum VideoTypes {
    /// Not .ts, which is also used for program code.
    static let all = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "mts", "m2ts", "3gp"]
}

/// FFmpeg settings shared by the video converters.
enum VideoSettings {
    /// The real picture and the first sound track; no cover pictures, subtitles or camera data.
    static let tracks = ["-map", "0:V:0", "-map", "0:a:0?", "-sn", "-dn"]
    static let playable = ["-pix_fmt", "yuv420p", "-movflags", "+faststart"]
    static func sound(_ kilobits: Int) -> [String] { ["-c:a", "aac", "-b:a", "\(kilobits)k", "-ac", "2"] }

    /// Scales so that the shorter side is at most `side`, with square pixels and even sizes, which H.264 needs.
    /// HDR is turned into normal colours; without this it looks grey and washed out.
    static func filter(_ video: Media.Video, shortSide side: Int, flags: String = "bicubic") -> String {
        let factor = "min(1,\(side)/min(iw*sar,ih))"
        let scale = "scale=w='max(2,trunc(iw*sar*\(factor)/2)*2)':h='max(2,trunc(ih*\(factor)/2)*2)':flags=\(flags),setsar=1"
        guard video.isHDR else { return scale }
        return scale + ",zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
    }
}

/// Plays everywhere: H.264 with AAC sound.
struct VideoToMP4: FileConverter {
    let info = ConverterInfo(
        id: "video-to-mp4", option: WheelOption(id: "mp4", title: "MP4", symbol: "film", order: 410, makes: "mp4"),
        accepts: VideoTypes.all.filter { $0 != "mp4" }, produces: ["mp4"], tools: [FFmpeg.tool],
        settings: [ConverterSetting(id: "size", title: "MP4 size", choices: [.init("smaller", "Smaller", "up to 1080p"), .init("full", "Full", "up to 4K")], usual: "full",
                                    note: "Small videos stay the size they are.")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let media = try Media(file, job: job), video = try media.needVideo()
        // Often only the wrapping differs. Then nothing is re-encoded: quick, and no loss at all.
        let side = job.setting("size") == "smaller" ? 1080 : 2160
        // At full size, H.264 is kept however large it is.
        let picture = video.codec == "h264" && video.isPlain && !video.isHDR && (side == 2160 || min(video.width, video.height) <= side)
            ? ["-c:v", "copy"]
            : ["-c:v", "libx264", "-preset", "fast", "-crf", "19", "-vf", VideoSettings.filter(video, shortSide: side)]
        let sound = media.audioCodec == "aac" ? ["-c:a", "copy"] : VideoSettings.sound(192)
        return try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("video.mp4")
            let pixels = picture[1] == "copy" ? ["-movflags", "+faststart"] : VideoSettings.playable
            try FFmpeg.make(result, from: media, VideoSettings.tracks + picture + sound + pixels, job: job, saying: "Making the MP4")
            try media.checkLength(of: result, job: job)
            return Output(url: try job.save(fileAt: result, in: file.deletingLastPathComponent(), name: file.baseName, type: "mp4"))
        }
    }
}

struct VideoToGIF: FileConverter {
    let info = ConverterInfo(
        id: "video-to-gif", option: WheelOption(id: "gif", title: "GIF", symbol: "photo.stack", order: 420, makes: "gif"),
        accepts: VideoTypes.all, produces: ["gif"], tools: [FFmpeg.tool],
        settings: [ConverterSetting(id: "size", title: "GIF size", choices: [.init("small", "Small", "240p"), .init("medium", "Medium", "360p"), .init("large", "Large", "480p")], usual: "medium"),
                   ConverterSetting(id: "smoothness", title: "GIF smoothness", choices: [.init("light", "Light", "8 pictures a second"), .init("standard", "Standard", "12 a second"), .init("smooth", "Smooth", "20 a second")],
                                    usual: "standard", note: "Smoother GIFs are larger. For videos of up to one minute.")])

    static let longest: Double = 60

    func convert(_ file: URL, job: Job) throws -> Output {
        let media = try Media(file, job: job), video = try media.needVideo()
        if let duration = media.duration, duration > Self.longest { throw ConversionError.tooLongForGIF }
        // Its own best 256 colours; few pictures a second and few pixels keep the size sensible.
        let side = ["small": 240, "large": 480][job.setting("size")] ?? 360, rate = ["light": 8, "smooth": 20][job.setting("smoothness")] ?? 12
        let filter = "[0:V:0]fps=\(rate),\(VideoSettings.filter(video, shortSide: side, flags: "lanczos")),split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=3[out]"
        return try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("video.gif")
            // The limit also covers recordings that don't state their length.
            try FFmpeg.make(result, from: media, ["-filter_complex", filter, "-map", "[out]", "-t", "\(Self.longest)", "-loop", "0"], job: job, saying: "Making the GIF")
            return Output(url: try job.save(fileAt: result, in: file.deletingLastPathComponent(), name: file.baseName, type: "gif"))
        }
    }
}

struct CompressVideo: FileConverter {
    let info = ConverterInfo(
        id: "compress-video",
        option: .compress,
        accepts: VideoTypes.all, produces: ["mp4"], tools: [FFmpeg.tool],
        settings: [ConverterSetting(id: "quality", title: "Compress videos", choices: [
            .init("smaller", "Smaller", "up to 720p"), .init("standard", "Standard", "up to 1080p"), .init("better", "Better", "1080p, sharper"),
        ], usual: "standard")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let media = try Media(file, job: job), video = try media.needVideo()
        // A lower "crf" is better and larger.
        let (side, crf) = ["smaller": (720, "28"), "better": (1080, "22")][job.setting("quality")] ?? (1080, "26")
        return try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("video.mp4")
            try FFmpeg.make(result, from: media, VideoSettings.tracks + [
                "-c:v", "libx264", "-preset", "medium", "-crf", crf, "-vf", VideoSettings.filter(video, shortSide: side),
            ] + VideoSettings.sound(128) + VideoSettings.playable, job: job, saying: "Making the video smaller")
            try media.checkLength(of: result, job: job)
            return try SmallerVideo.save(result, original: media, job: job)
        }
    }
}

/// The user picks how big the copy may be.
struct LimitVideo: FileConverter {
    let info = ConverterInfo(id: "video-size-limit", option: .sizeLimit, accepts: VideoTypes.all, produces: ["mp4"], tools: [FFmpeg.tool])

    /// Says at once if a limit can't be reached, instead of after a long wait.
    func input(for files: [URL]) throws -> InputRequest? {
        let smallest = files.compactMap { file in (try? Media(file, job: Job()))?.duration.map { (file.lastPathComponent, VideoSizeLimit.smallest(seconds: $0)) } }
        return .sizeLimit { limit in
            guard let (name, bytes) = smallest.max(by: { $0.1 < $1.1 }), bytes > limit else { return nil }
            return "Even the smallest version of \(name) is about \(String(format: "%.1f", (Double(bytes) / 100_000).rounded(.up) / 10)) MB."
        }
    }

    func convert(_ file: URL, job: Job) throws -> Output { try VideoSizeLimit(limit: job.sizeLimit()).convert(file, job: job) }
}

/// Makes a video fit under a number of bytes by working out what each second may cost.
struct VideoSizeLimit {
    /// 1 MB is 1,000,000 bytes, as in Finder.
    let limit: Int

    private static let leastPicture = 40.0, leastSound = 32.0, wrapping = 5.0  // Kilobits a second.
    private static let aim = 0.96  // Part of the limit to aim for.

    static func smallest(seconds: Double) -> Int { Int((leastPicture + leastSound + wrapping) * 1000 / 8 * seconds / aim) }

    func convert(_ file: URL, job: Job) throws -> Output {
        var media = try Media(file, job: job)
        let video = try media.needVideo()
        guard media.size > limit else { throw ConversionError.videoFits }
        return try job.withTemporaryFolder { folder in
            if media.duration == nil { media.duration = try measure(media, in: folder, job: job) }
            guard let duration = media.duration, duration > 0 else { throw ConversionError.damaged }
            let result = folder.appendingPathComponent("video.mp4")
            // Usually right the first time. If not, aim lower by as much as it was over.
            var target = Double(limit) * Self.aim
            for _ in 0..<4 {
                try encode(media, video, bytes: target, duration: duration, to: result, in: folder, job: job)
                let size = try Media(result, job: job).size
                if size <= limit {
                    try media.checkLength(of: result, job: job)
                    return try SmallerVideo.save(result, original: media, job: job)
                }
                target *= Double(limit) / Double(size) * 0.97
            }
            throw ConversionError.videoLimitTooSmall
        }
    }

    private func encode(_ media: Media, _ video: Media.Video, bytes: Double, duration: Double, to result: URL, in folder: URL, job: Job) throws {
        let total = bytes * 8 / duration / 1000  // Kilobits a second.
        let sound = media.audioCodec == nil ? 0 : total > 1200 ? 128 : total > 400 ? 96 : total > 200 ? 64 : Int(Self.leastSound)
        let picture = total - Double(sound) - Self.wrapping  // The wrapping takes a little.
        guard picture >= Self.leastPicture else { throw ConversionError.videoLimitTooSmall }

        // Fewer, better pixels beat many blocky ones.
        let shape = Double(max(video.width, video.height)) / Double(min(video.width, video.height))
        let rate = min(video.framesPerSecond, 30)
        let sides = [1080, 720, 540, 480, 360, 240, 180]
        let side = sides.first { picture * 1000 / (Double($0 * $0) * shape * rate) >= 0.05 } ?? 144

        let common = ["-c:v", "libx264", "-preset", "medium", "-b:v", "\(Int(picture))k", "-passlogfile", folder.appendingPathComponent("pass").path,
                      "-vf", VideoSettings.filter(video, shortSide: side), "-fpsmax", "30"]
        try FFmpeg.run(FFmpeg.input(media.file) + ["-map", "0:V:0"] + common + ["-pix_fmt", "yuv420p", "-pass", "1", "-f", "null", "-"], length: duration, job: job, saying: "Looking at the video", part: 0...0.35)
        try FFmpeg.make(result, from: media, VideoSettings.tracks + common + ["-pass", "2"] + VideoSettings.sound(sound) + VideoSettings.playable, job: job,
                        saying: "Making the video smaller", part: 0.35...1)
    }

    /// Repacks the video without re-encoding, which writes down its length.
    private func measure(_ media: Media, in folder: URL, job: Job) throws -> Double? {
        let copy = folder.appendingPathComponent("measure.mkv")
        try FFmpeg.make(copy, from: media, ["-map", "0:V:0", "-c", "copy"], job: job, saying: "Looking at the video")
        defer { try? FileManager.default.removeItem(at: copy) }
        return try Media(copy, job: job).duration
    }
}

enum SmallerVideo {
    static func save(_ result: URL, original: Media, job: Job) throws -> Output {
        let size = try result.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        // A saving under 3% isn't worth a second file.
        guard Double(size) < Double(original.size) * 0.97 else { throw ConversionError.videoAlreadySmall }
        let url = try job.save(fileAt: result, in: original.file.deletingLastPathComponent(), name: "\(original.file.baseName) compressed", type: "mp4")
        return Output(url: url, note: "\(words(original.size)) → \(words(size))")
    }

    private static func words(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

extension ConversionError {
    static let tooLongForGIF = ConversionError("it's longer than a minute, which is too long for a GIF, so trim it first")
    static let videoAlreadySmall = ConversionError.nothingToDo("it's already about as small as it gets, so nothing was saved")
    static let videoFits = ConversionError.nothingToDo("it's already under that size, so nothing was saved")
    static let videoLimitTooSmall = ConversionError("it's too long to fit in that size, so try a higher limit or trim it first")
}
