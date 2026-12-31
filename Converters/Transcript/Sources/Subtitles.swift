import ConverterCore
import Foundation

/// A subtitle file for a video: plain text with times, which any text editor can change.
/// It has the video's own name, so most players show it by themselves.
struct Subtitles: FileConverter {
    let info = ConverterInfo(
        id: "video-subtitles", option: WheelOption(id: "subtitles", title: "Subtitles", symbol: "captions.bubble", order: 460, makes: "srt",
                                                   failureTitle: "Couldn't make subtitles for {files}"),
        accepts: Speech.videoTypes, produces: ["srt"], tools: Speech.tools,
        settings: [ConverterSetting(id: "lines", title: "Subtitle lines", choices: [
            .init("short", "Short", "up to 28 letters"), .init("standard", "Standard", "up to 42 letters"),
        ], usual: "standard", note: "Short lines suit upright videos.")])

    var language = Speech.macLanguage

    func convert(_ file: URL, job: Job) throws -> Output {
        let line = job.setting("lines") == "short" ? 28 : Self.line
        let cues = Self.cues(try Speech.passages(in: file, language: language, job: job).flatMap(\.words), line: line)
        guard !cues.isEmpty else { throw ConversionError.noSpeech }
        return Output(url: try job.save(Data(Self.srt(cues, line: line).utf8), beside: file, type: "srt"), note: "You can correct it in TextEdit.")
    }

    struct Cue: Equatable { var start: Double, end: Double, text: String }

    /// The usual limits for comfortable reading: two lines of 42 letters, and no more than 6 seconds.
    static let line = 42
    private static let longest = 6.0, shortest = 1.2

    static func cues(_ words: [Speech.Word], line: Int = line) -> [Cue] {
        var cues: [Cue] = []
        for word in words where !word.text.trimmingCharacters(in: .whitespaces).isEmpty {
            if let last = cues.last {
                let joined = last.text + word.text
                let ended = ".?!".contains(last.text.suffix(1)) && last.text.count > 8
                if !ended, wrapped(joined, line: line) != nil, word.end - last.start <= longest, word.start - last.end < 1 {
                    cues[cues.count - 1] = Cue(start: last.start, end: word.end, text: joined)
                    continue
                }
            }
            cues.append(Cue(start: word.start, end: word.end, text: String(word.text.drop { $0 == " " })))
        }
        // Short ones stay a little longer if there is time, and none overlap.
        for index in cues.indices {
            let next = index + 1 < cues.count ? cues[index + 1].start : .infinity
            cues[index].end = min(max(cues[index].end, cues[index].start + shortest), next)
        }
        return cues
    }

    /// In one line, or two of similar length. Nil if it doesn't fit.
    static func wrapped(_ text: String, line: Int = line) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.count <= line { return text }
        let spaces = text.indices.filter { text[$0] == " " }
        let options = spaces.map { (String(text[..<$0]), String(text[text.index(after: $0)...])) }.filter { $0.0.count <= line && $0.1.count <= line }
        return options.min { abs($0.0.count - $0.1.count) < abs($1.0.count - $1.1.count) }.map { "\($0.0)\n\($0.1)" }
    }

    static func srt(_ cues: [Cue], line: Int = line) -> String {
        cues.enumerated().map { "\($0 + 1)\n\(clock($1.start)) --> \(clock($1.end))\n\(wrapped($1.text, line: line) ?? $1.text)\n" }.joined(separator: "\n")
    }

    static func clock(_ seconds: Double) -> String {
        let all = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", all / 3_600_000, all / 60_000 % 60, all / 1000 % 60, all % 1000)
    }
}
