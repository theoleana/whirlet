import Foundation
import PDFKit

struct Word {
    /// What is compared: the same for curly and straight quotes, and for a word broken over two lines.
    let key: String
    let page: Int
    let range: NSRange
    /// Page numbers and repeating headers and footers. They move when the text does, so they are never reported as a change.
    var isQuiet = false
}

enum Words {
    /// Every word in reading order.
    static func all(in document: PDFDocument) -> [Word] {
        struct Line { let text: String, range: NSRange }
        let pages = (0..<document.pageCount).map { index -> (NSString, [Line]) in
            let text = (document.page(at: index)?.string ?? "") as NSString
            var lines: [Line] = []
            text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, _ in
                if let line = line?.trimmingCharacters(in: .whitespaces), !line.isEmpty { lines.append(Line(text: line, range: range)) }
            }
            return (text, lines)
        }
        func shape(_ line: String) -> String { line.replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression) }
        func isEdge(_ index: Int, _ count: Int) -> Bool { index < 2 || index >= count - 2 }
        var seen: [String: Int] = [:]
        for (_, lines) in pages { for shape in Set(lines.enumerated().filter { isEdge($0.offset, lines.count) && $0.element.text.count < 120 }.map { shape($0.element.text) }) { seen[shape, default: 0] += 1 } }
        let often = max(3, pages.count / 5)

        var words: [Word] = []
        for (page, (text, lines)) in pages.enumerated() {
            var broken: Word?
            for (index, line) in lines.enumerated() {
                let isPageNumber = line.text.range(of: #"^\W*(page )?[\divxlc]{1,5}( (of|/) \d+)?\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
                let isQuiet = (index == 0 || index == lines.count - 1) && isPageNumber || isEdge(index, lines.count) && seen[shape(line.text), default: 0] >= often
                var at = line.range.location
                while at < NSMaxRange(line.range) {
                    let rest = NSRange(location: at, length: NSMaxRange(line.range) - at)
                    let start = text.rangeOfCharacter(from: CharacterSet.whitespaces.inverted, options: [], range: rest).location
                    if start == NSNotFound { break }
                    let space = text.rangeOfCharacter(from: .whitespaces, options: [], range: NSRange(location: start, length: NSMaxRange(line.range) - start)).location
                    let end = space == NSNotFound ? NSMaxRange(line.range) : space
                    at = end
                    var word = Word(key: key(text.substring(with: NSRange(location: start, length: end - start))), page: page, range: NSRange(location: start, length: end - start), isQuiet: isQuiet)
                    if let first = broken {
                        if word.key.first?.isLowercase == true {
                            word = Word(key: first.key.dropLast() + word.key, page: page, range: NSUnionRange(first.range, word.range), isQuiet: isQuiet)
                        } else { words.append(first) }
                        broken = nil
                    }
                    if end == NSMaxRange(line.range), word.key.count > 2, word.key.hasSuffix("-") { broken = word } else if !word.key.isEmpty { words.append(word) }
                }
            }
            if let broken { words.append(broken) }
        }
        return words
    }

    private static func key(_ word: String) -> String {
        var key = word.precomposedStringWithCompatibilityMapping
        for (from, to) in [("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""), ("\u{ad}", ""), ("\u{2010}", "-"), ("\u{2011}", "-")] { key = key.replacingOccurrences(of: from, with: to) }
        return key
    }
}

/// Finds which words stayed.
enum Matching {
    /// Pairs of indexes that belong together, rising on both sides.
    static func pairs(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        var result: [(Int, Int)] = []
        solve(a[...], b[...], depth: 0, &result)
        return result
    }

    private static func solve(_ a: ArraySlice<String>, _ b: ArraySlice<String>, depth: Int, _ result: inout [(Int, Int)]) {
        var a = a, b = b, tail: [(Int, Int)] = []
        while let x = a.first, x == b.first { result.append((a.startIndex, b.startIndex)); a = a.dropFirst(); b = b.dropFirst() }
        while let x = a.last, x == b.last { tail.append((a.endIndex - 1, b.endIndex - 1)); a = a.dropLast(); b = b.dropLast() }
        defer { result.append(contentsOf: tail.reversed()) }
        if a.isEmpty || b.isEmpty { return }
        // Long texts are first cut at runs of words that are there exactly once on both sides. That is fast, and also neater.
        if a.count + b.count > 400, depth < 6 {
            let anchors = [6, 3, 1].lazy.map { unique(a, b, length: $0) }.first { !$0.isEmpty } ?? []
            if !anchors.isEmpty {
                var (i, j) = (a.startIndex, b.startIndex)
                for (x, y) in anchors where x >= i && y >= j {
                    solve(a[i..<x], b[j..<y], depth: depth + 1, &result)
                    result.append((x, y))
                    (i, j) = (x + 1, y + 1)
                }
                solve(a[i...], b[j...], depth: depth + 1, &result)
                return
            }
        }
        guard a.count + b.count < 20000 else { return }  // Nothing in common to hold on to.
        var gone = Set<Int>(), came = Set<Int>()
        for change in Array(b).difference(from: Array(a)) {
            switch change {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): came.insert(offset)
            }
        }
        let left = a.indices.filter { !gone.contains($0 - a.startIndex) }, right = b.indices.filter { !came.contains($0 - b.startIndex) }
        result.append(contentsOf: zip(left, right).map { ($0, $1) })
    }

    private static func unique(_ a: ArraySlice<String>, _ b: ArraySlice<String>, length: Int) -> [(Int, Int)] {
        func places(_ words: ArraySlice<String>) -> [ArraySlice<String>: Int] {
            guard words.count >= length else { return [:] }
            var places: [ArraySlice<String>: Int] = [:]
            for at in words.startIndex...(words.endIndex - length) { if places.updateValue(at, forKey: words[at..<at + length]) != nil { places[words[at..<at + length]] = -1 } }
            return places
        }
        let first = places(a), second = places(b)
        let both = first.compactMap { run, at -> (Int, Int)? in
            guard at >= 0, let other = second[run], other >= 0 else { return nil }
            return (at, other)
        }.sorted { $0.0 < $1.0 }
        // The longest rising row, so that text that moved elsewhere doesn't cross over.
        var ends: [Int] = [], before = [Int](repeating: -1, count: both.count)
        for index in both.indices {
            var low = 0, high = ends.count
            while low < high { let middle = (low + high) / 2; if both[ends[middle]].1 < both[index].1 { low = middle + 1 } else { high = middle } }
            before[index] = low > 0 ? ends[low - 1] : -1
            if low == ends.count { ends.append(index) } else { ends[low] = index }
        }
        var row: [(Int, Int)] = [], at = ends.last ?? -1
        while at >= 0 { row.append(both[at]); at = before[at] }
        return row.reversed()
    }
}
