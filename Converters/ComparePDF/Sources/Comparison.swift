import ConverterCore
import Foundation
import PDFKit

/// Two documents, with their pages next to each other and what differs marked.
struct Comparison {
    struct Pair {
        var old: Int?, new: Int?
        /// In the pages' own coordinates.
        var gone: [CGRect] = [], came: [CGRect] = []
        /// Where a picture or drawing differs, in the page as shown.
        var looks: [CGRect] = []
        var isChanged: Bool { old == nil || new == nil || !gone.isEmpty || !came.isEmpty || !looks.isEmpty }
    }

    let old: PDFDocument, new: PDFDocument
    let changed: [Pair]

    init(old: PDFDocument, new: PDFDocument, job: Job) throws {
        (self.old, self.new) = (old, new)
        job.report(nil, "Comparing the text")
        let a = Words.all(in: old), b = Words.all(in: new)
        let matches = Matching.pairs(a.map(\.key), b.map(\.key))
        if job.isCancelled { throw ConversionError.cancelled }

        var pairs = Self.align(matches.map { (a[$0.0].page, b[$0.1].page) }, old.pageCount, new.pageCount)
        let left = Set(matches.map(\.0)), right = Set(matches.map(\.1))
        let gone = Self.runs(a, a.indices.filter { !left.contains($0) && !a[$0].isQuiet }), came = Self.runs(b, b.indices.filter { !right.contains($0) && !b[$0].isQuiet })
        for index in pairs.indices {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(Double(index) / Double(pairs.count), "Comparing the pages")
            autoreleasepool {
                if let page = pairs[index].old.flatMap(old.page(at:)) { pairs[index].gone = Self.boxes(gone[pairs[index].old!] ?? [], page) }
                if let page = pairs[index].new.flatMap(new.page(at:)) { pairs[index].came = Self.boxes(came[pairs[index].new!] ?? [], page) }
                guard !pairs[index].isChanged, let x = pairs[index].old, let y = pairs[index].new, let first = old.page(at: x), let second = new.page(at: y) else { return }
                pairs[index].looks = Looks.differences(first, second)
            }
        }
        changed = pairs.filter(\.isChanged)
    }

    /// Neighbouring words become one stretch, for each page.
    private static func runs(_ words: [Word], _ indexes: [Int]) -> [Int: [NSRange]] {
        var runs: [Int: [NSRange]] = [:], last = -2
        for index in indexes {
            let word = words[index]
            if index == last + 1, words[last].page == word.page, let run = runs[word.page]?.last { runs[word.page]![runs[word.page]!.count - 1] = NSUnionRange(run, word.range) } else { runs[word.page, default: []].append(word.range) }
            last = index
        }
        return runs
    }

    private static func boxes(_ runs: [NSRange], _ page: PDFPage) -> [CGRect] {
        runs.flatMap { run in (page.selection(for: run)?.selectionsByLine() ?? []).map { $0.bounds(for: page) }.filter { $0.width > 0 && $0.height > 0 } }
    }

    /// Pages that share the most words stand next to each other, in order. What is left between them is paired from the top.
    static func align(_ shared: [(Int, Int)], _ oldCount: Int, _ newCount: Int) -> [Pair] {
        var weight: [Int: [Int: Int]] = [:]
        for (x, y) in shared { weight[x, default: [:]][y, default: 0] += 1 }
        var best = [[Int32]](repeating: [Int32](repeating: 0, count: newCount + 1), count: oldCount + 1)
        for x in stride(from: oldCount - 1, through: 0, by: -1) {
            for y in stride(from: newCount - 1, through: 0, by: -1) {
                let together = weight[x]?[y].map { Int32($0) + best[x + 1][y + 1] } ?? 0
                best[x][y] = max(together, best[x + 1][y], best[x][y + 1])
            }
        }
        var pairs: [Pair] = [], x = 0, y = 0, (fromOld, fromNew) = (0, 0)
        func fill(_ x: Int, _ y: Int) {
            for step in 0..<max(x - fromOld, y - fromNew) { pairs.append(Pair(old: fromOld + step < x ? fromOld + step : nil, new: fromNew + step < y ? fromNew + step : nil)) }
        }
        while x < oldCount, y < newCount {
            if let shared = weight[x]?[y], best[x][y] == Int32(shared) + best[x + 1][y + 1] {
                fill(x, y)
                pairs.append(Pair(old: x, new: y))
                (x, y) = (x + 1, y + 1)
                (fromOld, fromNew) = (x, y)
            } else if best[x][y] == best[x + 1][y] { x += 1 } else { y += 1 }
        }
        fill(oldCount, newCount)
        return pairs
    }
}

