import ConverterCore
import Foundation

/// Plays several recordings one after the other in one file, in the order of their names, as Finder sorts them.
struct JoinSounds: CombiningConverter {
    let info = ConverterInfo(
        id: "join-sounds", option: WheelOption(id: "join", title: "Join", symbol: "link", order: 270, failureTitle: "Couldn't join {files}", group: .tools),
        accepts: ToAudio.types, produces: ["m4a", "mp3", "wav"], tools: [FFmpeg.tool])
    let minimumFiles = 2

    func combine(_ files: [URL], job: Job) -> [ConversionResult] {
        let ordered = files.sorted {
            let order = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
        var good: [Media] = [], failures: [ConversionResult] = []
        for file in ordered {
            let media: Result<Media, ConversionError> = ConversionError.catching {
                if job.isCancelled { throw ConversionError.cancelled }
                try Inputs.check(file)
                let media = try Media(file, job: job)
                guard media.audioCodec != nil else { throw ConversionError.noSound }
                return media
            }
            switch media {
            case .success(let media): good.append(media)
            case .failure(let error): failures.append(ConversionResult(source: file, outcome: .failure(error)))
            }
        }
        guard good.count >= minimumFiles else {
            return failures + good.map { ConversionResult(source: $0.file, outcome: .failure(.nothingToJoin)) }
        }
        return [ConversionResult(source: good[0].file, outcome: ConversionError.catching { try join(good, job: job) })] + failures
    }

    private func join(_ parts: [Media], job: Job) throws -> Output {
        // MP3s or WAVs stay what they are; anything else, or a mixture, becomes M4A.
        let types = Set(parts.map { $0.file.pathExtension.lowercased() })
        let type = types == ["mp3"] ? "mp3" : types == ["wav"] ? "wav" : "m4a"
        let codec = ["mp3": ["-c:a", "libmp3lame", "-q:a", "2"], "wav": ["-c:a", "pcm_s16le"]][type] ?? ["-c:a", "aac_at", "-b:a", "192k", "-movflags", "+faststart", "-f", "ipod"]
        // Recordings may differ in rate and channels, so bring them all to the same first.
        let prepared = parts.indices.map { "[\($0):a:0]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo[a\($0)];" }.joined()
        let filter = prepared + parts.indices.map { "[a\($0)]" }.joined() + "concat=n=\(parts.count):v=0:a=1[out]"
        let lengths = parts.compactMap(\.duration)
        let total = lengths.count == parts.count ? lengths.reduce(0, +) : nil
        return try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("joined.\(type)")
            try FFmpeg.run(parts.flatMap { FFmpeg.input($0.file) } + ["-filter_complex", filter, "-map", "[out]", "-map_metadata", "-1"] + codec + ["file:\(result.path)"],
                           length: total, job: job, saying: "Joining the recordings")
            try parts[0].checkLength(of: result, expected: total, job: job)
            return Output(url: try job.save(fileAt: result, in: parts[0].file.deletingLastPathComponent(), name: "Joined", type: type))
        }
    }
}

extension ConversionError {
    static let nothingToJoin = ConversionError("joining needs at least two readable recordings")
}
