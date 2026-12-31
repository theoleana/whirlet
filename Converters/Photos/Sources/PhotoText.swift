import ConverterCore
import Foundation
import ImagePDF
import TextReading
import Vision

/// The text in a photo or screenshot, read by macOS on this Mac.
struct PhotoText: FileConverter {
    let info = ConverterInfo(id: "photo-to-text", option: .text, accepts: ImagePDF.types, produces: ["txt"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try Photo(file, format: .jpg)
        job.report(nil, "Reading the text")
        let text = Self.layOut(try lines(in: photo.image, job: job))
        guard !text.isEmpty else { throw ConversionError.noText }
        return Output(url: try job.save(Data(text.utf8), beside: file, type: "txt"))
    }

    struct Line { let text: String, box: CGRect }  // The box is in fractions of the picture, from the bottom left.

    private func lines(in image: CGImage, job: Job) throws -> [Line] {
        let found = try TextReader.read(image, isStopped: { job.isCancelled }) { job.report(nil, $0 ? TextReader.patience : "Reading the text") }
        return found.compactMap { line in line.topCandidates(1).first.map { Line(text: $0.string, box: line.boundingBox) } }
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
}
