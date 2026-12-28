import ConverterCore
import Foundation
import PDFKit
import PDFSupport

/// Works out headings, paragraphs, lists, tables and pictures from where things stand on the pages.
enum DocumentReader {
    private struct Page {
        let page: PDFPage
        let size: CGSize
        var lines: [Line]
        let grids: [Grid]
        var pictures: [CGRect]
        /// A picture of a whole page with text over it, as "Searchable" makes. Its letter sizes are only estimates.
        let isScan: Bool
    }

    static func read(_ file: URL, job: Job) throws -> Document {
        let source = try PDFSupport.open(file)
        var pages: [Page] = []
        for index in 0..<source.pageCount {
            if job.isCancelled { throw ConversionError.cancelled }
            try autoreleasepool {
                guard let page = source.page(at: index), let reference = page.pageRef else { throw ConversionError.damaged }
                let drawing = PageDrawing(reference), text = PageText(page, drawing), transform = PageText.shown(page).transform
                let turned = page.rotation % 180 != 0
                let across = (turned ? drawing.vertical : drawing.horizontal).map { $0.applying(transform) }
                let down = (turned ? drawing.horizontal : drawing.vertical).map { $0.applying(transform) }
                let area = CGRect(origin: .zero, size: text.size)
                var pictures = merged(drawing.pictures.map { $0.applying(transform).intersection(area) }.filter { $0.width > 24 && $0.height > 24 })
                let isLarge = { (box: CGRect) in box.width * box.height > 0.85 * text.size.width * text.size.height }
                let isScan = !text.lines.isEmpty && pictures.contains(where: isLarge)
                if !text.lines.isEmpty { pictures.removeAll(where: isLarge) }  // A background, or a scan whose text is known.
                pages.append(Page(page: page, size: text.size, lines: Contents.tidied(text.lines), grids: Grid.find(horizontal: across, vertical: down), pictures: pictures, isScan: isScan))
            }
        }
        guard pages.contains(where: { !$0.lines.isEmpty }) else { throw ConversionError.isScan }
        dropPageNumbers(&pages)
        dropRepeated(&pages)

        // The size and font that most letters have.
        var sizes: [CGFloat: Int] = [:], fonts: [String: Int] = [:]
        for word in pages.flatMap(\.lines).flatMap(\.words) {
            sizes[word.size, default: 0] += word.run.text.count
            if !word.isMono { fonts[word.family, default: 0] += word.run.text.count }
        }

        let body = sizes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 11
        var large = Set<CGFloat>()
        for page in pages where !page.isScan { for line in page.lines where line.size >= body * 1.15 && line.text.count < 200 { large.insert(line.size) } }
        let builder = Builder(body: body, headings: steps(large))
        let isSlides = pages[0].size.width > pages[0].size.height
        for (index, page) in pages.enumerated() {
            if job.isCancelled { throw ConversionError.cancelled }
            if isSlides, index > 0 { builder.add(.pageBreak) }
            try autoreleasepool { try read(page, into: builder) }
        }
        let font = fonts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? "Arial"
        return Document(blocks: builder.finish(), paper: pages[0].size, bodySize: body, bodyFont: font)
    }

    /// Heading sizes from big to small, treating nearly equal ones as the same.
    private static func steps(_ sizes: Set<CGFloat>) -> [CGFloat] {
        sizes.sorted(by: >).reduce(into: []) { result, size in if result.last.map({ size < $0 * 0.93 }) ?? true { result.append(size) } }
    }

    // MARK: Whole document

    /// Takes out the page's own number, in digits or as "iv", when it is the first or last thing on the page.
    private static func dropPageNumbers(_ pages: inout [Page]) {
        guard pages.count > 1 else { return }
        for index in pages.indices {
            let page = pages[index], middle = page.size.height / 2
            guard page.lines.count > 1, let low = page.lines.map(\.box.midY).min(), let high = page.lines.map(\.box.midY).max() else { continue }
            pages[index].lines.removeAll { line in
                guard line.box.midY < min(low + 1, middle) || line.box.midY > max(high - 1, middle) else { return false }
                return line.text.lowercased().range(of: "^((page )?\(index + 1)( ?(of|/) ?[0-9]+)?|[ivxl]+)$", options: .regularExpression) != nil
            }
        }
    }

