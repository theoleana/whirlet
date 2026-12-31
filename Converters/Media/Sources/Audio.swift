import ConverterCore
import Foundation

/// A sound file, or just the sound of a video, as MP3, M4A or WAV.
struct ToAudio: FileConverter {
    static let types = ["mp3", "m4a", "m4b", "wav", "aac", "flac", "aif", "aiff", "aifc", "ogg", "oga", "opus", "wma", "caf", "amr"]

    private static let settings: [String: [ConverterSetting]] = [
        "mp3": [ConverterSetting(id: "quality", title: "MP3 quality", choices: [
            .init("smaller", "Smaller", "128 kbps"), .init("standard", "Standard", "about 190 kbps"), .init("best", "Best", "320 kbps"),
        ], usual: "standard")],
        "m4a": [ConverterSetting(id: "quality", title: "M4A quality", choices: [
            .init("smaller", "Smaller", "128 kbps"), .init("standard", "Standard", "192 kbps"), .init("best", "Best", "256 kbps"),
        ], usual: "standard", note: "Sound that is AAC already, as in most videos, only changes with Smaller.")],
    ]

    let info: ConverterInfo
    private let type: String

    init(_ type: String, order: Int) {
        self.type = type
        info = ConverterInfo(
            id: "audio-to-\(type)", option: WheelOption(id: type, title: type.uppercased(), symbol: type == "wav" ? "waveform" : "music.note", order: order, makes: type),
            accepts: (Self.types + VideoTypes.all).filter { $0 != type }, produces: [type], tools: [FFmpeg.tool], settings: Self.settings[type] ?? [])
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let media = try Media(file, job: job)
        guard let codec = media.audioCodec else { throw ConversionError.noSound }
        var arguments = ["-map", "0:a:0", "-sn", "-dn"]
        switch type {
        case "mp3":
            let quality = ["smaller": ["-b:a", "128k"], "best": ["-b:a", "320k"]][job.setting("quality")] ?? ["-q:a", "2"]
            arguments += ["-c:a", "libmp3lame"] + quality + ["-id3v2_version", "3"]
        // Sound that is AAC already is taken over as it is.
        case "m4a":
            let quality = job.setting("quality"), rate = ["smaller": 128, "best": 256][quality] ?? 192
            // Encoding again costs a little quality, so it must clearly save something.
            let keeps = codec == "aac" && (quality != "smaller" || media.audioRate.map { $0 <= 150 } ?? false)
            arguments += (keeps ? ["-c:a", "copy"] : ["-c:a", "aac_at", "-b:a", "\(rate)k", "-ac", "2"]) + ["-movflags", "+faststart", "-f", "ipod"]
        default: arguments += ["-c:a", "pcm_s16le"]
        }
        if media.video == nil && media.hasCover && type != "wav" { arguments += ["-map", "0:v:0", "-c:v", "copy", "-disposition:v:0", "attached_pic"] }
        return try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("audio.\(type)")
            try FFmpeg.make(result, from: media, arguments, job: job, saying: "Making the \(type.uppercased())")
            if media.video == nil { try media.checkLength(of: result, job: job) }  // A video's sound may really be shorter.
            return Output(url: try job.save(fileAt: result, in: file.deletingLastPathComponent(), name: file.baseName, type: type))
        }
    }
}
