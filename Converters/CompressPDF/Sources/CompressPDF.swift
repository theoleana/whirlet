import ConverterCore
import Foundation
import PDFKit
import PDFSupport
import Quartz

public let converters: [any Converter] = [CompressPDF()]

struct CompressPDF: FileConverter {
    let info = ConverterInfo(
        id: "compress-pdf",
        option: WheelOption(id: "compress", title: "Compress", symbol: "arrow.down.right.and.arrow.up.left", order: 200,
                            failureTitle: "Couldn't make {files} smaller", group: .tools),
        accepts: ["pdf"], produces: ["pdf"])

    /// Re-encodes pictures as JPEG at up to 150 dots per inch. Text, links and drawings stay as they are.
    /// (PDFKit's own "optimize images" options leave the pictures of an existing PDF untouched.)
    private func compressionFilter() -> QuartzFilter? {
        QuartzFilter(properties: [
            "Name": "File Converter", "FilterType": 1, "Domains": ["Applications": true],
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "ImageCompression": "ImageJPEGCompress", "Compression Quality": 0.75,
                "ImageScaleSettings": ["ImageResolution": 150, "ImageSizeMax": 4000, "ImageSizeMin": 0, "ImageScaleInterpolate": true],
            ] as [String: Any]]],
        ])
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let original = try Data(contentsOf: file)
        let smaller: Data = try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("small.pdf")
            guard let filter = compressionFilter(),
                  document.write(to: result, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])
            else { throw ConversionError.renderFailed }
            return try Data(contentsOf: result)
        }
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
