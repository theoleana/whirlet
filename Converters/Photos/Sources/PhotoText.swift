import ConverterCore
import CoreGraphics
import Foundation
import ImagePDF
import TextReading

/// The text in a photo or screenshot, read by macOS on this Mac.
struct PhotoText: FileConverter {
    let info = ConverterInfo(id: "photo-to-text", option: .text, accepts: ImagePDF.types, produces: ["txt"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let photo = try Photo(file, format: .jpg)
        job.report(nil, "Reading the text")
        let pieces = Self.pieces(try lines(in: photo.image, job: job))
        guard !pieces.isEmpty else { throw ConversionError.noText }
        // In one place that can be wiped, so that the words don't stay behind in memory.
        var text = Data(capacity: pieces.reduce(0) { $0 + $1.utf8.count })
        defer { text.wipe() }
        for piece in pieces { text.append(contentsOf: piece.utf8) }
        return Output(url: try job.save(text, beside: file, type: "txt"))
    }

    struct Line { let text: String, box: CGRect }  // The box is in fractions of the picture, from the bottom left.

    private func lines(in image: CGImage, job: Job) throws -> [Line] {
        let found = try TextReader.read(image, isStopped: { job.isCancelled }) { job.report(nil, $0 ? TextReader.patience : "Reading the text") }
        return found.map { Line(text: $0.text, box: $0.corners.box) }
    }

    /// Keeps the lines of the picture, joins pieces that stand side by side, and leaves an empty line at larger gaps.
    static func layOut(_ lines: [Line]) -> String { pieces(lines).joined() }

    private static func pieces(_ lines: [Line]) -> [String] { TextLayout.pieces(lines.map { ($0.text, $0.box) }) }
}

extension ConversionError {
    static let noText = ConversionError("no text was found in it")
}
