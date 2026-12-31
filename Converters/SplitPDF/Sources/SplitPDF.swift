import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [SplitPDF()]

/// Saves every page as its own PDF in a new folder.
struct SplitPDF: FileConverter {
    let info = ConverterInfo(
        id: "split-pdf",
        option: WheelOption(id: "split", title: "Split", symbol: "scissors", order: 300, group: .pages),
        accepts: ["pdf"], produces: ["pdf"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        guard document.pageCount > 1 else { throw ConversionError.onlyOnePage }
        return try job.saveFolder(in: file.deletingLastPathComponent(), name: "\(file.baseName) pages") { save in
            try PDFSupport.forEachPage(of: document) { page, number in
                let single = PDFDocument()
                guard let copy = page.copy() as? PDFPage else { throw ConversionError.renderFailed }
                single.insert(copy, at: 0)
                guard let data = single.dataRepresentation() else { throw ConversionError.renderFailed }
                try save(data, "\(file.baseName) page \(number)", "pdf")
            }
        }
    }
}

extension ConversionError {
    static let onlyOnePage = ConversionError.nothingToDo("it only has one page")
}
