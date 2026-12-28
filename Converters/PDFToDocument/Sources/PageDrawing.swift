import CoreGraphics
import Foundation

/// Finds the ruled lines, pictures and real fonts of a page by reading its drawing instructions.
/// PDFKit gives the text and its order, but none of these.
final class PageDrawing {
    /// All in the page's own, unturned coordinates.
    private(set) var horizontal: [CGRect] = []
    private(set) var vertical: [CGRect] = []
    private(set) var pictures: [CGRect] = []
    /// Small shapes about as wide as they are high. Web pages draw their bullets this way.
    private(set) var dots: [CGRect] = []
    /// Where text was drawn in which font: from the start of the baseline to its end.
    private(set) var spans: [(from: CGPoint, to: CGPoint, font: PDFFont)] = []

    private struct State {
        var place = CGAffineTransform.identity
        var font: PDFFont?
        var size: CGFloat = 1, letterSpace: CGFloat = 0, wordSpace: CGFloat = 0, stretch: CGFloat = 1, leading: CGFloat = 0
    }
    private var now = State()
    private var saved: [State] = []
    private var state: CGAffineTransform { get { now.place } set { now.place = newValue } }
    private var text = CGAffineTransform.identity, textLine = CGAffineTransform.identity
    private var fonts: [CGPDFDictionaryRef: PDFFont] = [:]
    private var rectangles: [CGRect] = []
    private var strokes: [(CGPoint, CGPoint)] = []
    private var shapes: [CGRect] = []  // One for each part of the path.
    private var start = CGPoint.zero, pen = CGPoint.zero
    private var depth = 0

    init(_ page: CGPDFPage) {
        let content = CGPDFContentStreamCreateWithPage(page)
        scan(content)
        CGPDFContentStreamRelease(content)
    }

    private func scan(_ content: CGPDFContentStreamRef) {
        guard depth < 8, let table = Self.operators else { return }
        depth += 1
        let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        depth -= 1
    }

    private static func me(_ info: UnsafeMutableRawPointer?) -> PageDrawing { Unmanaged<PageDrawing>.fromOpaque(info!).takeUnretainedValue() }

