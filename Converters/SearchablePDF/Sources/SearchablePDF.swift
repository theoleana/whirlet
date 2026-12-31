import ConverterCore
import Foundation
import PDFKit
import PDFSupport
import TextReading

public let converters: [any Converter] = [SearchablePDF()]

/// Reads the text in scanned pages with macOS's own text recognition and lays it, invisible, over the scan.
struct SearchablePDF: FileConverter {
    let info = ConverterInfo(
        id: "searchable-pdf",
        option: WheelOption(id: "searchable", title: "Searchable", symbol: "text.viewfinder", order: 220,
                            failureTitle: "Couldn't make {files} searchable", group: .tools),
        accepts: ["pdf"], produces: ["pdf"])

    /// A scan may carry a little real text, such as an app's "Scanned with…" line. More than this and it isn't a scan.
    static let fewCharacters = 100

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let candidates = (0..<document.pageCount).filter { index in
            (document.page(at: index)?.string ?? "").filter { !$0.isWhitespace }.count < Self.fewCharacters
        }
        guard !candidates.isEmpty else { throw ConversionError.alreadySearchable }

        var replacements: [(old: PDFPage, new: PDFPage)] = []
        for (done, index) in candidates.enumerated() {
            if job.isCancelled { throw ConversionError.cancelled }
            try autoreleasepool {
                guard let page = document.page(at: index) else { return }
                func report(_ words: String? = nil) {
                    job.report(Double(done) / Double(candidates.count), words ?? "Reading page \(done + 1) of \(candidates.count)")
                }
                report()
                let words = try PageReader.words(in: PageReader.picture(of: page), job: job) { report($0 ? TextReader.patience : nil) }
                let new = words.filter { !TextLayer.hasText(page, at: $0) }
                guard !new.isEmpty else { return }  // Blank, a photo, or a short page whose text is already real.
                replacements.append((page, try TextLayer.page(page, adding: new)))
            }
        }
        guard !replacements.isEmpty else {
            let hasText = !(document.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            throw hasText ? ConversionError.alreadySearchable : .noTextFound
        }
        TextLayer.replace(replacements, in: document)

        guard let data = document.dataRepresentation(), let check = PDFDocument(data: data), check.pageCount == document.pageCount
        else { throw ConversionError.renderFailed }
        let url = try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) searchable", type: "pdf")
        let count = replacements.count
        return Output(url: url, note: "Read the text on \(count) \(count == 1 ? "page" : "pages")")
    }
}

extension ConversionError {
    static let alreadySearchable = ConversionError.nothingToDo("you can already select and search its text")
    static let noTextFound = ConversionError("I couldn't find any text in it")
}
