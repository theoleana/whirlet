import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [CompressPDF(), PDFSizeLimit()]

struct CompressPDF: FileConverter {
    let info = ConverterInfo(
        id: "compress-pdf",
        option: .compress,
        accepts: ["pdf"], produces: ["pdf"],
        settings: [ConverterSetting(id: "quality", title: "Compress PDFs", choices: [
            .init("smallest", "Smallest", "100 dpi"), .init("balanced", "Balanced", "150 dpi"), .init("sharper", "Sharper", "200 dpi"),
        ], usual: "balanced", note: "For pictures inside the PDF. Text always stays sharp.")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let original = try Data(contentsOf: file)
        let smaller = try (PictureQuality.named[job.setting("quality")] ?? .usual).applied(to: document, job: job)
        // A saving under 3% isn't worth a second file.
        guard Double(smaller.count) < Double(original.count) * 0.97 else { throw ConversionError.alreadySmall }
        guard let check = PDFDocument(data: smaller), check.pageCount == document.pageCount else { throw ConversionError.renderFailed }
        let url = try job.save(smaller, in: file.deletingLastPathComponent(), name: "\(file.baseName) compressed", type: "pdf")
        return Output(url: url, note: "\(size(original.count)) → \(size(smaller.count))")
    }

    private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

extension ConversionError {
    static let alreadySmall = ConversionError.nothingToDo("it's already about as small as it gets, so nothing was saved")
}
