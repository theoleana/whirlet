import ConverterCore
import Foundation
import PDFKit
import PDFSupport

/// Draws something on top of every page. PDFKit writes the pages through `StampedPage`, so text stays text, and links,
/// notes and the table of contents stay as they are.
enum Stamp {
    typealias Drawing = (CGContext) -> Void
    private static let maker = StampedPages()

    /// PDFKit makes each page once, so it must know which class to use before anyone asks for a page.
    static func open(_ file: URL) throws -> PDFDocument {
        let document = try PDFSupport.open(file)
        document.delegate = maker
        return document
    }

    /// `document` must come from `open`. `drawing` gets each page's index and shape, and draws in points from the bottom left of the page as shown.
    static func add(to document: PDFDocument, job: Job, _ words: String, drawing: (Int, PageView) -> Drawing) throws -> Data {
        var pages: [StampedPage] = []  // Keeps them alive, with what they are to draw.
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) as? StampedPage else { throw ConversionError.renderFailed }
            let view = PageView(page), draw = drawing(index, view), count = document.pageCount
            page.stamp = { context in
                context.saveGState()
                context.concatenate(view.toShown.inverted())
                draw(context)
                context.restoreGState()
                job.report(Double(index + 1) / Double(count), words)
            }
            page.isStopped = { job.isCancelled }
            pages.append(page)
        }
        let data = document.dataRepresentation()
        pages.forEach { $0.stamp = nil }
        if job.isCancelled { throw ConversionError.cancelled }
        guard let data, PDFDocument(data: data)?.pageCount == document.pageCount else { throw ConversionError.renderFailed }
        return data
    }
}

private final class StampedPages: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { StampedPage.self }
}

private final class StampedPage: PDFPage {
    // Both must be optional: PDFKit makes the pages without giving properties their first values.
    var stamp: Stamp.Drawing?
    var isStopped: (() -> Bool)?

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        if isStopped?() == true { return }  // The result is thrown away anyway.
        super.draw(with: box, to: context)
        stamp?(context)
    }
}

/// A page the way a reader sees it: turned, and only its visible part.
struct PageView {
    let size: CGSize
    /// From the page's own coordinates.
    let toShown: CGAffineTransform

    init(_ page: PDFPage) {
        let box = page.bounds(for: .cropBox), move = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        let turned = CGSize(width: box.height, height: box.width)
        switch ((page.rotation % 360) + 360) % 360 {
        case 90: (size, toShown) = (turned, move.concatenating(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: box.width)))
        case 180: (size, toShown) = (box.size, move.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: box.width, ty: box.height)))
        case 270: (size, toShown) = (turned, move.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: box.height, ty: 0)))
        default: (size, toShown) = (box.size, move)
        }
    }
}
