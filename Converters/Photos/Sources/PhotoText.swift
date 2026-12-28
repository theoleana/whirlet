import ConverterCore
import Foundation
import ImagePDF
import Vision

/// The text in a photo or screenshot, read by macOS on this Mac.
struct PhotoText: FileConverter {
    let info = ConverterInfo(id: "photo-to-text", option: .text, accepts: ImagePDF.types, produces: ["txt"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try Photo(file, format: .jpg)
        job.report(nil, "Reading the text")
        let text = Self.layOut(try lines(in: photo.image))
        guard !text.isEmpty else { throw ConversionError.noText }
        return Output(url: try job.save(Data(text.utf8), beside: file, type: "txt"))
    }

    struct Line { let text: String, box: CGRect }  // The box is in fractions of the picture, from the bottom left.

    private func lines(in image: CGImage) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        // macOS prepares its model on first use, and fails if two programs ask meanwhile. The lock is shared with SearchablePDF.
        let lock = open(FileManager.default.temporaryDirectory.appendingPathComponent("file-converter-text-recognition.lock").path, O_RDWR | O_CREAT, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { close(lock) } }
        let deadline = Date(timeIntervalSinceNow: 60)
        while true {
            do { try VNImageRequestHandler(cgImage: image).perform([request]); break } catch {
                guard Date() < deadline else { throw ConversionError.textFailed }
                Thread.sleep(forTimeInterval: 2)
            }
        }
        return (request.results ?? []).compactMap { found in found.topCandidates(1).first.map { Line(text: $0.string, box: found.boundingBox) } }
    }

    /// Keeps the lines of the picture, joins pieces that stand side by side, and leaves an empty line at larger gaps.
    static func layOut(_ lines: [Line]) -> String {
        var text = "", last: CGRect?
        for line in lines {
            if let last {
                let overlap = min(last.maxY, line.box.maxY) - max(last.minY, line.box.minY)
                if overlap > min(last.height, line.box.height) * 0.6, line.box.minX >= last.maxX {
                    text += "  "
                } else {
                    let gap = last.minY - line.box.maxY
                    text += gap > max(last.height, line.box.height) * 0.9 || gap < -last.height * 2 ? "\n\n" : "\n"
                }
            }
            text += line.text
            last = line.box
        }
        return text.isEmpty ? "" : text + "\n"
    }
}

extension ConversionError {
    static let noText = ConversionError("no text was found in it")
    static let textFailed = ConversionError("the text couldn't be read")
}
