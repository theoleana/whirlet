import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [CropPDF()]

/// Trims white margins, so that the text is bigger on a small screen. Nothing is redrawn: pages only show less.
struct CropPDF: FileConverter {
    let info = ConverterInfo(
        id: "crop-pdf",
        option: WheelOption(id: "crop-margins", title: "Crop", symbol: "crop", order: 295,
                            failureTitle: "Couldn't crop {files}", group: .pages),
        accepts: ["pdf"], produces: ["pdf"],
        settings: [ConverterSetting(id: "space", title: "Space around the words", choices: [
            .init("narrow", "Narrow", "about 3 mm"), .init("medium", "Medium", "about 6 mm"), .init("wide", "Wide", "about 10 mm"),
        ], usual: "narrow")])

    /// What is left around the contents, in points: about 3 mm, and the other choices.
    static let edge: CGFloat = 9, edges: [String: CGFloat] = ["medium": 17, "wide": 28]

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file), edge = Self.edges[job.setting("space")] ?? Self.edge
        var pages: [(page: PDFPage, view: PageView, ink: CGRect?)] = []
        for index in 0..<document.pageCount {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(Double(index) / Double(document.pageCount), "Measuring the margins")
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.damaged }
                let view = PageView(page)
                pages.append((page, view, Ink.box(of: page, size: view.size)))
            }
        }
        guard pages.contains(where: { $0.ink != nil }) else { throw ConversionError.blank }

        // Pages of the same size get the same crop, so that the text doesn't jump or change size from page to page.
        var before: CGFloat = 0, after: CGFloat = 0
        for group in Dictionary(grouping: pages.indices, by: { "\(Int(pages[$0].view.size.width.rounded()))x\(Int(pages[$0].view.size.height.rounded()))" }).values {
            let size = pages[group[0]].view.size, whole = CGRect(origin: .zero, size: size)
            // A cover that fills the paper has no margins; it mustn't stop the others from being cropped.
            let full = Set(group.filter { index in pages[index].ink.map { $0.width > size.width * 0.96 && $0.height > size.height * 0.96 } ?? false })
            let boxes = group.filter { !full.contains($0) }.compactMap { pages[$0].ink }
            let crop = boxes.dropFirst().reduce(boxes.first ?? whole) { $0.union($1) }.insetBy(dx: -edge, dy: -edge).intersection(whole)
            for index in group {
                let used = full.contains(index) ? whole : crop
                before += size.width * size.height; after += used.width * used.height
                if used != whole { pages[index].page.setBounds(pages[index].view.stored(used), for: .cropBox) }
            }
        }
        guard after < before * 0.95 else { throw ConversionError.noMargins }
        if job.isCancelled { throw ConversionError.cancelled }
        guard let data = document.dataRepresentation(), PDFDocument(data: data)?.pageCount == document.pageCount else { throw ConversionError.renderFailed }
        let url = try job.save(data, in: file.deletingLastPathComponent(), name: "\(file.baseName) cropped", type: "pdf")
        return Output(url: url, note: "pages are \(Int(((1 - after / before) * 100).rounded()))% smaller")
    }
}

/// A page the way a reader sees it: turned, and only its visible part.
struct PageView {
    let size: CGSize
    private let toShown: CGAffineTransform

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

    /// From shown coordinates back to the page's own.
    func stored(_ box: CGRect) -> CGRect { box.applying(toShown.inverted()) }
}

enum Ink {
    /// Where the page isn't plain background, in shown coordinates. Nil for an empty page.
    static func box(of page: PDFPage, size: CGSize) -> CGRect? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        // About 100 dots per inch: enough to see a full stop, and it blurs away specks of dust.
        let scale = min(100 / 72, 2000 / max(size.width, size.height))
        let width = max(Int(size.width * scale), 1), height = max(Int(size.height * scale), 1)
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
            page.draw(with: .cropBox, to: context)
            return true
        }
        guard drawn else { return nil }
        // Paper isn't always white, above all in scans: the most common shade along the edge is the background.
        var shades = [Int](repeating: 0, count: 256)
        let rim = max(width / 50, 1)
        for y in 0..<height {
            let isRim = y < rim || y >= height - rim
            for x in 0..<width where isRim || x < rim || x >= width - rim { shades[Int(pixels[y * width + x])] += 1 }
        }
        let paper = shades.indices.max { shades[$0] < shades[$1] } ?? 255
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            for x in 0..<width where abs(Int(pixels[y * width + x]) - paper) > 20 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right >= 0 else { return nil }
        let across = size.width / CGFloat(width), down = size.height / CGFloat(height)
        return CGRect(x: CGFloat(left) * across, y: size.height - CGFloat(bottom + 1) * down,
                      width: CGFloat(right - left + 1) * across, height: CGFloat(bottom - top + 1) * down)
    }
}

extension ConversionError {
    static let noMargins = ConversionError("its margins are already small, so nothing was saved")
    static let blank = ConversionError("its pages are empty")
}
