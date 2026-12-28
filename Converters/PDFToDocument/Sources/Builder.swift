import CoreGraphics
import Foundation

/// Joins lines into blocks, going by size, position and the marks at the start of a line.
final class Builder {
    private let body: CGFloat
    private let headings: [CGFloat]
    private var blocks: [Block] = []
    /// Left edges of the list levels that are open.
    private var levels: [CGFloat] = []
    /// True while the last block came from the end of a page and may go on.
    private var mayContinue = false

    init(body: CGFloat, headings: [CGFloat]) {
        self.body = body
        self.headings = headings
    }

    func finish() -> [Block] {
        while blocks.last == .pageBreak { blocks.removeLast() }
        return blocks
    }

    func add(_ block: Block) {
        if block == .pageBreak, blocks.isEmpty || blocks.last == .pageBreak { return }
        blocks.append(block)
        levels = []
    }

    // MARK: Lines to blocks

    private enum Mark { case bullet, number(Int) }

    /// What a line starts with. `isSure` is false for signs that also turn up in ordinary text.
    private func mark(_ line: Line) -> (mark: Mark, isSure: Bool)? {
        guard line.words.count > 1 else { return nil }
        let first = line.words[0].run.text
        if ["•", "◦", "▪", "‣", "·", "○", "●", "■", "□", "►", "▶", "▸", "➤", "➢", "❖", "✓", "∙", "⁃"].contains(first) { return (.bullet, true) }
        if ["-", "–", "—", "*", "o"].contains(first) { return (.bullet, false) }
        if first.range(of: "^[0-9]{1,3}[.)]$", options: .regularExpression) != nil { return Int(first.dropLast()).map { (.number($0), false) } }
        return nil
    }

    private func heading(_ lines: [Line], isScan: Bool) -> Int? {
        let size = lines[0].size, text = lines.map(\.text).joined(separator: " ")
        guard text.contains(where: \.isLetter), text.count < 200, !lines[0].isEntry else { return nil }
        if !isScan, size >= body * 1.15, let level = headings.firstIndex(where: { size >= $0 * 0.93 }) { return min(level + 1, 6) }
        if !isScan, lines.count == 1, lines[0].isBold, text.count < 90, size >= body * 0.98, let last = text.last, !".,;:".contains(last) { return min(headings.count + 1, 6) }
        return nil
    }

    /// PDFKit sometimes splits a row: puts bullets and numbers back in front of their text, and table cells beside each other.
    private func rejoined(_ lines: [Line]) -> [Line] {
        lines.reduce(into: []) { result, line in
            if let last = result.last, !last.isEntry, abs(last.box.minY - line.box.minY) < line.size * 0.25, abs(last.size - line.size) < 1, line.box.minX > last.box.maxX {
                result[result.count - 1] = Line(last.words + line.words)
            } else if let last = result.last, last.words.count == 1, last.text.count <= 4, last.box.maxX <= line.box.minX + 1,
               abs(last.box.midY - line.box.midY) < line.size * 0.5, mark(Line(last.words + line.words)) != nil {
                result[result.count - 1] = Line(last.words + line.words)
            } else { result.append(line) }
        }
    }

    func add(_ input: [Line], on paper: CGSize, isScan: Bool) {
        let lines = rejoined(input)
        let isNewPage = mayContinue
        var index = 0, isFirst = true
        while index < lines.count {
            if let table = alignedTable(lines, from: index) {
                add(.table(table.rows)); index += table.count; isFirst = false
                continue
            }
            var group = [lines[index]]
            let start = mark(lines[index])
            if lines[index].isMono, lines[index].words.count > 0 {
                while index + group.count < lines.count, lines[index + group.count].isMono, group.last!.box.minY - lines[index + group.count].box.minY < body * 4,
                      group.last!.box.minY > lines[index + group.count].box.minY { group.append(lines[index + group.count]) }
                addCode(group)
            } else {
                while index + group.count < lines.count, continues(group, lines[index + group.count], in: lines, on: paper, isItem: start != nil, isScan: isScan) { group.append(lines[index + group.count]) }
                addText(group, start?.mark, on: paper, isScan: isScan, mayJoin: isFirst ? isNewPage : lines[index].box.midY > lines[index - 1].box.midY)  // Or the next column.
            }
            index += group.count
            isFirst = false
        }
        if !lines.isEmpty { mayContinue = true }
    }

    private func continues(_ group: [Line], _ next: Line, in lines: [Line], on paper: CGSize, isItem: Bool, isScan: Bool) -> Bool {
        let last = group.last!, first = group[0], size = max(last.size, 1)
        let step = last.box.midY - next.box.midY
        guard step > size * 0.3, step < size * 1.9, !next.isMono,
              abs(next.size - last.size) <= size * (isScan ? 0.4 : 0.08),
              next.box.minX < last.box.maxX, next.box.maxX > last.box.minX else { return false }
        if last.isEntry || next.isEntry { return false }
        if last.isBold != next.isBold, last.isBold, group.allSatisfy(\.isBold) { return false }
        // Lines in the same column show how far the text could have gone.
        let column = lines.filter { abs($0.box.minX - next.box.minX) < size * 4 && abs($0.size - size) < size * 0.4 }.map(\.box.maxX).max() ?? last.box.maxX
        let endedEarly = last.box.maxX + next.words[0].box.width + size * 0.6 < column
        if let mark = mark(next), mark.isSure || isItem || endedEarly || last.text.last.map({ ".:;?!".contains($0) }) == true { return false }
        if isItem, next.box.minX < first.box.minX + size * 0.4, endedEarly || next.text.first?.isLowercase != true { return false }
        let isCentred = abs(next.box.midX - last.box.midX) < size * 0.5 && abs(next.box.minX - last.box.minX) > size * 0.5
        if last.size >= body * 1.15, !isScan { return true }  // A title over several lines.
        // Slides have short points, often with drawn bullets that aren't text.
        if paper.width > paper.height, last.box.maxX < paper.width * 0.75, next.text.first?.isUppercase == true { return false }
        if endedEarly, !isCentred { return false }
        if !isItem, !isCentred, next.box.minX > last.box.minX + size * 0.8, group.count > 1 || next.box.minX > last.box.minX + size * 3 { return false }  // An indented first line.
        return true
    }

