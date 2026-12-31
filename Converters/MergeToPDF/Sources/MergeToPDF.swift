import ConverterCore
import Foundation
import PDFKit
import PDFSupport
import ImagePDF

public let converters: [any Converter] = [MergeToPDF()]

/// Joins pictures and PDFs into one PDF.
struct MergeToPDF: CombiningConverter {
    let info = ConverterInfo(
        id: "merge-to-pdf",
        option: WheelOption(id: "merge", title: "Merge", symbol: "square.stack.3d.up", order: 900, group: .pages),
        accepts: ["pdf"] + ImagePDF.types, produces: ["pdf"], settings: [ImagePDF.paperSetting("Page size for photos", note: "Pages from PDFs stay as they are.")])
    let minimumFiles = 2

    /// By name, the way Finder sorts names ("page 2" before "page 10").
    static func order(_ files: [URL]) -> [URL] {
        files.sorted {
            let order = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
    }

    func combine(_ files: [URL], job: Job) -> [ConversionResult] {
        var good: [(URL, Data)] = []
        var failures: [ConversionResult] = []
        for file in Self.order(files) {
            let part: Result<Data, ConversionError> = ConversionError.catching {
                if job.isCancelled { throw ConversionError.cancelled }
                try Inputs.check(file)
                guard file.pathExtension.lowercased() == "pdf" else { return try ImagePDF.pdfData(for: file, paper: job.setting("paper")) }
                _ = try PDFSupport.open(file)
                return try Data(contentsOf: file)
            }
            switch part {
            case .success(let data): good.append((file, data))
            case .failure(let error): failures.append(ConversionResult(source: file, outcome: .failure(error)))
            }
        }
        guard good.count >= minimumFiles else {
            return failures + good.map { ConversionResult(source: $0.0, outcome: .failure(.nothingToMerge)) }
        }
        let merged = ConversionError.catching { try merge(good.map(\.1), in: good[0].0.deletingLastPathComponent(), job: job) }
        return [ConversionResult(source: good[0].0, outcome: merged)] + failures
    }

    private func merge(_ parts: [Data], in folder: URL, job: Job) throws -> Output {
        let merged = PDFDocument()
        for part in parts {
            guard let document = PDFDocument(data: part) else { throw ConversionError.renderFailed }
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index)?.copy() as? PDFPage else { throw ConversionError.renderFailed }
                merged.insert(page, at: merged.pageCount)
            }
        }
        guard let data = merged.dataRepresentation() else { throw ConversionError.renderFailed }
        return Output(url: try job.save(data, in: folder, name: "Merged", type: "pdf"))
    }
}

extension ConversionError {
    static let nothingToMerge = ConversionError("merging needs at least two readable files")
}
