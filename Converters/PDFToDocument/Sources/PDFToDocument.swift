import ConverterCore
import Foundation

/// The build finds this list by itself. Keep the name.
public let converters: [any Converter] = [PDFToDocument()]

struct PDFToDocument: FileConverter {
    let info = ConverterInfo(
        id: "pdf-to-document",
        // Shared options: .pdf, .jpg, .png, .text. For a new one:
        // WheelOption(id: "mp4", title: "MP4", symbol: "film", order: 700, makes: "mp4")
        option: WheelOption(id: "pdf-to-document", title: "PDFToDocument", symbol: "questionmark.circle", order: 700),
        accepts: ["pdf-to-document-input"],
        produces: ["txt"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw ConversionError.empty }
        return Output(url: try job.save(data, beside: file, type: "txt"))
    }
}
