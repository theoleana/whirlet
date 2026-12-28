import AppKit
import ConverterCore
import PDFKit

/// Rebuilds a page as it was plus invisible text. The scan itself is carried over, not re-compressed.
enum TextLayer {
    private static func point(_ p: CGPoint, in box: CGRect) -> CGPoint { CGPoint(x: box.minX + p.x * box.width, y: box.minY + p.y * box.height) }

    /// True if the page already has real text where the word is.
    static func hasText(_ page: PDFPage, at word: Word) -> Bool {
        guard let box = page.pageRef?.getBoxRect(.mediaBox), page.numberOfCharacters > 0 else { return false }
        let a = point(word.topLeft, in: box), b = point(word.bottomRight, in: box)
        let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        return page.selectionForWord(at: middle)?.string?.contains { !$0.isWhitespace } ?? false
    }

    static func page(_ page: PDFPage, adding words: [Word]) throws -> PDFPage {
        guard let source = page.pageRef else { throw ConversionError.damaged }
        var box = source.getBoxRect(.mediaBox)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw ConversionError.renderFailed }
        context.beginPDFPage(nil)
        context.saveGState()
        context.drawPDFPage(source)
        context.restoreGState()
        context.setTextDrawingMode(.invisible)
        for word in words { draw(word, in: box, context) }
        context.endPDFPage()
        context.closePDF()
        guard let new = PDFDocument(data: data as Data)?.page(at: 0)?.copy() as? PDFPage else { throw ConversionError.renderFailed }
        for kind in [PDFDisplayBox.cropBox, .bleedBox, .trimBox, .artBox] { new.setBounds(page.bounds(for: kind), for: kind) }
        new.rotation = page.rotation
        return new
    }

    /// Stretches the word to cover its picture, so that selecting it highlights the right place.
    private static func draw(_ word: Word, in box: CGRect, _ context: CGContext) {
        let start = point(word.bottomLeft, in: box), end = point(word.bottomRight, in: box), top = point(word.topLeft, in: box)
        let length = hypot(end.x - start.x, end.y - start.y), height = hypot(top.x - start.x, top.y - start.y)
        guard length > 0.1, height > 0.1 else { return }
        let font = NSFont(name: "Helvetica", size: height * 0.9) ?? .systemFont(ofSize: height * 0.9)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: word.text + (word.endsLine ? "" : " "), attributes: [.font: font]))
        let natural = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
        guard natural > 0 else { return }
        context.saveGState()
        context.translateBy(x: start.x, y: start.y)
        context.rotate(by: atan2(end.y - start.y, end.x - start.x))
        context.translateBy(x: 0, y: height * 0.2)  // The box includes the tails of letters like "g".
        context.scaleBy(x: length / natural, y: 1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// Swaps the pages and keeps links, notes and the table of contents pointing at the right ones.
    static func replace(_ pages: [(old: PDFPage, new: PDFPage)], in document: PDFDocument) {
        // Look the targets up first: a destination forgets its page once that leaves the document.
        var repairs: [() -> Void] = []
        func target(_ destination: PDFDestination?) -> (() -> PDFDestination?)? {
            guard let destination, let page = destination.page else { return nil }
            let index = document.index(for: page), point = destination.point
            return { document.page(at: index).map { PDFDestination(page: $0, at: point) } }
        }
        func collect(_ item: PDFOutline) {
            if let target = target(item.destination ?? (item.action as? PDFActionGoTo)?.destination) {
                repairs.append { if let new = target() { item.action = PDFActionGoTo(destination: new) } }
            }
            for index in 0..<item.numberOfChildren { item.child(at: index).map(collect) }
        }
        let outline = document.outlineRoot
        outline.map(collect)
        for index in 0..<document.pageCount {
            for note in document.page(at: index)?.annotations ?? [] {
                if let target = target((note.action as? PDFActionGoTo)?.destination ?? note.destination) {
                    repairs.append { if let new = target() { note.action = PDFActionGoTo(destination: new) } }
                }
            }
        }
        for (old, new) in pages {
            let index = document.index(for: old)
            for note in old.annotations {
                old.removeAnnotation(note)
                new.addAnnotation(note)
            }
            document.insert(new, at: index)
            document.removePage(at: index + 1)
        }
        repairs.forEach { $0() }
        if let outline { document.outlineRoot = outline }
    }
}
