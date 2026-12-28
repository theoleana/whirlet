import AppKit
import PDFKit

struct Word {
    var run: Run
    /// As shown, from the bottom left.
    var box: CGRect
    var size: CGFloat
    var family: String
    var isMono: Bool
    /// Belongs to the word before it, without a space.
    var isGlued = false
}

/// A line of text in the PDF's reading order.
struct Line {
    var words: [Word]
    var box: CGRect
    /// An entry in a list of contents.
    let isEntry: Bool

    var text: String { runs.text }
    var size: CGFloat { words.max { $0.box.width < $1.box.width }?.size ?? 0 }
    var isBold: Bool { words.allSatisfy(\.run.bold) }
    var isMono: Bool { words.allSatisfy(\.isMono) }
    var runs: [Run] { Self.runs(words) }

    init(_ words: [Word], isEntry: Bool = false) {
        self.words = words
        self.isEntry = isEntry
        box = words.dropFirst().reduce(words[0].box) { $0.union($1.box) }
    }

    static func runs(_ words: [Word]) -> [Run] {
        var result: [Run] = []
        for (index, word) in words.enumerated() {
            if index > 0, !word.isGlued {
                var space = word.run
                let before = words[index - 1].run
                space.text = " "
                space.bold = word.run.bold && before.bold; space.italic = word.run.italic && before.italic
                space.link = word.run.link == before.link ? word.run.link : nil
                result.append(space)
            }
            result.append(word.run)
        }
        return result.tidied
    }

    /// The words in groups that stand far apart, as in a table without lines.
    var cells: [[Word]] {
        var cells = [[words[0]]]
        for (before, word) in zip(words, words.dropFirst()) {
            if word.box.minX - before.box.maxX > max(size * 0.55, 4.5) { cells.append([word]) } else { cells[cells.count - 1].append(word) }
        }
        return cells
    }
}

/// A page turned the way a reader sees it.
struct PageText {
    let size: CGSize
    let lines: [Line]