    /// Takes out running titles, page numbers and logos: whatever comes back in the same place on most pages.
    private static func dropRepeated(_ pages: inout [Page]) {
        guard pages.count >= 3 else { return }
        let needed = max(3, (pages.count + 1) / 2)
        func key(_ line: Line, _ page: Page) -> String? {
            guard line.box.midY < page.size.height * 0.13 || line.box.midY > page.size.height * 0.9, line.text.count < 120 else { return nil }
            let words = line.text.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression)
            return "\(words)@\(Int((line.box.midY / 6).rounded()))"
        }
        func key(_ box: CGRect) -> [Int] { [box.minX, box.minY, box.width, box.height].map { Int(($0 / 4).rounded()) } }
        var lines: [String: Int] = [:], pictures: [[Int]: Int] = [:]
        for page in pages {
            for key in Set(page.lines.compactMap({ key($0, page) })) { lines[key, default: 0] += 1 }
            for key in Set(page.pictures.map({ key($0) })) { pictures[key, default: 0] += 1 }
        }
        for index in pages.indices {
            let page = pages[index]
            pages[index].lines.removeAll { line in key(line, page).map { lines[$0, default: 0] >= needed } ?? false }
            pages[index].pictures.removeAll { pictures[key($0), default: 0] >= needed }
        }
    }

    /// Some programs store a picture in strips.
    private static func merged(_ boxes: [CGRect]) -> [CGRect] {
        var result: [CGRect] = []
        for var box in boxes {
            while let index = result.firstIndex(where: { $0.insetBy(dx: -1, dy: -1).intersects(box) }) { box = box.union(result.remove(at: index)) }
            result.append(box)
        }
        return result
    }

    // MARK: One page

    private static func read(_ page: Page, into builder: Builder) throws {
        // Words inside a drawn table go to their cell; everything else stays a line.
        var tables = page.grids.map { [[[Word]]](repeating: [[Word]](repeating: [], count: $0.columns), count: $0.rows) }
        var parts: [(line: Line, table: Int?)] = []
        for line in page.lines {
            var outside: [Word] = [], touched: [Int] = []
            for word in line.words {
                let middle = CGPoint(x: word.box.midX, y: word.box.midY)
                if let index = page.grids.firstIndex(where: { $0.cell(middle) != nil }), let (row, column) = page.grids[index].cell(middle) {
                    tables[index][row][column].append(word)
                    if !touched.contains(index) { touched.append(index) }
                } else { outside.append(word) }
            }
            for index in touched { parts.append((line, index)) }
            if !outside.isEmpty { parts.append((Line(outside, isEntry: line.isEntry), nil)) }
        }
        // Boxes with hardly any text in them are drawings, such as the grid of a chart: keep their words as lines.
        let isTable = zip(tables, page.grids).map { cells, grid in
            let filled = cells.joined().filter { !$0.isEmpty }.count
            return filled >= 2 && filled * 4 >= grid.rows * grid.columns
        }
        var done = Set<Int>(), lines: [(Line, Int?)] = []
        for (line, table) in parts {
            guard let table else { lines.append((line, nil)); continue }
            if isTable[table] {
                if done.insert(table).inserted { lines.append((line, table)) }
            } else if let last = lines.last, last.1 == nil, last.0.box == line.box { continue } else {
                let words = line.words.filter { page.grids[table].cell(CGPoint(x: $0.box.midX, y: $0.box.midY)) != nil }
                lines.append((Line(words), nil))
            }
        }

        var waiting = page.pictures.sorted { $0.maxY > $1.maxY }
        func isAbove(_ picture: CGRect, _ box: CGRect) -> Bool { box.maxY <= picture.midY + 1 && box.minX < picture.maxX && box.maxX > picture.minX }
        func place(_ box: CGRect?) throws {
            while let index = waiting.firstIndex(where: { picture in box.map { isAbove(picture, $0) } ?? true }) { if let picture = draw(waiting.remove(at: index), of: page) { builder.add(.picture(picture)) } }
        }
        var text: [Line] = []
        for (line, table) in lines {
            let box = table.map { page.grids[$0].box } ?? line.box
            if waiting.contains(where: { isAbove($0, box) }) {
                builder.add(text, on: page.size, isScan: page.isScan); text = []
                try place(box)
            }
            if let table {
                builder.add(text, on: page.size, isScan: page.isScan); text = []
                builder.add(.table(tables[table].map { $0.map(Line.runs) }))
            } else { text.append(line) }
        }
        builder.add(text, on: page.size, isScan: page.isScan)
        try place(nil)
    }

    /// Draws that part of the page at 200 dots per inch, so masks, crops and labels look as they do in the PDF.
    private static func draw(_ box: CGRect, of page: Page) -> Picture? {
        let scale = min(200 / 72, 3000 / max(box.width, box.height))
        let width = Int((box.width * scale).rounded()), height = Int((box.height * scale).rounded())
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        page.page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        // Photos are far smaller as JPEG; diagrams are sharper as PNG.
        if let jpg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85]), png.count > jpg.count * 2 {
            return Picture(data: jpg, type: "jpg", size: box.size)
        }
        return Picture(data: png, type: "png", size: box.size)
    }
}

extension ConversionError {
    static let isScan = ConversionError("it's a scan without real text. Drop it on Searchable first, then convert the new PDF")
}
