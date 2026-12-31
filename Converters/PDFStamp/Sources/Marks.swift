import AppKit
import ConverterCore
import PDFKit

/// A page number in the margin.
struct NumberMark {
    enum Place: CaseIterable { case centre, right, left, topRight }

    /// Such as "3" or "3 of 12".
    let words: String
    let place: Place
    let isOnDark: Bool
    let size: CGSize

    /// About 10 points on A4, and in proportion on slides and posters.
    private static func letters(_ size: CGSize) -> CGFloat { max(hypot(size.width, size.height) * 0.0105, 5) }

    /// The room a number takes, wide enough for four digits, or for "1234 of 1234".
    static func room(_ place: Place, on size: CGSize, withTotal: Bool = false) -> CGRect {
        let letters = letters(size), width = letters * (withTotal ? 6.4 : 2.6), edge = letters * 3.6
        let x: CGFloat
        switch place {
        case .centre: x = size.width / 2 - width / 2
        case .right, .topRight: x = size.width - edge - width
        case .left: x = edge
        }
        return CGRect(x: x, y: place == .topRight ? size.height - letters * 3 : letters * 2, width: width, height: letters)
    }

    func draw(_ context: CGContext) {
        let room = Self.room(place, on: size)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [
            .font: NSFont(name: "Helvetica", size: Self.letters(size)) ?? .systemFont(ofSize: Self.letters(size)),
            .foregroundColor: NSColor(white: isOnDark ? 1 : 0.15, alpha: 1),
        ]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let x: CGFloat
        switch place {
        case .centre: x = room.midX - width / 2
        case .right, .topRight: x = room.maxX - width
        case .left: x = room.minX
        }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: room.minY + room.height * 0.14)
        CTLineDraw(line, context)
    }
}

/// Where the numbers go: the same place on every page. If there is a choice, wherever they cover the least, and bottom centre if that is free.
enum NumberPlace {
    static func best(for document: PDFDocument, of places: [NumberMark.Place] = NumberMark.Place.allCases, withTotal: Bool = false, job: Job) throws -> (place: NumberMark.Place, isDark: [Bool]) {
        var taken = [Int](repeating: 0, count: places.count), dark: [[Bool]] = []
        for index in 0..<document.pageCount {
            if job.isCancelled { throw ConversionError.cancelled }
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.damaged }
                let size = PageView(page).size
                let looks = places.map { look(at: NumberMark.room($0, on: size, withTotal: withTotal), of: page) }
                for (place, look) in looks.enumerated() where look.isTaken { taken[place] += 1 }
                dark.append(looks.map(\.isDark))
            }
        }
        let best = taken.firstIndex(of: taken.min() ?? 0) ?? 0
        return (places[best], dark.map { $0[best] })
    }

    /// Whether something is printed there already, and whether it is dark.
    private static func look(at room: CGRect, of page: PDFPage) -> (isTaken: Bool, isDark: Bool) {
        let area = room.insetBy(dx: -2, dy: -2), scale = min(2, 200 / area.width)
        let width = max(Int(area.width * scale), 1), height = max(Int(area.height * scale), 1)
        var pixels = [UInt8](repeating: 255, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -area.minX, y: -area.minY)
            page.draw(with: .cropBox, to: context)
        }
        let sum = pixels.reduce(0) { $0 + Int($1) }
        return (Int(pixels.max() ?? 0) - Int(pixels.min() ?? 0) > 40, sum < 115 * pixels.count)
    }
}

/// Large, see-through words from corner to corner.
struct WatermarkMark {
    private let line: CTLine
    private let size: CGSize
    private let bounds: CGRect
    private let ink: CGColor
    private static let inks: [String: (CGFloat, CGFloat, CGFloat)] = ["red": (0.8, 0.1, 0.1), "blue": (0.1, 0.3, 0.8)]
    private static let strengths: [String: CGFloat] = ["light": 0.15, "strong": 0.5]

    /// `strength` and `colour` are the choices in Settings.
    init(_ words: String, on size: CGSize, strength: String = "standard", colour: String = "grey") {
        self.size = size
        let alpha = Self.strengths[strength] ?? 0.28
        let ink = Self.inks[colour].map { CGColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: alpha) } ?? CGColor(gray: 0.45, alpha: alpha)
        self.ink = ink
        func line(_ letters: CGFloat) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [
                .font: NSFont(name: "Helvetica-Bold", size: letters) ?? .boldSystemFont(ofSize: letters), .foregroundColor: NSColor(cgColor: ink)!,
            ]))
        }
        let natural = max(CTLineGetTypographicBounds(line(100), nil, nil, nil), 1) / 100
        let letters = min(hypot(size.width, size.height) * 0.72 / natural, min(size.width, size.height) * 0.24)
        self.line = line(letters)
        bounds = CTLineGetBoundsWithOptions(self.line, .useOpticalBounds).insetBy(dx: 0, dy: letters * 0.12)
    }

    func draw(_ context: CGContext) {
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: atan2(size.height, size.width))
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        // As shapes, so that the words don't turn up in searches and in copied text. Emoji have no shapes.
        let shape = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont, count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &places)
            if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
                context.saveGState()
                context.setAlpha(ink.alpha * 1.25)
                context.textMatrix = .identity
                CTFontDrawGlyphs(font, glyphs, places, count, context)
                context.restoreGState()
                continue
            }
            for (glyph, place) in zip(glyphs, places) {
                if let path = CTFontCreatePathForGlyph(font, glyph, nil) { shape.addPath(path, transform: CGAffineTransform(translationX: place.x, y: place.y)) }
            }
        }
        context.addPath(shape)
        context.setFillColor(ink)
        context.fillPath()
    }
}
