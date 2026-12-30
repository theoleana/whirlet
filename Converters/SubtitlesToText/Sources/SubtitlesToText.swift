import ConverterCore
import Foundation

/// The build finds this list by itself. Keep the name.
public let converters: [any Converter] = [SubtitlesToText()]

/// The words of a subtitle file, without numbers, times and styling.
struct SubtitlesToText: FileConverter {
    let info = ConverterInfo(id: "subtitles-to-text", option: .text, accepts: ["srt"], produces: ["txt"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let cues = SRT.cues(try SRT.read(file))
        guard !cues.isEmpty else { throw ConversionError.noSubtitles }
        let lines = SRT.lines(cues)
        guard !lines.isEmpty else { throw ConversionError.noWords }
        return Output(url: try job.save(Data((lines.joined(separator: "\n") + "\n").utf8), beside: file, type: "txt"))
    }
}

extension ConversionError {
    static let noSubtitles = ConversionError("it has no subtitles that I can read")
    static let noWords = ConversionError("its subtitles have no words in them")
}
