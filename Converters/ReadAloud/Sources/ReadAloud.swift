import AVFoundation
import ConverterCore
import Foundation
import PDFSupport

public let converters: [any Converter] = [ReadAloud()]

/// Reads a PDF aloud into a sound file, with a voice that is on this Mac.
struct ReadAloud: FileConverter {
    let info = ConverterInfo(
        id: "read-aloud",
        option: WheelOption(id: "read-aloud", title: "Read aloud", symbol: "speaker.wave.2", order: 385, failureTitle: "Couldn't read {files} aloud"),
        accepts: ["pdf"], produces: ["m4a"], tools: [.system("/usr/bin/say")],
        settings: [ConverterSetting(id: "speed", title: "Reading speed", choices: [
            .init("slower", "Slower", "about 0.9x"), .init("normal", "Normal", "1x"), .init("faster", "Faster", "about 1.25x"), .init("fastest", "Fastest", "about 1.5x"),
        ], usual: "normal")])

    /// Words a minute for `say`. The normal speed is the voice's own.
    private static let speeds = ["slower": "150", "faster": "220", "fastest": "275"]

    private static let format: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 22050, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000]

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        var pages: [String] = []
        try PDFSupport.forEachPage(of: document) { page, _ in
            if job.isCancelled { throw ConversionError.cancelled }
            pages.append(page.string ?? "")
        }
        let paragraphs = SpokenText.paragraphs(pages), parts = SpokenText.parts(paragraphs)
        guard !parts.isEmpty else { throw ConversionError.nothingToRead }
        let voice = try Voice.best(for: paragraphs.prefix(200).joined(separator: "\n"))

        return try job.withTemporaryFolder { folder in
            let finished = folder.appendingPathComponent("finished.m4a")
            let seconds = try speak(parts, voice: voice, into: finished, folder: folder, job: job)
            let url = try job.save(fileAt: finished, in: file.deletingLastPathComponent(), name: file.baseName, type: "m4a")
            return Output(url: url, note: "\(Self.words(seconds)), read by \(voice.name)")
        }
    }

    /// Several parts are spoken at once, and joined in order.
    private func speak(_ parts: [String], voice: AVSpeechSynthesisVoice, into finished: URL, folder: URL, job: Job) throws -> Double {
        let program = try info.tools[0].locate()
        let sound = try AVAudioFile(forWriting: finished, settings: Self.format)
        let atOnce = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
        for start in stride(from: 0, to: parts.count, by: atOnce) {
            job.report(Double(start) / Double(parts.count), "Reading aloud")
            let batch = Array(start..<min(start + atOnce, parts.count)), lock = NSLock()
            var problem: Error?
            DispatchQueue.concurrentPerform(iterations: batch.count) { place in
                do {
                    let words = folder.appendingPathComponent("\(batch[place]).txt")
                    try Data(parts[batch[place]].utf8).write(to: words)
                    let result = try job.run(program, ["-v", voice.identifier, "-o", spoken(batch[place], folder).path, "--data-format=LEI16@22050", "-f", words.path] + (Self.speeds[job.setting("speed")].map { ["-r", $0] } ?? []), timeout: 600)
                    guard result.status == 0 else { throw ConversionError.renderFailed }
                } catch { lock.withLock { problem = problem ?? error } }
            }
            if job.isCancelled { throw ConversionError.cancelled }
            if let problem { throw problem }
            for part in batch {
                try append(spoken(part, folder), to: sound)
                try? FileManager.default.removeItem(at: spoken(part, folder))
            }
        }
        guard sound.length > 0 else { throw ConversionError.renderFailed }
        return Double(sound.length) / sound.processingFormat.sampleRate
    }

    private func spoken(_ part: Int, _ folder: URL) -> URL { folder.appendingPathComponent("\(part).caf") }

    private func append(_ part: URL, to sound: AVAudioFile) throws {
        let input = try AVAudioFile(forReading: part)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 65536), input.processingFormat == sound.processingFormat else { throw ConversionError.renderFailed }
        while input.framePosition < input.length {
            try input.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try sound.write(from: buffer)
        }
    }

    static func words(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "Under a minute" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

extension ConversionError {
    static let nothingToRead = ConversionError("it has no text to read. If it is a scan, use Searchable first")
    static let noVoice = ConversionError("this Mac has no voice for its language. You can add one in System Settings, under Accessibility")
}