    /// From the page's own coordinates to those shown, from the bottom left of the visible part.
    static func shown(_ page: PDFPage) -> (size: CGSize, transform: CGAffineTransform) {
        let box = page.bounds(for: .cropBox), move = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        switch ((page.rotation % 360) + 360) % 360 {
        case 90: return (CGSize(width: box.height, height: box.width), move.concatenating(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: box.width)))
        case 180: return (box.size, move.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: box.width, ty: box.height)))
        case 270: return (CGSize(width: box.height, height: box.width), move.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: box.height, ty: 0)))
        default: return (box.size, move)
        }
    }

    init(_ page: PDFPage, _ drawing: PageDrawing) {
        let (size, transform) = Self.shown(page)
        self.size = size
        let links: [(CGRect, URL)] = page.annotations.compactMap { note in
            (note.url ?? (note.action as? PDFActionURL)?.url).map { (note.bounds, $0) }
        }
        let spans = Spans(drawing.spans)
        let styled = page.attributedString ?? NSAttributedString()
        let whole = styled.string as NSString
        let everything = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
        let dots = drawing.dots.map { $0.applying(transform) }
        lines = (everything?.selectionsByLine() ?? []).compactMap { selection in
            guard selection.numberOfTextRanges(on: page) > 0 else { return nil }
            let range = selection.range(at: 0, on: page)
            guard range.location != NSNotFound, NSMaxRange(range) <= whole.length else { return nil }
            var words: [Word] = []
            var position = range.location
            while position < NSMaxRange(range) {
                let rest = NSRange(location: position, length: NSMaxRange(range) - position)
                let first = whole.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, range: rest)
                guard first.location != NSNotFound else { break }
                let after = NSRange(location: first.location, length: NSMaxRange(range) - first.location)
                let space = whole.rangeOfCharacter(from: .whitespacesAndNewlines, range: after)
                let end = space.location == NSNotFound ? NSMaxRange(range) : space.location
                let word = NSRange(location: first.location, length: end - first.location)
                position = end
                guard let box = page.selection(for: word)?.bounds(for: page), !box.isEmpty, box.width.isFinite else { continue }
                let link = links.first { $0.0.contains(CGPoint(x: box.midX, y: box.midY)) }
                // A word gets the style of its first letter.
                let font = styled.attribute(.font, at: word.location, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: 11)
                let traits = spans.font(at: box).map(FontTraits.init) ?? FontTraits(font)
                let rounded = (font.pointSize * 2).rounded() / 2
                func add(_ range: NSRange, _ box: CGRect, _ link: URL?, isGlued: Bool = false) {
                    words.append(Word(run: Run(text: Self.clean(whole.substring(with: range)), bold: traits.bold, italic: traits.italic, link: link),
                                      box: box.applying(transform), size: rounded, family: traits.family, isMono: traits.mono, isGlued: isGlued))
                }
                // A link often ends before the full stop.
                let tail = NSRange(location: NSMaxRange(word) - 1, length: 1)
                if let link, word.length > 1, ".,;:)!?".contains(whole.substring(with: tail)), let mark = page.selection(for: tail)?.bounds(for: page),
                   !link.0.insetBy(dx: 0.5, dy: 0).contains(CGPoint(x: mark.midX, y: link.0.midY)), mark.minX > box.minX {
                    let front = CGRect(x: box.minX, y: box.minY, width: mark.minX - box.minX, height: box.height)
                    add(NSRange(location: word.location, length: word.length - 1), front, link.1)
                    add(tail, mark, nil, isGlued: true)
                } else { add(word, box, link?.1) }
            }
            words.removeAll { $0.run.text.isEmpty }
            return words.isEmpty ? nil : Line(Self.bullet(before: words[0], dots) + words)
        }
    }

    /// A bullet that was drawn as a shape: a small one at mid-height, just left of the line.
    private static func bullet(before word: Word, _ dots: [CGRect]) -> [Word] {
        let size = word.size
        guard let dot = dots.first(where: { dot in
            let gap = word.box.minX - dot.maxX
            return gap > 0 && gap < size * 2 && dot.height > size * 0.12 && dot.height < size * 0.65 && abs(dot.midY - word.box.midY) < size * 0.35
        }) else { return [] }
        return [Word(run: Run(text: "•"), box: CGRect(x: dot.minX, y: word.box.minY, width: dot.width, height: word.box.height),
                     size: size, family: word.family, isMono: word.isMono)]
    }

    /// Bullets in symbol fonts come out as private characters; ligatures and soft hyphens confuse searching.
    private static func clean(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xF0B7, 0xF0A7, 0xF076, 0xF0D8, 0xF0FC, 0xF06E, 0xF0A8: result += "•"
            case 0xFB00: result += "ff"
            case 0xFB01: result += "fi"
            case 0xFB02: result += "fl"
            case 0xFB03: result += "ffi"
            case 0xFB04: result += "ffl"
            case 0xAD, 0xFFFC, 0xFFFD, 0x200B, 0xFEFF, 0..<0x20: break
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

/// Finds the font that a word was drawn in.
private struct Spans {
    private var rows: [Int: [(from: CGPoint, to: CGPoint, font: PDFFont)]] = [:]

    init(_ spans: [(from: CGPoint, to: CGPoint, font: PDFFont)]) {
        for span in spans { rows[Int(span.from.y / 10), default: []].append(span) }
    }

    func font(at box: CGRect) -> PDFFont? {
        let middle = CGPoint(x: box.midX, y: box.midY)
        var best: (PDFFont, CGFloat)?
        for row in Int(box.minY / 10) - 1...Int(box.maxY / 10) + 1 {
            for span in rows[row] ?? [] where span.from.y > box.minY - 2 && span.from.y < box.maxY {
                let left = min(span.from.x, span.to.x), right = max(span.from.x, span.to.x)
                let distance = max(left - middle.x, middle.x - right, 0)
                if distance < best?.1 ?? 3 { best = (span.font, distance) }
            }
        }
        return best?.0
    }
}

struct FontTraits {
    let bold: Bool, italic: Bool, mono: Bool, family: String

    init(_ font: PDFFont) { (bold, italic, mono, family) = (font.bold, font.italic, font.mono, PDFFont.family(font.name)) }

    init(_ font: NSFont) {
        let traits = font.fontDescriptor.symbolicTraits
        bold = traits.contains(.bold)
        italic = traits.contains(.italic)
        mono = traits.contains(.monoSpace)
        family = font.familyName.flatMap { $0.hasPrefix(".") ? nil : $0 } ?? "Arial"
    }
}
