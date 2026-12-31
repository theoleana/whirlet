import ConverterCore
import Foundation
import PDFKit
import Quartz

/// How far the pictures in a PDF are reduced.
struct PictureQuality {
    /// Dots per inch, at most.
    let resolution: Int
    /// JPEG quality, from 0 to 1.
    let quality: Double

    static let usual = PictureQuality(resolution: 150, quality: 0.75)
    /// The other choices in Settings.
    static let named = ["smallest": PictureQuality(resolution: 100, quality: 0.6), "sharper": PictureQuality(resolution: 200, quality: 0.8)]

    /// Re-encodes pictures as JPEG. Text, links and drawings stay as they are.
    /// (PDFKit's own "optimize images" options leave the pictures of an existing PDF untouched.)
    func applied(to document: PDFDocument, job: Job) throws -> Data {
        let filter = QuartzFilter(properties: [
            "Name": "File Converter", "FilterType": 1, "Domains": ["Applications": true],
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "ImageCompression": "ImageJPEGCompress", "Compression Quality": quality,
                "ImageScaleSettings": ["ImageResolution": resolution, "ImageSizeMax": 4000, "ImageSizeMin": 0, "ImageScaleInterpolate": true],
            ] as [String: Any]]],
        ])
        return try job.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("small.pdf")
            guard let filter, document.write(to: result, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])
            else { throw ConversionError.renderFailed }
            return try Data(contentsOf: result)
        }
    }
}
