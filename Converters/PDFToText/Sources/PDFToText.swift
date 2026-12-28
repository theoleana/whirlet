import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [PDFToText()]

struct PDFToText: FileConverter {
    let info = ConverterInfo(id: "pdf-to-text", option: .text, accepts: ["pdf"], produces: ["txt"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let pages = (0..<document.pageCount).map { document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let text = pages.filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !text.isEmpty else { throw ConversionError.noText }
        return Output(url: try job.save(Data((text + "\n").utf8), in: file.deletingLastPathComponent(), name: file.baseName, type: "txt"))
    }
}

extension ConversionError {
    static let noText = ConversionError("it has no text to copy (it may be a scan)")
}
