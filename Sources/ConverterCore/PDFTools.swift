import AppKit
import ImageIO
import PDFKit
import Quartz
import UniformTypeIdentifiers

enum PDFTools {
    static let exportDPI: CGFloat = 200
    static let maxExportSide: CGFloat = 8000

    // MARK: Opening

    static func checkedData(_ file: URL) throws -> Data {
        _ = try open(file)
        return try Data(contentsOf: file)
    }

    private static func open(_ file: URL) throws -> PDFDocument {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw ConversionError.unreadable("it can't be read") }
        guard !data.isEmpty else { throw ConversionError.empty }
        // macOS quietly repairs cut-off PDFs by dropping pages, so insist on the end marker.
        guard data.suffix(4096).range(of: Data("%%EOF".utf8)) != nil, let document = PDFDocument(data: data)
        else { throw ConversionError.damaged }
        guard !document.isLocked else { throw ConversionError.passwordProtected }
        guard document.pageCount > 0 else { throw ConversionError.damaged }
        return document
    }

    // MARK: Compress

    /// Re-encodes pictures as JPEG at up to 150 dots per inch. Text, links and drawings stay as they are.
    /// (PDFKit's own "optimize images" options leave the pictures of an existing PDF untouched.)
    private static func compressionFilter() -> QuartzFilter? {
        QuartzFilter(properties: [
            "Name": "File Converter", "FilterType": 1, "Domains": ["Applications": true],
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "ImageCompression": "ImageJPEGCompress", "Compression Quality": 0.75,
                "ImageScaleSettings": ["ImageResolution": 150, "ImageSizeMax": 4000, "ImageSizeMin": 0, "ImageScaleInterpolate": true],
            ] as [String: Any]]],
        ])
    }

    static func compress(_ file: URL) throws -> Output {
        let document = try open(file)
        let original = try Data(contentsOf: file)
        let smaller: Data = try OutputFile.withTemporaryFolder { folder in
            let result = folder.appendingPathComponent("small.pdf")
            guard let filter = compressionFilter(),
                  document.write(to: result, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])
            else { throw ConversionError.renderFailed }
            return try Data(contentsOf: result)
        }
        // A saving under 3% isn't worth a second file.
        guard Double(smaller.count) < Double(original.count) * 0.97 else { throw ConversionError.alreadySmall }
        guard let check = PDFDocument(data: smaller), check.pageCount == document.pageCount else { throw ConversionError.renderFailed }
        let url = try OutputFile.write(smaller, in: file.deletingLastPathComponent(), baseName: "\(file.baseName) compressed", fileExtension: "pdf")
        return Output(url: url, note: "\(size(original.count)) → \(size(smaller.count))")
    }

    private static func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    // MARK: Split, export, text, merge

    static func split(_ file: URL) throws -> Output {
        let document = try open(file)
        guard document.pageCount > 1 else { throw ConversionError.onlyOnePage }
        return try OutputFile.makeFolder(in: file.deletingLastPathComponent(), baseName: "\(file.baseName) pages") { save in
            try forEachPage(of: document) { page, number in
                let single = PDFDocument()
                guard let copy = page.copy() as? PDFPage else { throw ConversionError.renderFailed }
                single.insert(copy, at: 0)
                guard let data = single.dataRepresentation() else { throw ConversionError.renderFailed }
                try save(data, "\(file.baseName) page \(number)", "pdf")
            }
        }
    }

    /// One page gives one picture beside the PDF; several give a folder of pictures.
    static func exportPages(_ file: URL, as type: UTType) throws -> Output {
        let document = try open(file)
        let fileExtension = type == .png ? "png" : "jpg"
        let parent = file.deletingLastPathComponent()
        if document.pageCount == 1, let page = document.page(at: 0) {
            return Output(url: try OutputFile.write(try picture(of: page, type), in: parent, baseName: file.baseName, fileExtension: fileExtension))
        }
        return try OutputFile.makeFolder(in: parent, baseName: "\(file.baseName) \(fileExtension.uppercased())") { save in
            try forEachPage(of: document) { page, number in
                try save(try picture(of: page, type), "\(file.baseName) page \(number)", fileExtension)
            }
        }
    }

    static func extractText(_ file: URL) throws -> Output {
        let document = try open(file)
        let pages = (0..<document.pageCount).map { document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let text = pages.filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !text.isEmpty else { throw ConversionError.noText }
        return Output(url: try OutputFile.write(Data((text + "\n").utf8), in: file.deletingLastPathComponent(), baseName: file.baseName, fileExtension: "txt"))
    }

    static func merge(_ parts: [Data], in folder: URL) throws -> Output {
        let merged = PDFDocument()
        for part in parts {
            guard let document = PDFDocument(data: part) else { throw ConversionError.renderFailed }
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index)?.copy() as? PDFPage else { throw ConversionError.renderFailed }
                merged.insert(page, at: merged.pageCount)
            }
        }
        guard let data = merged.dataRepresentation() else { throw ConversionError.renderFailed }
        return Output(url: try OutputFile.write(data, in: folder, baseName: "Merged", fileExtension: "pdf"))
    }

    /// Page numbers get leading zeros ("01") so that the files sort in order everywhere.
    private static func forEachPage(of document: PDFDocument, _ body: (PDFPage, String) throws -> Void) throws {
        let digits = String(document.pageCount).count
        for index in 0..<document.pageCount {
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.damaged }
                try body(page, String(format: "%0\(digits)d", index + 1))
            }
        }
    }

    private static func picture(of page: PDFPage, _ type: UTType) throws -> Data {
        let box = page.bounds(for: .cropBox)
        let size = page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        guard size.width > 0, size.height > 0 else { throw ConversionError.damaged }
        let scale = min(exportDPI / 72, maxExportSide / max(size.width, size.height))
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ConversionError.renderFailed }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        context.interpolationQuality = .high
        page.draw(with: .cropBox, to: context)

        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw ConversionError.renderFailed }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.9,
            kCGImagePropertyDPIWidth: scale * 72, kCGImagePropertyDPIHeight: scale * 72,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.renderFailed }
        return data as Data
    }
}
