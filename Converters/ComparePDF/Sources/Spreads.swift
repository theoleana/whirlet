import AppKit
import ConverterCore
import PDFKit

/// Draws the result: one wide page for each changed pair. Text stays text.
enum Spreads {
    private static let red = CGColor(srgbRed: 1, green: 0.62, blue: 0.6, alpha: 1), green = CGColor(srgbRed: 0.6, green: 0.93, blue: 0.62, alpha: 1)
    private static let orange = CGColor(srgbRed: 0.95, green: 0.5, blue: 0, alpha: 1)

    static func pdf(_ comparison: Comparison, names: (String, String), job: Job) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw ConversionError.renderFailed }
        for (index, pair) in comparison.changed.enumerated() {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(Double(index) / Double(comparison.changed.count), "Drawing the changes")
            autoreleasepool { draw(pair, comparison, names, context) }
        }
        context.closePDF()
        guard PDFDocument(data: data as Data)?.pageCount == comparison.changed.count else { throw ConversionError.renderFailed }
        return data as Data
    }

    private static func draw(_ pair: Comparison.Pair, _ comparison: Comparison, _ names: (String, String), _ context: CGContext) {
        let old = pair.old.flatMap(comparison.old.page(at:)), new = pair.new.flatMap(comparison.new.page(at:))
        let sizes = [old, new].compactMap { $0.map(Looks.shownSize) }
        let side = CGSize(width: sizes.map(\.width).max() ?? 595, height: sizes.map(\.height).max() ?? 842)
        let unit = hypot(side.width, side.height) / 1030  // 1 on A4.
        let top = 34 * unit, gap = 14 * unit
        var box = CGRect(x: 0, y: 0, width: side.width * 2 + gap * 3, height: side.height + top + gap)
        context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
        context.setFillColor(CGColor(gray: 0.9, alpha: 1))
        context.fill(box)
        let halves = [(old, pair.old, pair.gone, red, "Older: \(names.0)", gap), (new, pair.new, pair.came, green, "Newer: \(names.1)", gap * 2 + side.width)]
        for (page, number, marks, colour, name, x) in halves {
            let title = name + (number.map { ", page \($0 + 1)" } ?? "")
            write(title, at: CGPoint(x: x, y: gap + side.height + 11 * unit), size: 12 * unit, width: side.width, grey: 0.15, context)
            guard let page else {
                write("This page isn't in this version", at: CGPoint(x: x + side.width * 0.3, y: gap + side.height / 2), size: 14 * unit, width: side.width * 0.7, grey: 0.45, context)
                continue
            }
            let size = Looks.shownSize(page)
            context.saveGState()
            context.translateBy(x: x, y: gap + side.height - size.height)
            context.clip(to: CGRect(origin: .zero, size: size))
            context.setFillColor(.white)
            context.fill(CGRect(origin: .zero, size: size))
            context.saveGState()
            page.draw(with: .cropBox, to: context)
            context.restoreGState()
            context.setBlendMode(.multiply)
            context.setFillColor(colour)
            let toShown = page.transform(for: .cropBox)
            for mark in marks { context.fill(mark.applying(toShown).insetBy(dx: -1, dy: -0.5)) }
            context.setBlendMode(.normal)
            context.setStrokeColor(orange)
            context.setLineWidth(2 * unit)
            for look in pair.looks { context.stroke(look.insetBy(dx: -2, dy: -2).intersection(CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))) }
            // A whole page that came or went.
            if (number != nil) && (old == nil || new == nil) {
                context.setStrokeColor(colour)
                context.setLineWidth(8 * unit)
                context.stroke(CGRect(origin: .zero, size: size))
            }
            context.restoreGState()
        }
        context.endPDFPage()
    }

    private static func write(_ words: String, at point: CGPoint, size: CGFloat, width: CGFloat, grey: CGFloat, _ context: CGContext) {
        let look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor(white: grey, alpha: 1)]
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: look)), dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: look))
        guard let line = CTLineCreateTruncatedLine(whole, width, .middle, dots) else { return }
        context.textMatrix = .identity
        context.textPosition = point
        CTLineDraw(line, context)
    }
}
