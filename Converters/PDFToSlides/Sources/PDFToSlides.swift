import ConverterCore
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import PDFSupport
import UniformTypeIdentifiers

public let converters: [any Converter] = [PDFToSlides()]

/// A presentation with a slide for each page. The slide is a picture of the page, so it looks the same, and the page's words are in the speaker notes.
struct PDFToSlides: FileConverter {
    let info = ConverterInfo(
        id: "pdf-to-powerpoint", option: WheelOption(id: "powerpoint", title: "PowerPoint", symbol: "play.rectangle", order: 355, makes: "pptx"),
        accepts: ["pdf"], produces: ["pptx"])

    /// Sharp on a 4K screen, without making a long presentation huge.
    private static let longestSide: CGFloat = 2880

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        guard let first = document.page(at: 0) else { throw ConversionError.damaged }
        var slides = Presentation(slideSize: Self.size(of: first)), hasWords = false
        for index in 0..<document.pageCount {
            guard !job.isCancelled else { throw ConversionError.cancelled }
            job.report(Double(index) / Double(document.pageCount), "Making the slides")
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.damaged }
                let words = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !words.isEmpty { hasWords = true }
                let (picture, type) = try Self.picture(of: page)
                try slides.add(picture, type: type, size: Self.size(of: page), notes: words)
            }
        }
        let result = try slides.finish()
        return Output(url: try job.save(result, beside: file, type: "pptx"),
                      note: "Each slide is a picture of its page" + (hasWords ? ", with the words in the notes" : ""))
    }

    /// As people see the page, so after turning it.
    static func size(of page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    private static func picture(of page: PDFPage) throws -> (Data, String) {
        let size = size(of: page)
        guard size.width > 0, size.height > 0 else { throw ConversionError.damaged }
        let scale = longestSide / max(size.width, size.height)
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ConversionError.renderFailed }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        context.interpolationQuality = .high
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { throw ConversionError.renderFailed }
        // Text and drawings are small and perfect as PNG. Photos would be huge, so those become JPEG.
        let png = try encoded(image, .png), jpg = try encoded(image, .jpeg)
        return Double(png.count) <= Double(jpg.count) * 1.3 ? (png, "png") : (jpg, "jpg")
    }

    private static func encoded(_ image: CGImage, _ type: UTType) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw ConversionError.renderFailed }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.renderFailed }
        return data as Data
    }
}
