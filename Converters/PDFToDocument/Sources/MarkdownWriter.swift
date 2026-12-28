import Foundation

enum MarkdownWriter {
    /// `pictures` are the file names for the pictures, in order.
    static func text(_ document: Document, pictures: [String]) -> String {
        var result = "", pictures = pictures[...], list = 0  // 1 in a list with bullets, 2 with numbers.
        for block in document.blocks {
            var kind = 0
            let text: String
            switch block {
            case .heading(let level, let runs): text = String(repeating: "#", count: level) + " " + inline(runs)
            case .paragraph(let runs, _): text = guarded(inline(runs))
            case .item(let level, let number, let runs):
                kind = level > 0 && list > 0 ? list : number == nil ? 1 : 2
                text = String(repeating: "    ", count: level) + (number.map { "\($0). " } ?? "- ") + inline(runs)
            case .code(let lines):
                let fence = lines.contains { $0.contains("```") } ? "~~~~" : "```"
                text = ([fence] + lines + [fence]).joined(separator: "\n")
            case .table(let rows): text = table(rows)
            case .picture:
                guard let name = pictures.popFirst() else { continue }
                text = "![](\(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? name))"
            case .pageBreak: text = "---"
            }
            if !result.isEmpty { result += kind > 0 && kind == list ? "\n" : "\n\n" }
            result += text
            list = kind
        }
        return result + "\n"
    }

    private static func table(_ rows: [[[Run]]]) -> String {
        func line(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        var lines = rows.map { line($0.map { inline($0).replacingOccurrences(of: "|", with: "\\|") }) }
        lines.insert(line(rows[0].map { _ in "---" }), at: 1)
        return lines.joined(separator: "\n")
    }

    static func inline(_ runs: [Run]) -> String {
        runs.map { run in
            // Marks must touch the words, not the spaces around them.
            let core = run.text.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty else { return run.text }
            let before = run.text.prefix { $0 == " " }, after = run.text.reversed().prefix { $0 == " " }
            var text = escaped(core)
            if let link = run.link {
                text = "[\(text)](\(link.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")))"
            }
            let mark = (run.bold ? "**" : "") + (run.italic ? "*" : "")
            return before + mark + text + String(mark.reversed()) + String(after)
        }.joined()
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "([\\\\`*_\\[\\]<])", with: "\\\\$1", options: .regularExpression)
    }

    /// Ordinary text that happens to start like a heading, quote or list.
    private static func guarded(_ text: String) -> String {
        if text.range(of: "^[0-9]+[.)]( |$)", options: .regularExpression) != nil {
            return text.replacingOccurrences(of: "^([0-9]+)([.)])", with: "$1\\\\$2", options: .regularExpression)
        }
        return text.range(of: "^(#{1,6} |[-+>] |>|---)", options: .regularExpression) != nil ? "\\" + text : text
    }
}
