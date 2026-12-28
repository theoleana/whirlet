import ConverterCore
import Foundation

/// Turns text, Markdown and CSV files into simple web pages, which WebRenderer then prints to PDF.
enum TextDocuments {
    static func plainText(_ file: URL) throws -> String {
        page("<pre class=\"text\">\(escape(try read(file)))</pre>")
    }

    static func html(_ file: URL) throws -> String { try read(file) }

    // MARK: Reading

    /// Works out the text encoding. Binary data dressed up as text is rejected.
    static func read(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw ConversionError.empty }
        let text: String
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard let wide = String(data: data, encoding: .utf16) else { throw ConversionError.damaged }
            text = wide
        } else if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if data.contains(0) {
            throw ConversionError.damaged
        } else if let declared = declaredEncoding(data), let decoded = String(data: data, encoding: declared) {
            text = decoded
        } else {
            var converted: NSString?
            NSString.stringEncoding(for: data, encodingOptions: [
                .suggestedEncodingsKey: [String.Encoding.windowsCP1252.rawValue], .allowLossyKey: false,
            ], convertedString: &converted, usedLossyConversion: nil)
            guard let converted else { throw ConversionError.damaged }
            text = converted as String
        }
        // Two or more control characters that text never contains: this is something else.
        let odd = text.unicodeScalars.lazy.filter { $0.value < 32 && ![9, 10, 11, 12, 13, 27].contains($0.value) }
        guard odd.prefix(2).count < 2 else { throw ConversionError.damaged }
        let clean = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        guard clean.contains(where: { !$0.isWhitespace }) else { throw ConversionError.empty }
        return clean
    }

    /// The charset an HTML file says it uses.
    private static func declaredEncoding(_ data: Data) -> String.Encoding? {
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
        guard let match = head.range(of: "charset\\s*=\\s*[\"']?[A-Za-z0-9_-]+", options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let name = head[match].split(whereSeparator: { "=\"' ".contains($0) }).last.map(String.init) ?? ""
        let code = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard code != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))
    }

    static func escape(_ text: some StringProtocol) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func page(_ body: String, extraStyle: String = "") -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        body { font: 11pt/1.5 -apple-system, "Helvetica Neue", sans-serif; color: #111; margin: 0; overflow-wrap: anywhere; }
        pre { white-space: pre-wrap; font: 9.5pt/1.45 ui-monospace, Menlo, monospace; }
        pre.text { margin: 0; tab-size: 4; }
        pre.code { background: #f4f4f6; border-radius: 5px; padding: 8pt 10pt; }
        code { font: 0.9em ui-monospace, Menlo, monospace; background: #f4f4f6; border-radius: 3px; padding: 0 2pt; }
        pre code { background: none; padding: 0; font: inherit; }
        h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.1em 0 0.45em; break-after: avoid; }
        h1 { font-size: 21pt; } h2 { font-size: 16pt; } h3 { font-size: 13pt; } h4, h5, h6 { font-size: 11pt; }
        body > :first-child { margin-top: 0; }
        p, ul, ol { margin: 0 0 0.7em; } li > p { margin: 0 0 0.25em; }
        blockquote { margin: 0 0 0.7em; padding-left: 10pt; border-left: 3px solid #ccc; color: #555; }
        table { border-collapse: collapse; margin: 0 0 0.9em; } tr { break-inside: avoid; }
        th, td { border: 0.5pt solid #bbb; padding: 3pt 6pt; text-align: left; vertical-align: top; }
        th { background: #f0f0f3; } hr { border: 0; border-top: 1px solid #ccc; margin: 1.2em 0; }
        img { max-width: 100%; } a { color: #0b57d0; }
        \(extraStyle)</style></head><body>\(body)</body></html>
        """
    }

    // MARK: Markdown

    static func markdown(_ file: URL) throws -> String {
        let source = try read(file)
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let text = try? AttributedString(markdown: source, options: options) else { throw ConversionError.damaged }

        typealias Block = PresentationIntent.IntentType
        var html = "", open: [Block] = [], cells = 0

        func close(downTo depth: Int) {
            while open.count > depth { html += closingTag(open.removeLast().kind, header: isHeader(open)) }
        }
        func isHeader(_ blocks: [Block]) -> Bool { blocks.contains { $0.kind == .tableHeaderRow } }

        for run in text.runs {
            let blocks = Array((run.presentationIntent?.components ?? []).reversed())
            var shared = 0
            while shared < min(open.count, blocks.count), open[shared].identity == blocks[shared].identity { shared += 1 }
            close(downTo: shared)
            for block in blocks[shared...] {
                switch block.kind {
                case .tableHeaderRow, .tableRow: cells = 0
                case .tableCell(let column):  // Empty cells have no text of their own, so fill the gaps.
                    let tag = isHeader(open) ? "th" : "td"
                    while cells < column { html += "<\(tag)></\(tag)>"; cells += 1 }
                    cells += 1
                default: break
                }
                html += openingTag(block.kind, header: isHeader(open))
                open.append(block)
            }
            if blocks.last?.kind != .thematicBreak { html += inline(run, String(text[run.range].characters)) }
        }
        close(downTo: 0)
        guard !html.isEmpty else { throw ConversionError.empty }
        return page(html)
    }

    private static func openingTag(_ kind: PresentationIntent.Kind, header: Bool) -> String {
        switch kind {
        case .paragraph: return "<p>"
        case .header(let level): return "<h\(level)>"
        case .orderedList: return "<ol>"
        case .unorderedList: return "<ul>"
        case .listItem(let ordinal): return "<li value=\"\(ordinal)\">"
        case .codeBlock: return "<pre class=\"code\"><code>"
        case .blockQuote: return "<blockquote>"
        case .thematicBreak: return "<hr>"
        case .table: return "<table>"
        case .tableHeaderRow, .tableRow: return "<tr>"
        case .tableCell: return header ? "<th>" : "<td>"
        @unknown default: return "<div>"
        }
    }

    private static func closingTag(_ kind: PresentationIntent.Kind, header: Bool) -> String {
        switch kind {
        case .paragraph: return "</p>"
        case .header(let level): return "</h\(level)>"
        case .orderedList: return "</ol>"
        case .unorderedList: return "</ul>"
        case .listItem: return "</li>"
        case .codeBlock: return "</code></pre>"
        case .blockQuote: return "</blockquote>"
        case .thematicBreak: return ""
        case .table: return "</table>"
        case .tableHeaderRow, .tableRow: return "</tr>"
        case .tableCell: return header ? "</th>" : "</td>"
        @unknown default: return "</div>"
        }
    }

    private static func inline(_ run: AttributedString.Runs.Run, _ text: String) -> String {
        let intent = run.inlinePresentationIntent ?? []
        if let image = run.imageURL {
            // Pictures next to the document are shown; ones on the internet are never fetched.
            guard image.scheme == nil else { return escape("[\(text)]") }
            return "<img src=\"\(escape(image.relativeString))\" alt=\"\(escape(text))\">"
        }
        if intent.contains(.lineBreak) { return "<br>" }
        if intent.contains(.inlineHTML) || intent.contains(.blockHTML) {
            if text.lowercased().hasPrefix("<br") { return "<br>" }
            // Keep the words, drop the tags.
            return escape(text.replacingOccurrences(of: "<!--[\\s\\S]*?-->|<[^>]*>", with: "", options: .regularExpression))
        }
        var html = escape(text)
        if intent.contains(.code) { html = "<code>\(html)</code>" }
        if intent.contains(.emphasized) { html = "<em>\(html)</em>" }
        if intent.contains(.stronglyEmphasized) { html = "<strong>\(html)</strong>" }
        if intent.contains(.strikethrough) { html = "<s>\(html)</s>" }
        if let link = run.link { html = "<a href=\"\(escape(link.absoluteString))\">\(html)</a>" }
        return html
    }

    // MARK: CSV

    static func csv(_ file: URL) throws -> (html: String, isWide: Bool) {
        let rows = parseCSV(try read(file))
        let columns = rows.map(\.count).max() ?? 0
        guard columns > 0 else { throw ConversionError.empty }
        var html = "<table>"
        for (index, row) in rows.enumerated() {
            let tag = index == 0 ? "th" : "td"
            if index == 0 { html += "<thead>" }
            html += "<tr>"
            for column in 0..<columns { html += "<\(tag)>\(column < row.count ? escape(row[column]) : "")</\(tag)>" }
            html += index == 0 ? "</tr></thead><tbody>" : "</tr>"
        }
        html += "</tbody></table>"
        let size = columns <= 8 ? 9.0 : max(4.5, 80.0 / Double(columns))
        let style = "table { width: 100%; font-size: \(size)pt; line-height: 1.3; } th, td { padding: \(size * 0.25)pt \(size * 0.45)pt; }"
        return (page(html, extraStyle: style), columns > 6)
    }

    /// Handles quoted values, and commas, semicolons or tabs as the separator (whichever the first line uses most).
    static func parseCSV(_ text: String) -> [[String]] {
        let scalars = Array(text.unicodeScalars)
        var counts: [Unicode.Scalar: Int] = [:], quoted = false
        for c in scalars {
            if c == "\"" { quoted.toggle() }
            if quoted { continue }
            if c == "\n" || c == "\r" { break }
            if c == "," || c == ";" || c == "\t" { counts[c, default: 0] += 1 }
        }
        let separator = ([",", ";", "\t"] as [Unicode.Scalar]).max { counts[$0, default: 0] < counts[$1, default: 0] }!

        var rows: [[String]] = [], row: [String] = [], value = String.UnicodeScalarView(), i = 0
        quoted = false
        func endValue() { row.append(String(value)); value = .init() }
        func endRow() {
            endValue()
            if row != [""] { rows.append(row) }
            row = []
        }
        while i < scalars.count {
            let c = scalars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < scalars.count, scalars[i + 1] == "\"" { value.append(c); i += 1 } else { quoted = false }
                } else { value.append(c) }
            } else if c == "\"" && value.isEmpty { quoted = true
            } else if c == separator { endValue()
            } else if c == "\n" || c == "\r" {
                if c == "\r", i + 1 < scalars.count, scalars[i + 1] == "\n" { i += 1 }
                endRow()
            } else { value.append(c) }
            i += 1
        }
        if !value.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}
