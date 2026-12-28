import Foundation

/// Turns the text of pages into something pleasant to listen to.
enum SpokenText {
    /// Joins lines into paragraphs, across pages too, and leaves out page numbers, and headers and footers that repeat.
    static func paragraphs(_ pages: [String]) -> [String] {
        let pages = pages.map { $0.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        func isEdge(_ index: Int, _ count: Int) -> Bool { index < 2 || index >= count - 2 }
        func shape(_ line: String) -> String { line.replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression).lowercased() }
        var seen: [String: Int] = [:]
        for lines in pages { for shape in Set(lines.enumerated().filter { isEdge($0.offset, lines.count) && $0.element.count < 120 }.map { shape($0.element) }) { seen[shape, default: 0] += 1 } }
        let often = max(3, pages.count / 5)

        var result: [String] = [], current = "", isShort = false
        func finish() {
            let text = tidy(current)
            if text.contains(where: { $0.isLetter || $0.isNumber }) { result.append(text) }
            current = ""
        }
        for lines in pages {
            let kept = lines.enumerated().filter { index, line in
                guard isEdge(index, lines.count) else { return true }
                return seen[shape(line), default: 0] < often && line.range(of: #"^(page )?[\divxlc]{1,5}( (of|/) \d+)?$"#, options: [.regularExpression, .caseInsensitive]) == nil
            }.map(\.element)
            let full = kept.map(\.count).max() ?? 0
            for line in kept {
                // A short line ends a heading, a list item or a paragraph, unless the sentence clearly goes on.
                if isShort, line.first?.isLowercase != true || current.last.map({ ".!?:;".contains($0) }) == true { finish() }
                if line.first.map({ "•◦▪–‣●○■".contains($0) }) == true { finish() }
                if current.hasSuffix("-"), line.first?.isLowercase == true { current = current.dropLast() + line } else { current += (current.isEmpty ? "" : " ") + line }
                isShort = line.count < full * 2 / 3 && !line.hasSuffix("-") && !line.hasSuffix(",")
            }
        }
        finish()
        return result
    }

    private static func tidy(_ text: String) -> String {
        var text = text
        for (pattern, with) in [
            (#"https?://(www\.)?([^\s/)\]]+)[^\s)\]]*"#, "$2"),   // Only the name of a website.
            (#"([.·_\-=*] ?){4,}"#, ", "),               // Dotted lines in contents.
            (#"^[•◦▪–‣●○■]\s*"#, ""),
            (#"\[(?=\[)"#, "[ "),                        // "[[" would give the voice an instruction.
            (#"\s+"#, " "),
        ] { text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        text = text.trimmingCharacters(in: .whitespaces)
        // Without a stop at the end, a heading runs into what follows.
        if let last = text.last, last.isLetter || last.isNumber || last == ")" { text += "." }
        return text
    }

    /// Pieces of a few minutes each.
    static func parts(_ paragraphs: [String], longest: Int = 3000) -> [String] {
        var parts: [String] = [], current = ""
        func add(_ text: Substring) {
            if !current.isEmpty, current.count + text.count > longest { parts.append(current); current = "" }
            current += text + "\n\n"
        }
        for paragraph in paragraphs {
            var rest = paragraph[...]
            while rest.count > longest {
                let head = rest.prefix(longest)
                let cut = head.range(of: ". ", options: .backwards)?.upperBound ?? head.lastIndex(of: " ") ?? head.endIndex
                add(rest[..<cut])
                rest = rest[cut...]
            }
            add(rest)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
