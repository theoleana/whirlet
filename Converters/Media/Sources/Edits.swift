import ConverterCore
import Foundation

/// Small edits that give an MP4 beside the original.
private func edited(_ media: Media, name: String, _ arguments: [String], from start: Double = 0, length: Double?, saying text: String, job: Job) throws -> Output {
    try job.withTemporaryFolder { folder in
        let result = folder.appendingPathComponent("video.mp4")
        try FFmpeg.make(result, from: media, arguments, job: job, saying: text, start: start, length: length)
        try media.checkLength(of: result, expected: length, job: job)
        return Output(url: try job.save(fileAt: result, in: media.file.deletingLastPathComponent(), name: name, type: "mp4"))
    }
}

/// Good enough that an edit doesn't visibly cost quality.
private func picture(_ filter: String) -> [String] { ["-c:v", "libx264", "-preset", "fast", "-crf", "19", "-vf", filter] }

/// Keeps one part of a video. It is encoded again, because cutting without that is only possible every few seconds.
struct TrimVideo: FileConverter {
    let info = ConverterInfo(
        id: "trim-video", option: WheelOption(id: "trim", title: "Trim", symbol: "timeline.selection", order: 250, failureTitle: "Couldn't trim {files}", group: .tools),
        accepts: VideoTypes.all, produces: ["mp4"], tools: [FFmpeg.tool])

    /// Asked once per drop, so the shortest video sets the limit. Damaged ones are reported later, by `convert`.
    func input(for files: [URL]) throws -> InputRequest? {
        let lengths = files.compactMap { file in (try? Media(file, job: Job()))?.duration }
        return .timeRange(title: "Trim", hint: files.count > 1 ? "The same part is kept of each video." : nil, length: lengths.min())
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let range = try job.timeRange()
        let media = try Media(file, job: job), video = try media.needVideo()
        if let duration = media.duration, range.start >= duration { throw ConversionError.trimBeyondEnd }
        let end = [range.end, media.duration].compactMap { $0 }.min()
        let length = end.map { $0 - range.start }
        guard length ?? 1 > 0 else { throw ConversionError.trimBeyondEnd }
        var arguments = VideoSettings.tracks + picture(VideoSettings.filter(video, shortSide: 2160))
        if let length { arguments += ["-t", String(length)] }
        arguments += VideoSettings.sound(192) + VideoSettings.playable
        return try edited(media, name: "\(file.baseName) trimmed", arguments, from: range.start, length: length, saying: "Trimming the video", job: job)
    }
}

struct MuteVideo: FileConverter {
    let info = ConverterInfo(
        id: "mute-video", option: WheelOption(id: "mute", title: "Mute", symbol: "speaker.slash", order: 260, failureTitle: "Couldn't mute {files}", group: .tools),
        accepts: VideoTypes.all, produces: ["mp4"], tools: [FFmpeg.tool])

    func convert(_ file: URL, job: Job) throws -> Output {
        let media = try Media(file, job: job), video = try media.needVideo()
        guard media.audioCodec != nil else { throw ConversionError.alreadySilent }
        // MP4 holds these as they are, so the picture stays exactly the same.
        let keep = ["h264", "hevc"].contains(video.codec)
        let settings = keep ? ["-c:v", "copy", "-movflags", "+faststart"] + (video.codec == "hevc" ? ["-tag:v", "hvc1"] : [])
            : picture(VideoSettings.filter(video, shortSide: 2160)) + VideoSettings.playable
        return try edited(media, name: "\(file.baseName) muted", ["-map", "0:V:0", "-an", "-sn", "-dn"] + settings, length: media.duration, saying: "Removing the sound", job: job)
    }
}

/// Faster, with voices at their normal pitch.
struct SpeedUpVideo: FileConverter {
    let info: ConverterInfo
    private let speed: Double, title: String

    init(_ speed: Double, title: String, id: String, order: Int) {
        self.speed = speed
        self.title = title
        info = ConverterInfo(id: "video-\(id)", option: WheelOption(id: id, title: "\(title) speed", symbol: "forward", order: order, failureTitle: "Couldn't speed up {files}", group: .tools),
                             accepts: VideoTypes.all, produces: ["mp4"], tools: [FFmpeg.tool])
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let media = try Media(file, job: job), video = try media.needVideo()
        let faster = "setpts=PTS/\(speed)," + VideoSettings.filter(video, shortSide: 2160)
        var arguments = VideoSettings.tracks + picture(faster) + ["-fpsmax", "60"]
        if media.audioCodec != nil { arguments += ["-af", "atempo=\(speed)"] + VideoSettings.sound(192) }
        arguments += VideoSettings.playable
        return try edited(media, name: "\(file.baseName) \(title)", arguments, length: media.duration.map { $0 / speed }, saying: "Speeding up the video", job: job)
    }
}

extension ConversionError {
    static let trimBeyondEnd = ConversionError("it's shorter than the time you typed")
    static let alreadySilent = ConversionError.nothingToDo("it has no sound already")
}