/// Compares how two pages look, for pictures, drawings and scans.
enum Looks {
    private static let cell = 8

    static func differences(_ a: PDFPage, _ b: PDFPage) -> [CGRect] {
        let size = shownSize(a), other = shownSize(b)
        guard abs(size.width - other.width) < 2, abs(size.height - other.height) < 2 else {
            return lines(a).isEmpty && lines(b).isEmpty ? [CGRect(origin: .zero, size: other)] : []  // Only cropped, if the words are the same.
        }
        let scale = min(1, 1400 / max(size.width, size.height))
        let width = max(Int(size.width * scale), 1), height = max(Int(size.height * scale), 1)
        let first = render(a, width, height, scale), second = render(b, width, height, scale)
        guard first != second else { return [] }
        let columns = (width + cell - 1) / cell, rows = (height + cell - 1) / cell
        var differs = [Bool](repeating: false, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var sums = [0, 0, 0], count = 0
                for y in row * cell..<min((row + 1) * cell, height) {
                    for x in column * cell..<min((column + 1) * cell, width) {
                        for part in 0..<3 { sums[part] += Int(first[(y * width + x) * 4 + part]) - Int(second[(y * width + x) * 4 + part]) }
                        count += 1
                    }
                }
                differs[row * columns + column] = sums.contains { abs($0) > 14 * count }
            }
        }
        // The words are the same already, so if they only moved a little, that isn't worth marking.
        for line in lines(a) + lines(b) {
            let side = CGFloat(cell) / scale, line = line.insetBy(dx: -side, dy: -side)
            for row in max(Int((size.height - line.maxY) / side), 0)..<max(min(Int((size.height - line.minY) / side) + 1, rows), max(Int((size.height - line.maxY) / side), 0)) {
                for column in max(Int(line.minX / side), 0)..<max(min(Int(line.maxX / side) + 1, columns), max(Int(line.minX / side), 0)) { differs[row * columns + column] = false }
            }
        }
        return regions(differs, columns, rows).map { region in
            let side = CGFloat(cell) / scale
            return CGRect(x: CGFloat(region.minX) * side, y: size.height - CGFloat(region.maxY) * side, width: CGFloat(region.width) * side, height: CGFloat(region.height) * side)
        }
    }

    /// Where there is text, in the page as shown.
    private static func lines(_ page: PDFPage) -> [CGRect] {
        guard let count = page.string?.utf16.count, count > 0, let all = page.selection(for: NSRange(location: 0, length: count)) else { return [] }
        return all.selectionsByLine().map { $0.bounds(for: page).applying(page.transform(for: .cropBox)) }.filter { !$0.isNull && !$0.isInfinite }
    }

    static func shownSize(_ page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    /// From the top row down.
    private static func render(_ page: PDFPage, _ width: Int, _ height: Int, _ scale: CGFloat) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            context.scaleBy(x: scale, y: scale)
            page.draw(with: .cropBox, to: context)
        }
        return pixels
    }

    /// Boxes around cells that touch, or nearly.
    private static func regions(_ cells: [Bool], _ columns: Int, _ rows: Int) -> [CGRect] {
        var left = cells, result: [CGRect] = []
        for start in left.indices where left[start] {
            var box = CGRect(x: start % columns, y: start / columns, width: 1, height: 1), queue = [start]
            left[start] = false
            while let at = queue.popLast() {
                box = box.union(CGRect(x: at % columns, y: at / columns, width: 1, height: 1))
                for y in max(at / columns - 2, 0)...min(at / columns + 2, rows - 1) {
                    for x in max(at % columns - 2, 0)...min(at % columns + 2, columns - 1) where left[y * columns + x] { left[y * columns + x] = false; queue.append(y * columns + x) }
                }
            }
            result.append(box)
        }
        return result
    }
}
