import AVFoundation
import Foundation
import Speech

// transcribe <sound file> <language, such as en-GB>
// Writes one JSON line per passage: {"start": seconds, "end": seconds, "text": "…", "words": [the same for each word]}.
// Everything happens on this Mac, with the speech models macOS already has. It never downloads one.
// Exit codes: 3 language not supported, 4 language not on this Mac, 5 unreadable sound, 1 anything else.

func stop(_ code: Int32, _ why: String) -> Never {
    FileHandle.standardError.write(Data((why + "\n").utf8))
    exit(code)
}

struct Word: Encodable { let start: Double, end: Double, text: String }
struct Passage: Encodable { let start: Double, end: Double, text: String, words: [Word] }

@main struct Transcribe {
    static func main() async {
        guard CommandLine.arguments.count == 3 else { stop(1, "usage: transcribe <sound file> <language>") }
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: CommandLine.arguments[2]))
        else { stop(3, "language not supported") }
        do {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            // Reserving only claims a model for this program; without one on the Mac the status stays below installed.
            _ = try? await AssetInventory.reserve(locale: locale)
            guard await AssetInventory.status(forModules: [transcriber]) == .installed else { stop(4, "language not installed") }
            guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[1])) else { stop(5, "unreadable sound") }

            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let printing = Task {
                for try await result in transcriber.results {
                    let words = result.text.runs.compactMap { run in
                        run.audioTimeRange.map { Word(start: $0.start.seconds, end: $0.end.seconds, text: String(result.text[run.range].characters)) }
                    }
                    let passage = Passage(start: result.range.start.seconds, end: result.range.end.seconds, text: String(result.text.characters), words: words)
                    FileHandle.standardOutput.write(try JSONEncoder().encode(passage) + Data("\n".utf8))
                }
            }
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            try await printing.value
            await AssetInventory.release(reservedLocale: locale)
        } catch { stop(1, error.localizedDescription) }
    }
}
