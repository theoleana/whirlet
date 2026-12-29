import CoreGraphics

/// Finds where a page shows pictures, by following its drawing instructions.
final class PictureFinder {
    private struct State {
        var toPage = CGAffineTransform.identity
        var visible: CGRect
    }

    /// Smaller ones are bullets and icons.
    private static let smallestSide: CGFloat = 14
    private static let most = 3000

    private var state: State
    private var saved: [State] = []
    private var path = CGRect.null, isClipping = false
    private var found: [CGPath] = []
    private var depth = 0
    private var formsLeft = 2000

    private init(_ sheet: CGRect) { state = State(visible: sheet) }

    static func find(on page: CGPDFPage, sheet: CGRect) -> [CGPath] {
        let finder = PictureFinder(sheet), content = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(content) }
        finder.scan(content)
        return joined(finder.found)
    }

    /// Many programs cut one picture into strips. Judged one by one, some would be darkened and some not.
    private static func joined(_ pictures: [CGPath]) -> [CGPath] {
        var whole: [CGRect] = [], turned: [CGPath] = []
        for picture in pictures {
            var rect = CGRect.zero
            guard picture.isRect(&rect) else { turned.append(picture); continue }
            if let last = whole.last, touches(last, rect) { whole[whole.count - 1] = last.union(rect) } else { whole.append(rect) }
        }
        // Rows of tiles have become strips by now.
        var strips: [CGRect] = []
        for rect in whole {
            if let last = strips.last, touches(last, rect) { strips[strips.count - 1] = last.union(rect) } else { strips.append(rect) }
        }
        return (strips.map { CGPath(rect: $0, transform: nil) } + turned).filter { min($0.boundingBoxOfPath.width, $0.boundingBoxOfPath.height) >= smallestSide }
    }

    private static func touches(_ a: CGRect, _ b: CGRect) -> Bool {
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.75 }
        let stacked = same(a.minX, b.minX) && same(a.maxX, b.maxX) && (same(a.minY, b.maxY) || same(a.maxY, b.minY))
        let sideBySide = same(a.minY, b.minY) && same(a.maxY, b.maxY) && (same(a.minX, b.maxX) || same(a.maxX, b.minX))
        return stacked || sideBySide
    }

    // MARK: Following the instructions

    private func scan(_ content: CGPDFContentStreamRef) {
        guard let table = CGPDFOperatorTableCreate() else { return }
        defer { CGPDFOperatorTableRelease(table) }
        func on(_ name: String, _ action: @escaping CGPDFOperatorCallback) { CGPDFOperatorTableSetCallback(table, name, action) }
        on("q") { _, info in let me = PictureFinder.from(info); if me.saved.count < 1000 { me.saved.append(me.state) } }
        on("Q") { _, info in let me = PictureFinder.from(info); if let last = me.saved.popLast() { me.state = last } }
        on("cm") { scanner, info in
            guard let n = PictureFinder.numbers(scanner, 6) else { return }
            let me = PictureFinder.from(info)
            me.state.toPage = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(me.state.toPage)
        }
        on("re") { scanner, info in
            guard let n = PictureFinder.numbers(scanner, 4) else { return }
            PictureFinder.from(info).add(CGRect(x: n[0], y: n[1], width: n[2], height: n[3]).standardized)
        }
        for name in ["m", "l"] { on(name) { scanner, info in PictureFinder.addPoints(scanner, info, 1) } }
        for name in ["v", "y"] { on(name) { scanner, info in PictureFinder.addPoints(scanner, info, 2) } }
        on("c") { scanner, info in PictureFinder.addPoints(scanner, info, 3) }
        for name in ["W", "W*"] { on(name) { _, info in PictureFinder.from(info).isClipping = true } }
        for name in ["n", "f", "F", "f*", "S", "s", "B", "B*", "b", "b*"] { on(name) { _, info in PictureFinder.from(info).endPath() } }
        on("Do") { scanner, info in
            var name: UnsafePointer<CChar>?, stream: CGPDFStreamRef?
            let content = CGPDFScannerGetContentStream(scanner)
            guard CGPDFScannerPopName(scanner, &name), let name, let object = CGPDFContentStreamGetResource(content, "XObject", name),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream else { return }
            PictureFinder.from(info).show(stream, in: content)
        }
        on("EI") { scanner, info in
            var stream: CGPDFStreamRef?
            guard CGPDFScannerPopStream(scanner, &stream), let stream, let values = CGPDFStreamGetDictionary(stream) else { return }
            PictureFinder.from(info).addPicture(values)
        }
        let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
    }

    private static func from(_ info: UnsafeMutableRawPointer?) -> PictureFinder { Unmanaged<PictureFinder>.fromOpaque(info!).takeUnretainedValue() }

    private static func numbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
        var numbers = [CGFloat](repeating: 0, count: count)
        for index in (0..<count).reversed() { guard CGPDFScannerPopNumber(scanner, &numbers[index]) else { return nil } }
        return numbers
    }

    private static func addPoints(_ scanner: CGPDFScannerRef, _ info: UnsafeMutableRawPointer?, _ count: Int) {
        guard let n = numbers(scanner, count * 2) else { return }
        for index in 0..<count { from(info).add(CGRect(x: n[index * 2], y: n[index * 2 + 1], width: 0, height: 0)) }
    }

    private func add(_ rect: CGRect) { path = path.union(rect.applying(state.toPage)) }

    private func endPath() {
        if isClipping { state.visible = path.isNull ? .zero : state.visible.intersection(path) }
        (path, isClipping) = (.null, false)
    }

    private func show(_ stream: CGPDFStreamRef, in content: CGPDFContentStreamRef) {
        guard let values = CGPDFStreamGetDictionary(stream) else { return }
        var kind: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(values, "Subtype", &kind), let kind else { return }
        switch String(cString: kind) {
        case "Image": addPicture(values)
        case "Form":
            guard depth < 12, formsLeft > 0 else { return }
            formsLeft -= 1
            let before = (state, saved)
            depth += 1
            saved = []
            if let n = Self.numbers(values, "Matrix", 6) {
                state.toPage = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(state.toPage)
            }
            if let n = Self.numbers(values, "BBox", 4) {
                state.visible = state.visible.intersection(CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]).standardized.applying(state.toPage))
            }
            var resources: CGPDFDictionaryRef?
            // Without its own, it uses those of the page.
            let inner = CGPDFDictionaryGetDictionary(values, "Resources", &resources) ? resources : nil
            let form = inner.map { CGPDFContentStreamCreateWithStream(stream, $0, content) }
            if let form {
                scan(form)
                CGPDFContentStreamRelease(form)
            }
            depth -= 1
            (state, saved) = before
            (path, isClipping) = (.null, false)
        default: break
        }
    }

    private static func numbers(_ values: CGPDFDictionaryRef, _ key: String, _ count: Int) -> [CGFloat]? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(values, key, &array), let array, CGPDFArrayGetCount(array) == count else { return nil }
        var numbers = [CGFloat](repeating: 0, count: count)
        for index in 0..<count { guard CGPDFArrayGetNumber(array, index, &numbers[index]) else { return nil } }
        return numbers
    }

    private func addPicture(_ values: CGPDFDictionaryRef) {
        // A stencil is painted in one colour, like a letter. Scanned words are often stored so.
        var isStencil: CGPDFBoolean = 0
        for key in ["ImageMask", "IM"] where CGPDFDictionaryGetBoolean(values, key, &isStencil) && isStencil != 0 { return }
        guard found.count < Self.most else { return }
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1), change = state.toPage
        let isUpright = (abs(change.b) < 0.001 && abs(change.c) < 0.001) || (abs(change.a) < 0.001 && abs(change.d) < 0.001)
        let shown = unit.applying(change).intersection(state.visible)
        guard !shown.isEmpty else { return }
        if isUpright { found.append(CGPath(rect: shown, transform: nil)) } else {
            var change = change
            found.append(CGPath(rect: unit, transform: &change).intersection(CGPath(rect: state.visible, transform: nil)))
        }
    }
}
