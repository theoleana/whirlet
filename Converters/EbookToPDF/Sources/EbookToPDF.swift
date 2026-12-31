import ConverterCore
import EbookToPDF_LibMobi
import Foundation
import PDFKit
import WebPDF

public let converters: [any Converter] = [EbookToPDF()]

/// EPUB books, and Kindle books without a shop's lock. Every chapter is printed on its own, then they are put together
/// with a table of contents for the sidebar.
struct EbookToPDF: FileConverter {
    private static let unzip = Tool.system("/usr/bin/unzip")
    /// Far more than any book. Stops small files that unpack to fill the disk.
    static let largest = 2_000_000_000

    let info = ConverterInfo(id: "ebook-to-pdf", option: .pdf, accepts: ["epub", "mobi", "azw", "azw3", "prc"], produces: ["pdf"], tools: [Self.unzip],
                             settings: [TextSize.setting("Text size of ebooks")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let handle = try FileHandle(forReadingFrom: file)
        let start = try handle.read(upToCount: 68) ?? Data()
        try handle.close()
        guard !start.isEmpty else { throw ConversionError.empty }

        return try job.withTemporaryFolder { temporary in
            // As the web engine sees it: /var is a link.
            let folder = temporary.resolvingSymlinksInPath().appendingPathComponent("book")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if start.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
                try unpack(file, into: folder, job)
            } else if start.count == 68, [Data("BOOKMOBI".utf8), Data("TEXtREAd".utf8)].contains(start.suffix(8)) {
                job.report(nil, "Opening the book")
                switch mobi_unpack(file.path, folder.path) {
                case Int32(MOBI_UNPACK_OK): break
                case Int32(MOBI_UNPACK_LOCKED): throw ConversionError.lockedBook
                case Int32(MOBI_UNPACK_WRITE): throw ConversionError.cannotWrite("the disk may be full")
                default: throw ConversionError.damaged
                }
            } else {
                throw ConversionError.damaged
            }
            let book = try Book(folder)
            return Output(url: try job.save(pdf(book, folder, job), beside: file, type: "pdf"))
        }
    }

    private func unpack(_ file: URL, into folder: URL, _ job: Job) throws {
        let unzip = try Self.unzip.locate()
        // The last line of the list has the total size.
        let list = try job.run(unzip, ["-l", file.path], timeout: 60)
        guard list.status <= 1, let total = String(decoding: list.output, as: UTF8.self).split(separator: "\n").last?.split(separator: " ").first.flatMap({ Int($0) })
        else { throw ConversionError.damaged }
        guard total <= Self.largest else { throw ConversionError.hugeBook }
        // unzip itself refuses names that lead out of the folder.
        guard try job.run(unzip, ["-qq", "-o", file.path, "-d", folder.path], timeout: 300).status <= 1 else { throw ConversionError.damaged }
        // A link could point at any file on this Mac.
        for case let item as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) ?? .init()
        where try item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true { try FileManager.default.removeItem(at: item) }
    }

    private func pdf(_ book: Book, _ folder: URL, _ job: Job) throws -> Data {
        let result = PDFDocument()
        var firstPages: [String: PDFPage] = [:]
        for (index, chapter) in book.chapters.enumerated() {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(Double(index) / Double(book.chapters.count), "Laying out the pages")
            guard let html = book.html(chapter) else { continue }
            let data = try WebRenderer.pdf(TextSize.apply(job.setting("text-size"), to: html), folder: folder, job: job)
            guard let part = PDFDocument(data: data) else { throw ConversionError.renderFailed }
            for number in 0..<part.pageCount {
                guard let page = part.page(at: number) else { continue }
                result.insert(page, at: result.pageCount)
                if number == 0 { firstPages[chapter] = page }
            }
        }
        guard result.pageCount > 0 else { throw ConversionError.emptyBook }

        func top(_ page: PDFPage) -> PDFDestination { PDFDestination(page: page, at: CGPoint(x: 0, y: page.bounds(for: .mediaBox).height)) }
        // Links between chapters pointed at files; make them jump to the chapter's first page.
        for number in 0..<result.pageCount {
            guard let page = result.page(at: number) else { continue }
            for link in page.annotations where link.type == "Link" {
                guard let url = link.url ?? (link.action as? PDFActionURL)?.url, url.scheme == "fileconverter" else { continue }
                if let target = firstPages[String(url.path.dropFirst())] {
                    link.url = nil
                    link.action = PDFActionGoTo(destination: top(target))
                } else { page.removeAnnotation(link) }
            }
        }
        let outline = PDFOutline()
        var marked: Set<String> = []
        for (title, chapter) in book.contents where !title.isEmpty {
            // Several entries in one chapter would all go to the same page.
            guard let page = firstPages[chapter], marked.insert(chapter).inserted else { continue }
            let entry = PDFOutline()
            entry.label = title
            entry.destination = top(page)
            outline.insertChild(entry, at: outline.numberOfChildren)
        }
        if outline.numberOfChildren > 0 { result.outlineRoot = outline }
        result.documentAttributes = [PDFDocumentAttribute.titleAttribute: book.title, PDFDocumentAttribute.authorAttribute: book.author].filter { !$0.value.isEmpty }
        guard let data = result.dataRepresentation() else { throw ConversionError.renderFailed }
        return data
    }
}

extension ConversionError {
    static let lockedBook = ConversionError("it's locked by the shop it came from, so only that shop's app can open it")
    static let hugeBook = ConversionError("it would unpack to more than 2 GB, so I left it alone")
    static let emptyBook = ConversionError("the book has no pages")
}