    private static func numbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
        var result = [CGFloat](repeating: 0, count: count)
        for index in (0..<count).reversed() { guard CGPDFScannerPopNumber(scanner, &result[index]) else { return nil } }
        return result
    }

    private static let operators: CGPDFOperatorTableRef? = {
        guard let table = CGPDFOperatorTableCreate() else { return nil }
        func on(_ name: String, _ action: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(table, name, action) }
        on("q") { _, info in let me = me(info); me.saved.append(me.now) }
        on("Q") { _, info in let me = me(info); if let last = me.saved.popLast() { me.now = last } }
        on("cm") { scanner, info in
            guard let n = numbers(scanner, 6) else { return }
            let me = me(info)
            me.state = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(me.state)
        }
        on("re") { scanner, info in
            guard let n = numbers(scanner, 4) else { return }
            let me = me(info)
            me.rectangles.append(CGRect(x: n[0], y: n[1], width: n[2], height: n[3]).standardized.applying(me.state))
        }
        on("m") { scanner, info in
            guard let n = numbers(scanner, 2) else { return }
            let me = me(info)
            me.pen = CGPoint(x: n[0], y: n[1]).applying(me.state); me.start = me.pen
            me.shapes.append(CGRect(origin: me.pen, size: .zero))
        }
        on("l") { scanner, info in
            guard let n = numbers(scanner, 2) else { return }
            let me = me(info), next = CGPoint(x: n[0], y: n[1]).applying(me.state)
            me.strokes.append((me.pen, next)); me.pen = next; me.reach(next)
        }
        on("c") { scanner, info in
            guard let n = numbers(scanner, 6) else { return }
            let me = me(info)
            for index in [0, 2, 4] { me.pen = CGPoint(x: n[index], y: n[index + 1]).applying(me.state); me.reach(me.pen) }
        }
        for name in ["v", "y"] {
            on(name) { scanner, info in
                guard let n = numbers(scanner, 4) else { return }
                let me = me(info)
                for index in [0, 2] { me.pen = CGPoint(x: n[index], y: n[index + 1]).applying(me.state); me.reach(me.pen) }
            }
        }
        on("h") { _, info in let me = me(info); me.strokes.append((me.pen, me.start)); me.pen = me.start }
        for name in ["S", "s", "B", "B*", "b", "b*"] { on(name) { _, info in me(info).paint(outline: true) } }
        for name in ["f", "F", "f*"] { on(name) { _, info in me(info).paint(outline: false) } }
        on("n") { _, info in let me = me(info); me.rectangles = []; me.strokes = []; me.shapes = [] }
        on("BT") { _, info in let me = me(info); me.text = .identity; me.textLine = .identity }
        on("Tf") { scanner, info in
            guard let size = numbers(scanner, 1) else { return }
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            let me = me(info)
            me.now.size = size[0]
            var font: CGPDFDictionaryRef?
            guard let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "Font", name),
                  CGPDFObjectGetValue(object, .dictionary, &font), let font else { me.now.font = nil; return }
            let known = me.fonts[font] ?? PDFFont(font)
            me.fonts[font] = known
            me.now.font = known
        }
        on("Tc") { scanner, info in if let n = numbers(scanner, 1) { me(info).now.letterSpace = n[0] } }
        on("Tw") { scanner, info in if let n = numbers(scanner, 1) { me(info).now.wordSpace = n[0] } }
        on("Tz") { scanner, info in if let n = numbers(scanner, 1) { me(info).now.stretch = n[0] / 100 } }
        on("TL") { scanner, info in if let n = numbers(scanner, 1) { me(info).now.leading = n[0] } }
        on("Tm") { scanner, info in
            guard let n = numbers(scanner, 6) else { return }
            let me = me(info)
            me.textLine = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]); me.text = me.textLine
        }
        on("Td") { scanner, info in if let n = numbers(scanner, 2) { me(info).nextLine(n[0], n[1]) } }
        on("TD") { scanner, info in if let n = numbers(scanner, 2) { let me = me(info); me.now.leading = -n[1]; me.nextLine(n[0], n[1]) } }
        on("T*") { _, info in let me = me(info); me.nextLine(0, -me.now.leading) }
        on("Tj") { scanner, info in me(info).show(scanner) }
        on("'") { scanner, info in let me = me(info); me.nextLine(0, -me.now.leading); me.show(scanner) }
        on("\"") { scanner, info in
            let me = me(info)
            me.nextLine(0, -me.now.leading); me.show(scanner)
            if let n = numbers(scanner, 2) { me.now.wordSpace = n[0]; me.now.letterSpace = n[1] }
        }
        on("TJ") { scanner, info in
            var array: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &array), let array else { return }
            let me = me(info)
            for index in 0..<CGPDFArrayGetCount(array) {
                var string: CGPDFStringRef?, number: CGFloat = 0
                if CGPDFArrayGetString(array, index, &string), let string { me.draw(string) } else if CGPDFArrayGetNumber(array, index, &number) {
                    me.text = CGAffineTransform(translationX: -number / 1000 * me.now.size * me.now.stretch, y: 0).concatenating(me.text)
                }
            }
        }
        on("Do") { scanner, info in
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            let content = CGPDFScannerGetContentStream(scanner)
            guard let object = CGPDFContentStreamGetResource(content, "XObject", name) else { return }
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let values = CGPDFStreamGetDictionary(stream) else { return }
            var kind: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(values, "Subtype", &kind), let kind else { return }
            let me = me(info)
            switch String(cString: kind) {
            case "Image": me.pictures.append(CGRect(x: 0, y: 0, width: 1, height: 1).applying(me.state))
            case "Form":
                let before = me.now, kept = me.saved
                var array: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(values, "Matrix", &array), let array {
                    var n = [CGFloat](repeating: 0, count: 6)
                    if (0..<6).allSatisfy({ CGPDFArrayGetNumber(array, $0, &n[$0]) }) {
                        me.state = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(me.state)
                    }
                }
                var resources: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(values, "Resources", &resources)
                let inner = CGPDFContentStreamCreateWithStream(stream, resources ?? values, content)
                me.scan(inner)
                CGPDFContentStreamRelease(inner)
                me.now = before; me.saved = kept
            default: break
            }
        }
        return table
    }()

    private func nextLine(_ x: CGFloat, _ y: CGFloat) {
        textLine = CGAffineTransform(translationX: x, y: y).concatenating(textLine)
        text = textLine
    }

    private func show(_ scanner: CGPDFScannerRef) {
        var string: CGPDFStringRef?
        if CGPDFScannerPopString(scanner, &string), let string { draw(string) }
    }

    private func draw(_ string: CGPDFStringRef) {
        guard let font = now.font, now.size != 0 else { return }
        let width = font.advance(string, letterSpace: now.letterSpace / now.size, wordSpace: now.wordSpace / now.size) * now.size * now.stretch
        let start = CGPoint.zero.applying(text).applying(state)
        text = CGAffineTransform(translationX: width, y: 0).concatenating(text)
        spans.append((start, CGPoint.zero.applying(text).applying(state), font))
    }

    private func reach(_ point: CGPoint) {
        guard let last = shapes.last else { return }
        shapes[shapes.count - 1] = last.union(CGRect(origin: point, size: .zero))
    }

    private func paint(outline: Bool) {
        dots += (shapes + rectangles).filter { box in
            (1...14).contains(box.width) && (1...14).contains(box.height) && abs(box.width - box.height) < 0.25 * max(box.width, box.height)
        }
        for box in rectangles {
            if box.height <= 2.5 { if box.width > 8 { horizontal.append(box) } } else if box.width <= 2.5 { if box.height > 6 { vertical.append(box) } } else if outline {
                line(CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY)); line(CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY))
                line(CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.minX, y: box.maxY)); line(CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY))
            }
        }
        if outline { strokes.forEach { line($0.0, $0.1) } }
        rectangles = []; strokes = []; shapes = []
    }

    private func line(_ a: CGPoint, _ b: CGPoint) {
        let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        if box.height < 0.8, box.width > 8 { horizontal.append(box) } else if box.width < 0.8, box.height > 6 { vertical.append(box) }
    }
}
