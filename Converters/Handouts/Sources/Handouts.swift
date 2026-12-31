import ConverterCore
import CoreGraphics
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [Handout(perSheet: 2), Handout(perSheet: 4)]

/// Puts 2 or 4 pages of a PDF on each A4 sheet, for printing. Text and drawings stay sharp.
struct Handout: FileConverter {
    let perSheet: Int
    let info: ConverterInfo

    init(perSheet: Int) {
        self.perSheet = perSheet
        info = ConverterInfo(
            id: "handout-\(perSheet)",
            option: WheelOption(id: "handout-\(perSheet)", title: "\(perSheet) per page",
                                symbol: perSheet == 2 ? "rectangle.split.1x2" : "rectangle.split.2x2", order: 320 + perSheet, group: .pages),
            accepts: ["pdf"], produces: ["pdf"], settings: [
                ConverterSetting(id: "paper", title: "Paper", choices: [.init("a4", "A4", "210 × 297 mm"), .init("letter", "US Letter", "8.5 × 11 in")], usual: "a4"),
                ConverterSetting(id: "frames", title: "Frames", choices: [.init("on", "On", "a thin line around pages"), .init("off", "Off", "no lines")], usual: "on"),
            ])
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        guard document.pageCount > 1 else { throw ConversionError.onlyOnePage }
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0) }
        guard pages.count == document.pageCount else { throw ConversionError.damaged }

        let layout = Layout.best(for: pages.map(\.shownSize), perSheet: perSheet, paper: job.setting("paper") == "letter" ? Layout.letter : Layout.a4)
        let framed = job.setting("frames") != "off", data = NSMutableData()
        var paper = CGRect(origin: .zero, size: layout.paper)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &paper, nil)
        else { throw ConversionError.renderFailed }
        for start in stride(from: 0, to: pages.count, by: perSheet) {
            if job.isCancelled { throw ConversionError.cancelled }
            autoreleasepool {
                context.beginPDFPage(nil)
                for (cell, page) in zip(layout.cells, pages[start..<min(start + perSheet, pages.count)]) { draw(page, in: cell, framed: framed, context) }
                context.endPDFPage()
            }
        }
        context.closePDF()

        let sheets = (pages.count + perSheet - 1) / perSheet
        guard PDFDocument(data: data as Data)?.pageCount == sheets else { throw ConversionError.renderFailed }
        let url = try job.save(data as Data, in: file.deletingLastPathComponent(), name: "\(file.baseName) \(perSheet) per page", type: "pdf")
        return Output(url: url, note: "\(pages.count) pages on \(sheets) \(sheets == 1 ? "sheet" : "sheets")")
    }

    private func draw(_ page: PDFPage, in cell: CGRect, framed: Bool, _ context: CGContext) {
        let size = page.shownSize
        guard size.width > 0, size.height > 0 else { return }
        let scale = min(cell.width / size.width, cell.height / size.height)
        let frame = CGRect(x: cell.midX - size.width * scale / 2, y: cell.midY - size.height * scale / 2,
                           width: size.width * scale, height: size.height * scale)
        context.saveGState()
        context.clip(to: frame)
        context.translateBy(x: frame.minX, y: frame.minY)
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)  // Turns rotated pages the right way up and includes notes.
        context.restoreGState()
        guard framed else { return }
        context.setStrokeColor(gray: 0.6, alpha: 1)
        context.setLineWidth(0.5)
        context.stroke(frame)
    }
}

extension PDFPage {
    /// The page's size as a reader shows it.
    var shownSize: CGSize {
        let size = bounds(for: .cropBox).size
        return rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }
}

/// Where the pages go on a sheet: across first, then down.
struct Layout: Equatable {
    let paper: CGSize
    let cells: [CGRect]

    static let a4 = CGSize(width: 595.28, height: 841.89), letter = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 28, gap: CGFloat = 16

    /// Turns the sheet and the grid whichever way shows the pages biggest.
    static func best(for pages: [CGSize], perSheet: Int, paper sheet: CGSize = a4) -> Layout {
        let grids = perSheet == 2 ? [(1, 2), (2, 1)] : [(2, 2)]
        let choices = [sheet, CGSize(width: sheet.height, height: sheet.width)].flatMap { paper in
            grids.map { Layout(paper: paper, columns: $0.0, rows: $0.1) }
        }
        func shown(_ layout: Layout) -> CGFloat {
            pages.reduce(0) { sum, page in
                guard page.width > 0, page.height > 0 else { return sum }
                let scale = min(layout.cells[0].width / page.width, layout.cells[0].height / page.height)
                return sum + scale * scale * page.width * page.height
            }
        }
        return choices.dropFirst().reduce(choices[0]) { shown($1) > shown($0) + 0.01 ? $1 : $0 }
    }

    init(paper: CGSize, columns: Int, rows: Int) {
        self.paper = paper
        let width = (paper.width - 2 * Self.margin - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)
        let height = (paper.height - 2 * Self.margin - CGFloat(rows - 1) * Self.gap) / CGFloat(rows)
        cells = (0..<rows * columns).map { index in
            CGRect(x: Self.margin + CGFloat(index % columns) * (width + Self.gap),
                   y: paper.height - Self.margin - height - CGFloat(index / columns) * (height + Self.gap),
                   width: width, height: height)
        }
    }
}

extension ConversionError {
    static let onlyOnePage = ConversionError("it only has one page")
}
