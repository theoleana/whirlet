import ConverterCore
import Foundation
import PDFKit

/// Shared by the converters that read PDFs.
public enum PDFSupport {
    /// Opens a PDF, or says why it can't be used: empty, damaged, cut off or locked.
    public static func open(_ file: URL) throws -> PDFDocument {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw ConversionError.unreadable("it can't be read") }
        guard !data.isEmpty else { throw ConversionError.empty }
        // macOS quietly repairs cut-off PDFs by dropping pages, so insist on the end marker.
        guard data.suffix(4096).range(of: Data("%%EOF".utf8)) != nil, let document = PDFDocument(data: data)
        else { throw ConversionError.damaged }
        guard !document.isLocked else { throw ConversionError.passwordProtected }
        guard document.pageCount > 0 else { throw ConversionError.damaged }
        return document
    }

    /// Page numbers get leading zeros ("01") so that the files sort in order everywhere.
    public static func forEachPage(of document: PDFDocument, _ body: (PDFPage, String) throws -> Void) throws {
        let digits = String(document.pageCount).count
        for index in 0..<document.pageCount {
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.damaged }
                try body(page, String(format: "%0\(digits)d", index + 1))
            }
        }
    }
}
