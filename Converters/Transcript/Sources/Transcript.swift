import ConverterCore
import Foundation

/// The helper needs macOS 26, so older systems don't offer it.
public let converters: [any Converter] = { if #available(macOS 26, *) { return [Transcript()] } else { return [] } }()

/// Writes down what is said in a recording, with the speech recognition built into macOS 26 and later.
/// The recording never leaves the Mac.
struct Transcript: FileConverter {
    static let ffmpeg = Tool.bundled(folder: "Transcript", name: "ffmpeg", path: "ffmpeg")
    static let transcribe = Tool.bundled(folder: "Transcript", name: "transcribe", path: "transcribe")

    let info = ConverterInfo(
        id: "recording-to-text", option: .text,
        accepts: ["mp3", "m4a", "m4b", "wav", "aac", "flac", "aif", "aiff", "aifc", "ogg", "oga", "opus", "wma", "caf", "amr",
                  "mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "mts", "m2ts", "3gp"],
        produces: ["txt"], tools: [Self.ffmpeg, Self.transcribe])

    /// The language to listen for: the Mac's own.
    var language = Locale.preferredLanguages.first ?? "en-US"

    func convert(_ file: URL, job: Job) throws -> Output {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > 0 else { throw ConversionError.empty }
        let passages = try job.withTemporaryFolder { folder in try listen(to: sound(of: file, in: folder, job: job), job: job) }
        let text = Self.layOut(passages)
        guard !text.isEmpty else { throw ConversionError.noSpeech }
        return Output(url: try job.save(Data(text.utf8), beside: file, type: "txt"))
    }

    // MARK: Listening

    struct Passage: Decodable, Equatable { let start: Double, end: Double, text: String }

    /// The sound alone, in the simple form speech recognition works with.
    private func sound(of file: URL, in folder: URL, job: Job) throws -> URL {
        let result = folder.appendingPathComponent("sound.wav")
        job.report(nil, "Getting the sound")
        let run = try job.run(Self.ffmpeg.locate(), [
            "-hide_banner", "-nostdin", "-y", "-protocol_whitelist", "file",
            // Leaves out playlists and scripts, which could point at other files or the internet.
            "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,asf,flv,live_flv,mpeg,mpegts,mpegvideo,mp3,wav,w64,aac,flac,aiff,ogg,caf,amr",
            "-i", "file:\(file.path)", "-map", "0:a:0", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "file:\(result.path)",
        ], timeout: 3600)
        let messages = String(decoding: run.errors, as: UTF8.self)
        guard messages.contains("Input #0"), !messages.contains("ended prematurely"), !messages.contains("partial file") else { throw ConversionError.damaged }
        if messages.contains("matches no streams") { throw ConversionError.nothingToHear }
        guard run.status == 0 else { throw ConversionError.damaged }
        return result
    }

    private func listen(to sound: URL, job: Job) throws -> [Passage] {
        // 32,000 bytes a second. It normally runs about 50 times faster than the recording plays.
        let seconds = Double(try sound.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) / 32000
        let run = try job.run(Self.transcribe.locate(), [sound.path, language], timeout: 300 + seconds * 2) { line in
            if let passage = try? JSONDecoder().decode(Passage.self, from: Data(line.utf8)) { job.report(passage.end / max(seconds, 1), "Writing down the speech") }
        }
        switch run.status {
        case 0: break
        case 3, 4: throw ConversionError.noSpeechModel(Locale(identifier: "en").localizedString(forIdentifier: language) ?? language)
        case 5: throw ConversionError.damaged
        default: throw ConversionError.speechFailed
        }
        return try run.output.split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(Passage.self, from: Data($0)) }
    }

    // MARK: Writing

    /// Paragraphs, split at pauses or when one gets long. Longer recordings get the time at each paragraph.
    static func layOut(_ passages: [Passage]) -> String {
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
        let timed = (paragraphs.last?.end ?? 0) >= 120
        return paragraphs.map { (timed ? "[\(clock($0.start))] " : "") + $0.text + "\n" }.joined(separator: "\n")
    }

    static func clock(_ seconds: Double) -> String {
        let all = Int(seconds), h = all / 3600, m = all / 60 % 60, s = all % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension ConversionError {
    static let nothingToHear = ConversionError("it has no sound")
    static let noSpeech = ConversionError("no speech was found in it")
    static let speechFailed = ConversionError("the speech couldn't be written down")
    static func noSpeechModel(_ language: String) -> ConversionError { .init("this Mac has no speech recognition for \(language)") }
}
