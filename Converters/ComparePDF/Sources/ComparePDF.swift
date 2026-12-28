import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [ComparePDF()]

/// Puts the changed pages of two versions side by side: the older left with what went in red, the newer right with what came in green.
struct ComparePDF: CombiningConverter {
    let info = ConverterInfo(
        id: "compare-pdf",
        option: WheelOption(id: "compare", title: "Compare", symbol: "arrow.left.arrow.right", order: 340,
                            failureTitle: "Couldn't compare {files}", group: .pages),
        accepts: ["pdf"], produces: ["pdf"])
    let minimumFiles = 2, maximumFiles = 2

    func input(for files: [URL]) throws -> InputRequest? {
        guard files.count == 2 else { throw ConversionError.needsTwo }
        return nil
    }

    func combine(_ files: [URL], job: Job) -> [ConversionResult] {
        var opened: [(url: URL, document: PDFDocument)] = [], failures: [ConversionResult] = []
        for file in files {
            switch ConversionError.catching({ () -> PDFDocument in
                try Inputs.check(file)
                return try PDFSupport.open(file)
            }) {
            case .success(let document): opened.append((file, document))
            case .failure(let error): failures.append(ConversionResult(source: file, outcome: .failure(error)))
            }
        }
        guard failures.isEmpty else { return failures }
        guard opened.count == 2 else { return files.map { ConversionResult(source: $0, outcome: .failure(.needsTwo)) } }
        if Self.isNewer(opened[0], than: opened[1]) { opened.swapAt(0, 1) }
        let (old, new) = (opened[0], opened[1])
        return [ConversionResult(source: new.url, outcome: ConversionError.catching {
            let comparison = try Comparison(old: old.document, new: new.document, job: job)
            guard !comparison.changed.isEmpty else { throw ConversionError.noDifference }
            let data = try Spreads.pdf(comparison, names: (old.url.lastPathComponent, new.url.lastPathComponent), job: job)
            let url = try job.save(data, in: new.url.deletingLastPathComponent(), name: "\(new.url.baseName) changes", type: "pdf")
            let count = comparison.changed.count
            return Output(url: url, note: "\(count) \(count == 1 ? "page" : "pages") changed since \(old.url.lastPathComponent)")
        })]
    }

    /// By the dates inside the PDFs, which survive copying and downloading, then by the dates of the files, then by name.
    static func isNewer(_ a: (url: URL, document: PDFDocument), than b: (url: URL, document: PDFDocument)) -> Bool {
        func inside(_ document: PDFDocument) -> Date? {
            (document.documentAttributes?[PDFDocumentAttribute.modificationDateAttribute] ?? document.documentAttributes?[PDFDocumentAttribute.creationDateAttribute]) as? Date
        }
        func onDisk(_ url: URL) -> Date? { try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        for (first, second) in [(inside(a.document), inside(b.document)), (onDisk(a.url), onDisk(b.url))] {
            if let first, let second, abs(first.timeIntervalSince(second)) >= 1 { return first > second }
        }
        return a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedDescending
    }
}

extension ConversionError {
    static let needsTwo = ConversionError("comparing needs exactly two PDFs")
    static let noDifference = ConversionError("I found no difference between these two PDFs, so nothing was saved")
}
