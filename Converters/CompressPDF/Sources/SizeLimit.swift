import ConverterCore
import Foundation
import PDFKit
import PDFSupport

struct PDFSizeLimit: FileConverter {
    let info = ConverterInfo(id: "pdf-size-limit", option: .sizeLimit, accepts: ["pdf"], produces: ["pdf"])

    func input(for files: [URL]) throws -> InputRequest? { .sizeLimit() }

    func convert(_ file: URL, job: Job) throws -> Output { try SizeLimit.convert(file, limit: job.sizeLimit(), job: job) }
}

/// Makes a PDF fit under a size, such as 10 MB for an upload, losing as little picture quality as it can.
enum SizeLimit {
    /// From best to smallest.
    static let steps = [(200, 0.8), (150, 0.75), (130, 0.65), (110, 0.55), (96, 0.45), (80, 0.35), (72, 0.25), (50, 0.2)]
        .map { PictureQuality(resolution: $0.0, quality: $0.1) }

    /// `limit` is in bytes; 1 MB is 1,000,000 of them, as in Finder and on most upload pages.
    static func convert(_ file: URL, limit: Int, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let original = try Data(contentsOf: file, options: .mappedIfSafe).count
        guard original > limit else { throw ConversionError.alreadyUnder(limit) }

        // Halve the choices each time: with 8 steps that is at most 4 tries, which matters for long PDFs.
        var best: Data?, smallest = original, low = 0, high = steps.count - 1, tries = 0.0
        while low <= high {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(tries / 4, "Making the PDF smaller")
            tries += 1
            let middle = (low + high) / 2
            let data = try autoreleasepool { try steps[middle].applied(to: document, job: job) }
            smallest = min(smallest, data.count)
            if data.count <= limit { best = data; high = middle - 1 } else { low = middle + 1 }
        }
        if job.isCancelled { throw ConversionError.cancelled }
        guard let best else { throw ConversionError.cannotFit(limit, smallest: smallest) }
        guard let check = PDFDocument(data: best), check.pageCount == document.pageCount else { throw ConversionError.renderFailed }
        let url = try job.save(best, in: file.deletingLastPathComponent(), name: "\(file.baseName) under \(words(limit))", type: "pdf")
        return Output(url: url, note: "\(words(original)) → \(words(best.count))")
    }

    static func words(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

extension ConversionError {
    static func alreadyUnder(_ limit: Int) -> ConversionError { .nothingToDo("it's already under \(SizeLimit.words(limit))") }
    static func cannotFit(_ limit: Int, smallest: Int) -> ConversionError {
        .init("the smallest I can make it is \(SizeLimit.words(smallest)), so nothing was saved. Splitting it may help")
    }
}
