import CoreGraphics
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// What to darken on a page. Everything is in the page's own coordinates, before it is turned.
struct PageLook {
    let sheet: CGRect
    let isDarkened: Bool
    /// The whole page is one picture of paper, so photos on it can't be told apart.
    let isDarkenedScan: Bool
    /// These keep their colours.
    private let kept: [CGPath]
    /// The coloured part of the page, in its first colours.
    private let colours: (picture: CGImage, place: CGRect)?

    init?(_ page: PDFPage) {
        guard let source = page.pageRef else { return nil }
        let sheet = page.bounds(for: .cropBox)
        guard sheet.width > 0, sheet.height > 0, let pixels = Pixels(source, sheet, scale: 1, longest: 1000) else { return nil }
        self.sheet = sheet

        var kept: [CGPath] = [], isScan = false
        for picture in PictureFinder.find(on: source, sheet: sheet) {
            let area = picture.boundingBoxOfPath.intersection(sheet), tones = pixels.tones(in: area)
            let isWholePage = area.width * area.height > sheet.width * sheet.height * 0.85
            if isWholePage, tones.isPaper { isScan = true; continue }
            if tones.isPhoto || tones.isDark { kept.append(picture) }
        }
        // Their dark words need the light paper behind them, because notes and form fields aren't part of the page itself.
        let notes = page.annotations.filter { ["Widget", "FreeText", "Ink", "Line", "Stamp"].contains($0.type ?? "") && $0.shouldDisplay }
            .map { $0.bounds.intersection(sheet) }.filter { !$0.isEmpty }
        let rest = pixels.tones(in: sheet, leavingOut: kept.map(\.boundingBoxOfPath))
        isDarkened = rest.count > pixels.count / 100 && !rest.isDark
        isDarkenedScan = isDarkened && isScan
        self.kept = kept + notes.map { CGPath(rect: $0, transform: nil) }
        colours = isDarkened ? pixels.coloured(leavingOut: kept.map(\.boundingBoxOfPath)).flatMap { place in
            Pixels(source, place, scale: 1.25, longest: 1500)?.coloursAlone.map { ($0, place) }
        } : nil
    }

    /// Goes on top of the drawn page. It is all done with blend modes, so the page underneath stays as it was: real, searchable words.
    /// `paper` is how light the page stays: 0 is black.
    func darken(_ context: CGContext, paper: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        for picture in kept {
            context.addRect(sheet.insetBy(dx: -1, dy: -1))
            context.addPath(picture)
            context.clip(using: .evenOdd)
        }
        func cover(_ mode: CGBlendMode, _ grey: CGFloat) {
            context.setBlendMode(mode)
            context.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: 1))
            context.fill(sheet)
        }
        cover(.difference, 1)  // White to black and black to white, but also blue to yellow.
        cover(.multiply, 0.88)  // Softer than pure white, and it leaves room for colour in light words.
        if let colours {  // So blue becomes a light blue again. The brightness stays.
            context.setBlendMode(.color)
            context.draw(colours.picture, in: colours.place)
        }
        cover(.screen, paper)  // Softer than pure black.
    }
}

/// A part of a page, drawn small enough to count what is on it.
private struct Pixels {
    private let context: CGContext
    private let area: CGRect
    var count: Int { context.width * context.height }

