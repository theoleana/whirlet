import ConverterCore
import Foundation
import PDFKit
import PDFSupport
import ImageIO
import UniformTypeIdentifiers

public let converters: [any Converter] = [
    PDFToImages(id: "pdf-to-jpg", option: .jpg, type: .jpeg, fileExtension: "jpg"),
    PDFToImages(id: "pdf-to-png", option: .png, type: .png, fileExtension: "png"),
]

struct PDFToImages: FileConverter {
    let info: ConverterInfo
    private let type: UTType
    private let fileExtension: String

    private static let exportDPI: CGFloat = 200
    private static let maxExportSide: CGFloat = 8000

    init(id: String, option: WheelOption, type: UTType, fileExtension: String) {
        info = ConverterInfo(id: id, option: option, accepts: ["pdf"], produces: [fileExtension])
        self.type = type
        self.fileExtension = fileExtension
    }

    /// One page gives one picture beside the PDF; several give a folder of pictures.
    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        let parent = file.deletingLastPathComponent()
        if document.pageCount == 1, let page = document.page(at: 0) {
            return Output(url: try job.save(try picture(of: page, type), in: parent, name: file.baseName, type: fileExtension))
        }
        return try job.saveFolder(in: parent, name: "\(file.baseName) \(fileExtension.uppercased())") { save in
            try PDFSupport.forEachPage(of: document) { page, number in
                try save(try picture(of: page, type), "\(file.baseName) page \(number)", fileExtension)
            }
        }
    }

    private func picture(of page: PDFPage, _ type: UTType) throws -> Data {
        let box = page.bounds(for: .cropBox)
        let size = page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        guard size.width > 0, size.height > 0 else { throw ConversionError.damaged }
        let scale = min(Self.exportDPI / 72, Self.maxExportSide / max(size.width, size.height))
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
