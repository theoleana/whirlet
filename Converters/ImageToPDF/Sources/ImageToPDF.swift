import ConverterCore
import Foundation
import ImagePDF

public let converters: [any Converter] = [ImageToPDF()]

struct ImageToPDF: FileConverter {
    let info = ConverterInfo(id: "image-to-pdf", option: .pdf, accepts: ImagePDF.types, produces: ["pdf"])

    /// Pictures with a missing or odd extension still work.
    func recognizes(_ file: URL) -> Bool { ImagePDF.isImage(file) }

    func convert(_ file: URL, job: Job) throws -> Output {
        Output(url: try job.save(ImagePDF.pdfData(for: file), beside: file, type: "pdf"))
    }
}