    init?(_ page: CGPDFPage, _ area: CGRect, scale: CGFloat, longest: CGFloat) {
        let scale = min(scale, longest / max(area.width, area.height))
        let width = max(Int((area.width * scale).rounded()), 1), height = max(Int((area.height * scale).rounded()), 1)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / area.width, y: CGFloat(height) / area.height)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.drawPDFPage(page)
        (self.context, self.area) = (context, area)
    }

    /// Only the colours: every pixel is moved to a middle brightness, which the blend mode ignores. Black words vanish from it, so it stays small.
    var coloursAlone: CGImage? {
        guard let start = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for y in 0..<context.height {
            for x in 0..<context.width {
                let pixel = start + y * context.bytesPerRow + x * 4
                let shift = 127 - (Int(max(pixel[0], pixel[1], pixel[2])) + Int(min(pixel[0], pixel[1], pixel[2]))) / 2
                for part in 0..<3 { pixel[part] = UInt8(min(max(Int(pixel[part]) + shift, 0), 255)) }
            }
        }
        let data = NSMutableData()
        guard let image = context.makeImage(), let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.4] as CFDictionary)
        guard CGImageDestinationFinalize(target), let source = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    struct Tones {
        var count = 0, white = 0, light = 0, dark = 0
        /// How many of each colour there are, apart from white, in 4,096 steps.
        var colours = [Int](repeating: 0, count: 4096)

        /// Mostly light, like a scanned sheet.
        var isPaper: Bool { light * 10 > count * 6 }
        var isDark: Bool { dark * 10 > count * 6 }
        /// Many different colours. Drawings and screenshots have a few that make up most of them.
        var isPhoto: Bool {
            let other = count - white
            guard other * 100 > count * 15 else { return false }
            return colours.sorted(by: >).prefix(8).reduce(0, +) * 100 < other * 65
        }
    }

    /// The columns and rows of a rectangle. Rows count from the top.
    private func range(_ rect: CGRect) -> (x: Range<Int>, y: Range<Int>) {
        let across = CGFloat(context.width) / area.width, down = CGFloat(context.height) / area.height
        func limit(_ value: CGFloat, _ most: Int) -> Int { min(max(Int(value.rounded()), 0), most) }
        let left = limit((rect.minX - area.minX) * across, context.width), right = limit((rect.maxX - area.minX) * across, context.width)
        let top = limit((area.maxY - rect.maxY) * down, context.height), bottom = limit((area.maxY - rect.minY) * down, context.height)
        return (left..<max(left, right), top..<max(top, bottom))
    }

    private func forEach(in rect: CGRect, leavingOut others: [CGRect], _ body: (_ x: Int, _ y: Int, _ red: Int, _ green: Int, _ blue: Int) -> Void) {
        guard let start = context.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let (columns, rows) = range(rect), width = context.width
        var skipped = [Bool](repeating: false, count: others.isEmpty ? 0 : count)
        for other in others {
            let (x, y) = range(other)
            for row in y { for column in x { skipped[row * width + column] = true } }
        }
        for y in rows {
            for x in columns where skipped.isEmpty || !skipped[y * width + x] {
                let pixel = start + y * context.bytesPerRow + x * 4
                body(x, y, Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
            }
        }
    }

    func tones(in rect: CGRect, leavingOut others: [CGRect] = []) -> Tones {
        var tones = Tones()
        forEach(in: rect, leavingOut: others) { _, _, red, green, blue in
            tones.count += 1
            let brightness = (red * 30 + green * 59 + blue * 11) / 100
            if brightness > 165 { tones.light += 1 } else if brightness < 90 { tones.dark += 1 }
            if min(red, green, blue) > 235 { tones.white += 1 } else { tones.colours[(red >> 4) << 8 | (green >> 4) << 4 | blue >> 4] += 1 }
        }
        return tones
    }

    /// Where the page isn't just black, white and grey. Nil if nowhere.
    func coloured(leavingOut others: [CGRect]) -> CGRect? {
        var left = Int.max, right = -1, top = Int.max, bottom = -1
        forEach(in: area, leavingOut: others) { x, y, red, green, blue in
            guard max(red, green, blue) - min(red, green, blue) > 12 else { return }
            left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
        }
        guard right >= 0 else { return nil }
        let across = area.width / CGFloat(context.width), down = area.height / CGFloat(context.height)
        return CGRect(x: area.minX + CGFloat(left) * across, y: area.maxY - CGFloat(bottom + 1) * down,
                      width: CGFloat(right + 1 - left) * across, height: CGFloat(bottom + 1 - top) * down).insetBy(dx: -2, dy: -2).intersection(area)
    }
}
