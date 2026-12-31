import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [DarkPDF()]

/// Light words on a dark page. Photos keep their colours.
struct DarkPDF: FileConverter {
    let info = ConverterInfo(
        id: "dark-pdf",
        option: WheelOption(id: "dark", title: "Dark", symbol: "moon", order: 335, failureTitle: "Couldn't darken {files}", group: .pages),
        accepts: ["pdf"], produces: ["pdf"],
        settings: [ConverterSetting(id: "paper", title: "Colour of the pages", choices: [
            .init("black", "Black", "darkest"), .init("dark", "Dark grey", "softer"), .init("grey", "Grey", "softest"),
        ], usual: "dark")])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file), count = document.pageCount
        document.delegate = Self.maker  // PDFKit makes each page once, so it must know our class before anyone asks for a page.
        var pages: [DarkenedPage] = []
        for index in 0..<count {
            guard let page = document.page(at: index) as? DarkenedPage else { throw ConversionError.renderFailed }
            page.isStopped = { job.isCancelled }
            page.paper = ["black": 0, "grey": 0.2][job.setting("paper")] ?? 0.11
            page.isDrawn = { job.report(Double(index + 1) / Double(count), "Darkening the pages") }
            pages.append(page)
        }
        let data = document.dataRepresentation()
        let looks = pages.map(\.look)
        pages.forEach { ($0.isStopped, $0.isDrawn) = (nil, nil) }
        if job.isCancelled { throw ConversionError.cancelled }
        guard !looks.contains(where: { $0 == nil }), let data, PDFDocument(data: data)?.pageCount == count else { throw ConversionError.renderFailed }
        let same = looks.filter { $0?.isDarkened == false }.count
        guard same < count else { throw ConversionError.nothingToDarken }

        var notes: [String] = []
        if same > 0 { notes.append("\(same) \(same == 1 ? "page was" : "pages were") dark already or a photo, and stayed the same") }
        if looks.contains(where: { $0?.isDarkenedScan == true }) { notes.append("On scanned pages, photos are darkened too") }
        let url = try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) dark", type: "pdf")
        return Output(url: url, note: notes.isEmpty ? nil : notes.joined(separator: ". "))
    }

    private static let maker = DarkenedPages()
}

private final class DarkenedPages: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { DarkenedPage.self }
}

/// PDFKit writes the file through this, so words stay words, and links, notes and the table of contents stay as they are.
private final class DarkenedPage: PDFPage {
    // All optional: PDFKit makes the pages without giving properties their first values.
    var isStopped: (() -> Bool)?
    var isDrawn: (() -> Void)?
    var look: PageLook?
    var paper: CGFloat?

    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        guard let isStopped else { return super.draw(with: box, to: context) }
        if isStopped() { return }  // The result is thrown away anyway.
        autoreleasepool {
            let look = self.look ?? PageLook(self)
            self.look = look
            guard let look, look.isDarkened else { return super.draw(with: box, to: context) }
            context.saveGState()
            context.setFillColor(.white)
            context.fill(look.sheet)
            context.restoreGState()
            super.draw(with: box, to: context)
            look.darken(context, paper: paper ?? 0.11)
        }
        isDrawn?()
    }
}

extension ConversionError {
    static let nothingToDarken = ConversionError.nothingToDo("its pages are dark already, or they are photos, which keep their colours")
}
