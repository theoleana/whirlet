import ConverterCore
import CoreGraphics
import Foundation
import WebPDF

public let converters: [any Converter] = [SVGToPDF()]

/// Drawings such as logos and icons, on a page of their own shape. Lines and letters stay lines and letters, so it is sharp at any size.
struct SVGToPDF: FileConverter {
    let info = ConverterInfo(id: "svg-to-pdf", option: .pdf, accepts: ["svg"], produces: ["pdf"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let drawing = try Drawing(file)
        // The web engine prints on A4 and makes everything smaller by the same amount: 631 of its pixels fill the 505.28 points between
        // the margins. The drawing is made to fit in there, and then cut out.
        let room = CGSize(width: 620, height: 900), scale = min(room.width / drawing.size.width, room.height / drawing.size.height)
        let shown = CGSize(width: drawing.size.width * scale, height: drawing.size.height * scale), shrunk = 505.2756 / 631
        let printed = CGSize(width: shown.width * shrunk, height: shown.height * shrunk)
        guard min(printed.width, printed.height) >= 0.5 else { throw ConversionError.oddShape }
        // Shown as a picture, a drawing can't run anything or load anything, in the web engine's own rules.
        let html = """
            <!doctype html><meta charset="utf-8"><style>html, body { margin: 0; padding: 0; background: none; }
            img { display: block; width: \(shown.width)px; height: \(shown.height)px; }</style>
            <img src="data:image/svg+xml;base64,\(drawing.data.base64EncodedString())">
            """
        let page = try WebRenderer.pdf(html, folder: nil, job: job)
        let result = try Self.cut(CGRect(x: 45, y: 841.8898 - 796, width: printed.width, height: printed.height), from: page, to: drawing.pageSize)
        return Output(url: try job.save(result, beside: file, type: "pdf"), note: drawing.note)
    }

    /// The part of the first page, measured from its top left, as a page of the given size.
    static func cut(_ part: CGRect, from pdf: Data, to size: CGSize) throws -> Data {
        guard let provider = CGDataProvider(data: pdf as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { throw ConversionError.renderFailed }
        let paper = page.getBoxRect(.mediaBox), result = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: result), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw ConversionError.renderFailed }
        context.beginPDFPage(nil)
        context.clip(to: box)
        context.scaleBy(x: size.width / part.width, y: size.height / part.height)
        context.translateBy(x: -paper.minX - part.minX, y: -(paper.maxY - part.maxY))
        context.drawPDFPage(page)
        context.endPDFPage()
        context.closePDF()
        return result as Data
    }
}

extension ConversionError {
    static let notADrawing = ConversionError("it isn't a complete SVG drawing")
    static let oddShape = ConversionError("the drawing is too narrow for a page")
}
