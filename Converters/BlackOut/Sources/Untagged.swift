import ConverterCore
import PDFKit

/// Many PDFs carry a hidden outline of their contents for screen readers, which can repeat the text of any page. macOS takes it along
/// when it draws a page into a new PDF. There is no switch for that, so the pages are drawn once more from a copy in which the
/// outline can't be found.
enum Untagged {
    private static let name = "/StructTreeRoot", other = "/NoStructureTre"  // Equally long, so that nothing in the file moves.

    /// Nil if the document has no such outline. The covered pages are left empty.
    static func copy(of document: PDFDocument, without covered: Set<Int>, job: Job) throws -> PDFDocument? {
        var tree: CGPDFObjectRef?
        guard let catalog = document.documentRef?.catalog, CGPDFDictionaryGetObject(catalog, "StructTreeRoot", &tree) else { return nil }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw ConversionError.renderFailed }
        for index in 0..<document.pageCount {
            if job.isCancelled { throw ConversionError.cancelled }
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.damaged }
                var sheet = CGRect(origin: .zero, size: CoveredPage.shownSize(page))
                context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &sheet, count: MemoryLayout<CGRect>.size)] as CFDictionary)
                if !covered.contains(index) { page.draw(with: .cropBox, to: context) }
                context.endPDFPage()
            }
        }
        context.closePDF()
        var bytes = data as Data, from = bytes.startIndex
        while let place = bytes.range(of: Data(name.utf8), in: from..<bytes.endIndex) {
            bytes.replaceSubrange(place, with: Data(other.utf8))
            from = place.upperBound
        }
        guard let copy = PDFDocument(data: bytes), copy.pageCount == document.pageCount else { throw ConversionError.renderFailed }
        return copy
    }
}
