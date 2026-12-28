import ConverterCore
import Foundation

/// A sound file, or just the sound of a video, as MP3, M4A or WAV.
struct ToAudio: FileConverter {
    static let types = ["mp3", "m4a", "m4b", "wav", "aac", "flac", "aif", "aiff", "aifc", "ogg", "oga", "opus", "wma", "caf", "amr"]

    let info: ConverterInfo
    private let type: String

    init(_ type: String, order: Int) {
        self.type = type
        info = ConverterInfo(
            id: "audio-to-\(type)", option: WheelOption(id: type, title: type.uppercased(), symbol: type == "wav" ? "waveform" : "music.note", order: order, makes: type),
            accepts: (Self.types + VideoTypes.all).filter { $0 != type }, produces: [type], tools: [FFmpeg.tool])
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let media = try Media(file, job: job)
        guard let codec = media.audioCodec else { throw ConversionError.noSound }
        var arguments = ["-map", "0:a:0", "-sn", "-dn"]
        switch type {
        case "mp3": arguments += ["-c:a", "libmp3lame", "-q:a", "2", "-id3v2_version", "3"]
        // Sound that is AAC already is taken over as it is.
        case "m4a": arguments += (codec == "aac" ? ["-c:a", "copy"] : ["-c:a", "aac_at", "-b:a", "192k", "-ac", "2"]) + ["-movflags", "+faststart", "-f", "ipod"]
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
