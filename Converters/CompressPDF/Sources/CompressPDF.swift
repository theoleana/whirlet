import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [CompressPDF()]

struct CompressPDF: FileConverter {
    let info = ConverterInfo(
        id: "compress-pdf",
        option: WheelOption(id: "compress", title: "Compress", symbol: "arrow.down.right.and.arrow.up.left", order: 200,
                            failureTitle: "Couldn't make {files} smaller", group: .tools),
        accepts: ["pdf"], produces: ["pdf"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let original = try Data(contentsOf: file)
        let smaller = try PictureQuality.usual.applied(to: document, job: job)
        // A saving under 3% isn't worth a second file.
        guard Double(smaller.count) < Double(original.count) * 0.97 else { throw ConversionError.alreadySmall }
        guard let check = PDFDocument(data: smaller), check.pageCount == document.pageCount else { throw ConversionError.renderFailed }
        let url = try job.save(smaller, in: file.deletingLastPathComponent(), name: "\(file.baseName) compressed", type: "pdf")
        return Output(url: url, note: "\(size(original.count)) → \(size(smaller.count))")
    }

    private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

extension ConversionError {
    static let alreadySmall = ConversionError("it's already about as small as it gets, so nothing was saved")
}