    private func addText(_ lines: [Line], _ mark: Mark?, on paper: CGSize, isScan: Bool, mayJoin: Bool) {
        if let level = heading(lines, isScan: isScan) { return add(.heading(level, joined(lines.map(\.words)).map { Run(text: $0.text, italic: $0.italic, link: $0.link) }.tidied)) }
        if let mark {
            let left = lines[0].box.minX
            while let last = levels.last, last > left + 4 { levels.removeLast() }
            if levels.last.map({ left > $0 + 4 }) ?? true { levels.append(left) }
            let kept = levels, words = [Array(lines[0].words.dropFirst())] + lines.dropFirst().map(\.words)
            var number: Int?
            if case .number(let value) = mark { number = value }
            add(.item(level: levels.count - 1, number: number, joined(words)))
            levels = kept
            return
        }
        let runs = joined(lines.map(\.words))
        // A sentence that runs over the page.
        if mayJoin, let previous = blocks.last, runs.text.first?.isLowercase == true {
            func glued(_ old: [Run]) -> [Run]? {
                guard let end = old.text.last, !".!?:;".contains(end) else { return nil }
                return Self.glue(old, runs)
            }
            if case .paragraph(let old, let centred) = previous, let new = glued(old) { blocks[blocks.count - 1] = .paragraph(new, centred: centred); return }
            if case .item(let level, let number, let old) = previous, let new = glued(old) { blocks[blocks.count - 1] = .item(level: level, number: number, new); return }
        }
        let isCentred = lines.allSatisfy { line in
            abs(line.box.midX - paper.width / 2) < 4 && line.box.minX > paper.width * 0.2
        }
        add(.paragraph(runs, centred: isCentred))
    }

    private func joined(_ lines: [[Word]]) -> [Run] {
        lines.filter { !$0.isEmpty }.map(Line.runs).reduce([]) { $0.isEmpty ? $1 : Self.glue($0, $1) }
    }

    /// Joins two lines with a space, or without one where a word was split by a hyphen.
    static func glue(_ first: [Run], _ second: [Run]) -> [Run] {
        guard var last = first.last, let next = second.first else { return first + second }
        let text = first.text
        if text.hasSuffix("-"), text.dropLast().last?.isLetter == true, next.text.first?.isLowercase == true {
            last.text.removeLast()
            return (first.dropLast() + [last] + second).tidied
        }
        var space = Run(text: " ")
        space.bold = last.bold && next.bold; space.italic = last.italic && next.italic
        if last.link == next.link { space.link = last.link }
        return (first + [space] + second).tidied
    }

    private func addCode(_ lines: [Line]) {
        let left = lines.map(\.box.minX).min() ?? 0
        let widths = lines.flatMap(\.words).filter { $0.run.text.count > 1 }.map { $0.box.width / CGFloat($0.run.text.count) }.sorted()
        let letter = widths.isEmpty ? body * 0.6 : max(widths[widths.count / 2], 1)
        var result: [String] = []
        for (index, line) in lines.enumerated() {
            if index > 0, lines[index - 1].box.midY - line.box.midY > line.size * 2 { result.append("") }
            var text = ""
            for word in line.words {
                let column = Int(((word.box.minX - left) / letter).rounded())
                text += String(repeating: " ", count: max(column - text.count, text.isEmpty ? 0 : 1)) + word.run.text
            }
            result.append(text)
        }
        if case .code(let before)? = blocks.last { blocks[blocks.count - 1] = .code(before + result) } else { add(.code(result)) }
    }

    /// Three or more lines whose parts stand in the same columns, as in a table drawn without lines.
    private func alignedTable(_ lines: [Line], from start: Int) -> (rows: [[[Run]]], count: Int)? {
        let first = lines[start].cells
        guard first.count > 1, mark(lines[start]) == nil, !lines[start].isMono else { return nil }
        var columns = first.map { Line($0).box }, rows = [first.map(Line.runs)], last = lines[start], neat = 0, pairs = 0
        for line in lines[(start + 1)...] {
            let step = last.box.midY - line.box.midY
            guard step > 0, step < line.size * 4, !line.isMono else { break }
            var row = [[Run]](repeating: [], count: columns.count), wider = columns, used = Set<Int>()
            for cell in line.cells {
                let box = Line(cell).box
                let over = columns.indices.filter { box.minX < columns[$0].maxX && box.maxX > columns[$0].minX }
                guard over.count == 1, used.insert(over[0]).inserted else { used = []; break }
                let column = columns[over[0]]
                row[over[0]] = Line.runs(cell)
                pairs += 1
                if abs(box.minX - column.minX) < 4 || abs(box.maxX - column.maxX) < 4 || abs(box.midX - column.midX) < 6 { neat += 1 }
                wider[over[0]] = column.union(box)
            }
            // A row may have empty cells, but not only one that is filled.
            guard used.count > 1 else { break }
            columns = wider; rows.append(row); last = line
        }
        return rows.count >= 3 && neat * 10 >= pairs * 6 ? (rows, rows.count) : nil
    }
}
