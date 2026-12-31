import ConverterCore
import Foundation

/// The helper needs macOS 26, so older systems don't offer it.
public let converters: [any Converter] = { if #available(macOS 26, *) { return [Transcript(), Subtitles()] } else { return [] } }()

/// Writes down what is said in a recording, with the speech recognition built into macOS 26 and later.
/// The recording never leaves the Mac.
struct Transcript: FileConverter {
    let info = ConverterInfo(
        id: "recording-to-text", option: .text,
        accepts: ["mp3", "m4a", "m4b", "wav", "aac", "flac", "aif", "aiff", "aifc", "ogg", "oga", "opus", "wma", "caf", "amr"] + Speech.videoTypes,
        produces: ["txt"], tools: Speech.tools,
        settings: [ConverterSetting(id: "times", title: "Times in the transcript", choices: [
            .init("never", "Never", "words only"), .init("long", "Automatic", "from 2 minutes"), .init("always", "Always", "each paragraph"),
        ], usual: "long")])

    var language = Speech.macLanguage

    func convert(_ file: URL, job: Job) throws -> Output {
        let passages = try Speech.passages(in: file, language: language, job: job)
        let text = Self.layOut(passages, times: job.setting("times"))
        guard !text.isEmpty else { throw ConversionError.noSpeech }
        return Output(url: try job.save(Data(text.utf8), beside: file, type: "txt"))
    }

    // MARK: Writing

    /// Paragraphs, split at pauses or when one gets long. Longer recordings get the time at each paragraph, unless Settings says otherwise.
    static func layOut(_ passages: [Speech.Passage], times: String = "long") -> String {
        var paragraphs: [(start: Double, end: Double, text: String)] = []
        for passage in passages {
            let text = passage.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            if let last = paragraphs.last, passage.start - last.end < 2, last.text.count < 600 || !".?!".contains(last.text.suffix(1)) {
                paragraphs[paragraphs.count - 1] = (last.start, passage.end, last.text + " " + text)
            } else {
                paragraphs.append((passage.start, passage.end, text))
            }
        }
        let timed = times == "always" || times != "never" && (paragraphs.last?.end ?? 0) >= 120
        return paragraphs.map { (timed ? "[\(clock($0.start))] " : "") + $0.text + "\n" }.joined(separator: "\n")
    }

    static func clock(_ seconds: Double) -> String {
        let all = Int(seconds), h = all / 3600, m = all / 60 % 60, s = all % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
