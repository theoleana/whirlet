import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [SplitPDF()]

/// Saves every page, or every few pages, as their own PDF in a new folder.
struct SplitPDF: FileConverter {
    let info = ConverterInfo(
        id: "split-pdf",
        option: WheelOption(id: "split", title: "Split", symbol: "scissors", order: 300, group: .pages),
        accepts: ["pdf"], produces: ["pdf"],
        settings: [ConverterSetting(id: "every", title: "Pages in each file", choices: [
            .init("1", "1", "every page alone"), .init("2", "2", "pages together"), .init("5", "5", "pages together"), .init("10", "10", "pages together"),
        ], usual: "1")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        guard document.pageCount > 1 else { throw ConversionError.onlyOnePage }
        let every = Int(job.setting("every")) ?? 1
        guard document.pageCount > every else { throw ConversionError.fitsInOne(every) }
        return try job.saveFolder(in: file.deletingLastPathComponent(), name: "\(file.baseName) pages") { save in
            var part = PDFDocument(), first = ""
            try PDFSupport.forEachPage(of: document) { page, number in
                guard let copy = page.copy() as? PDFPage else { throw ConversionError.renderFailed }
                if part.pageCount == 0 { first = number }
                part.insert(copy, at: part.pageCount)
                guard part.pageCount == every || Int(number) == document.pageCount else { return }
                guard let data = part.dataRepresentation() else { throw ConversionError.renderFailed }
                try save(data, "\(file.baseName) \(first == number ? "page \(number)" : "pages \(first)-\(number)")", "pdf")
                part = PDFDocument()
            }
        }
    }
}

extension ConversionError {
    static let onlyOnePage = ConversionError.nothingToDo("it only has one page")
    static func fitsInOne(_ pages: Int) -> ConversionError { .nothingToDo("it has no more than \(pages) pages, and Settings puts \(pages) in each file") }
}
