import Foundation

/// Lists of contents, where a row of dots leads to a page number. PDFKit often gives the numbers as a column of their own.
enum Contents {
    static func tidied(_ given: [Line]) -> [Line] {
        guard given.contains(where: hasDots) else { return given }
        var lines = given
        for dots in given where hasDots(dots) && dots.words[0].run.text.allSatisfy({ $0 == "." }) {
            // The dots may be apart from the title, with or without the number.
            guard let own = lines.firstIndex(where: { $0.box == dots.box }), let title = lines.firstIndex(where: { line in
                line.box != dots.box && line.box.maxX <= dots.box.minX + 2 && abs(line.box.minY - dots.box.minY) < dots.size * 0.4
            }) else { continue }
            lines[title] = Line(lines[title].words + dots.words)
            lines.remove(at: own)
        }
        var taken = Set<Int>(), result: [Line?] = lines
        for (index, line) in lines.enumerated() where hasDots(line) {
            let words = line.words.filter { word in !word.run.text.allSatisfy { $0 == "." } }
            guard !words.isEmpty else { continue }
            var tail = words.last.flatMap { word in isNumber(word.run.text) ? word : nil }
            if tail == nil, let other = lines.indices.first(where: { other in
                other != index && !taken.contains(other) && isNumber(lines[other].text) && lines[other].box.minX > line.box.minX
                    && abs(lines[other].box.midY - line.box.midY) < line.size * 0.4
            }) {
                taken.insert(other)
                tail = lines[other].words[0]
            }
            var kept = words.filter { $0.box != tail?.box }
            guard !kept.isEmpty else { continue }
            if var tail {
                let last = kept[kept.count - 1]
                var dots = last
                dots.run.text = "…"
                dots.box = CGRect(x: last.box.maxX + 1, y: last.box.minY, width: 1, height: last.box.height)
                // Close by, so that it isn't taken for a table.
                tail.box.origin.x = dots.box.maxX + 1
                kept += [dots, tail]
            }
            result[index] = Line(kept, isEntry: true)
        }
        return result.enumerated().compactMap { taken.contains($0.offset) ? nil : $0.element }
    }

    private static func isNumber(_ text: String) -> Bool { text.range(of: "^([0-9]{1,4}|[ivxl]+)$", options: .regularExpression) != nil }

    private static func hasDots(_ line: Line) -> Bool { line.text.range(of: "(\\. ?){5,}", options: .regularExpression) != nil }
}
