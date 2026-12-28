import ConverterCore
import Foundation
import WebPDF

/// Jupyter notebooks with their notes, formulas, code and saved results. No code is run, and scripts in results are left out.
struct NotebookToPDF: FileConverter {
    let info = ConverterInfo(id: "notebook-to-pdf", option: .pdf, accepts: ["ipynb"], produces: ["pdf"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw ConversionError.empty }
        guard let notebook = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ConversionError.damaged }
        guard let cells = notebook["cells"] as? [[String: Any]] else {
            throw notebook["worksheets"] == nil ? ConversionError.damaged : ConversionError.oldNotebook
        }
        let metadata = notebook["metadata"] as? [String: Any] ?? [:]
        let language = (metadata["language_info"] as? [String: Any])?["name"] as? String
            ?? (metadata["kernelspec"] as? [String: Any])?["language"] as? String ?? "python"

        let engine = try ScriptEngine()
        var parts: [String] = []
        for cell in cells {
            if job.isCancelled { throw ConversionError.cancelled }
            let source = Self.text(cell["source"])
            switch cell["cell_type"] as? String {
            case "markdown":
                let html = Self.withoutScripts(try engine.markdown(source))
                parts.append("<div class=\"notes\">\(Self.attach(cell["attachments"] as? [String: Any] ?? [:], to: html))</div>")
            case "code":
                let outputs = cell["outputs"] as? [[String: Any]] ?? []
                if source.isEmpty && outputs.isEmpty { continue }
                let number = (cell["execution_count"] as? Int).map(String.init) ?? " "
                let code = try engine.highlight(source, language: language.lowercased() == "ipython" ? "python" : language.lowercased()).joined(separator: "\n")
                parts.append("<div class=\"in\"><b>[\(number)]</b><pre class=\"block\"><code>\(code)</code></pre></div>")
                for output in outputs { parts.append("<div class=\"out\">\(try Self.html(output, engine))</div>") }
            case "raw": if !source.isEmpty { parts.append("<pre>\(Page.escape(source))</pre>") }
            default: break
            }
        }
        guard parts.contains(where: { !$0.isEmpty }) else { throw ConversionError.emptyNotebook }
        let pdf = try WebRenderer.pdf(Page.html(parts.joined(separator: "\n"), style: Self.style), folder: file.deletingLastPathComponent(), job: job)
        return Output(url: try job.save(pdf, beside: file, type: "pdf"))
    }

    /// Text is stored as one string or as a list of lines.
    static func text(_ value: Any?) -> String { (value as? [String])?.joined() ?? value as? String ?? "" }

    private static func html(_ output: [String: Any], _ engine: ScriptEngine) throws -> String {
        switch output["output_type"] as? String {
        case "stream": return "<pre>\(Page.escape(plain(text(output["text"]))))</pre>"
        case "error":
            let trace = (output["traceback"] as? [String])?.joined(separator: "\n") ?? "\(text(output["ename"])): \(text(output["evalue"]))"
            return "<pre class=\"error\">\(Page.escape(plain(trace)))</pre>"
        default: break
        }
        guard let data = output["data"] as? [String: Any] else { return "" }
        for type in ["image/png", "image/jpeg", "image/gif", "image/webp"] {
            let picture = text(data[type]).filter { !$0.isWhitespace }
            if !picture.isEmpty, Data(base64Encoded: picture) != nil { return image(type, picture, output) }
        }
        let drawing = text(data["image/svg+xml"])
        if !drawing.isEmpty { return image("image/svg+xml", Data(drawing.utf8).base64EncodedString(), output) }
        let web = withoutScripts(text(data["text/html"]))
        // Interactive charts are only a script: show their text instead.
        let words = web.replacingOccurrences(of: "<[^>]*>|&nbsp;", with: "", options: .regularExpression)
        if words.contains(where: { !$0.isWhitespace }) || web.contains("<img") { return "<div class=\"web\">\(web)</div>" }
        let formula = text(data["text/latex"])
        if !formula.isEmpty { return try engine.formula(formula) }
        let notes = text(data["text/markdown"])
        if !notes.isEmpty { return withoutScripts(try engine.markdown(notes)) }
        let words2 = text(data["text/plain"])
        return words2.isEmpty ? "" : "<pre>\(Page.escape(plain(words2)))</pre>"
    }

    private static func image(_ type: String, _ base64: String, _ output: [String: Any]) -> String {
        let size = (output["metadata"] as? [String: Any])?[type] as? [String: Any]
        let width = (size?["width"] as? NSNumber).map { " width=\"\($0.intValue)\"" } ?? ""
        return "<img src=\"data:\(type);base64,\(base64)\"\(width)>"
    }

    /// Without the colour codes meant for a terminal, and with progress bars at their last state.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            .map { $0.split(separator: "\r").last.map(String.init) ?? "" }.joined(separator: "\n")
    }

    /// The renderer runs no scripts anyway. Styles go too, because they could change the rest of the page.
    static func withoutScripts(_ html: String) -> String {
        html.replacingOccurrences(of: #"<(script|style|iframe|object|title)\b[\s\S]*?</\1\s*>|</?(script|style|iframe|object|embed|link|meta|base|html|head|body)\b[^>]*>"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// Pictures pasted into notes are stored in the notebook itself.
    private static func attach(_ attachments: [String: Any], to html: String) -> String {
        var html = html
        for (name, value) in attachments {
            guard let (type, base64) = (value as? [String: Any])?.first, type.hasPrefix("image/") else { continue }
            let data = "data:\(type);base64,\(text(base64).filter { !$0.isWhitespace })"
            for written in Set([name, name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name]) {
                html = html.replacingOccurrences(of: "attachment:\(Page.escape(written))", with: data)
            }
        }
        return html
    }

    private static let style = """
        h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1em 0 0.4em; padding: 0; border: 0; break-after: avoid; }
        h1 { font-size: 20pt; } h2 { font-size: 15.5pt; } h3 { font-size: 12.5pt; } h4, h5, h6 { font-size: 10.5pt; }
        body > :first-child > :first-child { margin-top: 0; }
        p, ul, ol { margin: 0 0 0.6em; } li > p { margin: 0 0 0.2em; } .notes { margin: 0 0 8pt; }
        pre { margin: 0; white-space: pre-wrap; tab-size: 4; } pre.block { background: #f5f6f8; border-radius: 4px; padding: 6pt 8pt; }
        p code, li code, td code { font-size: 0.9em; background: #f5f6f8; border-radius: 3px; padding: 0 2pt; }
        .in { margin: 8pt 0 4pt; } .in b { font: 7pt ui-monospace, Menlo, monospace; color: #8a8f98; white-space: pre; }
        .out { margin: 0 0 6pt; padding-left: 8pt; } .out pre { line-height: 1.35; } pre.error { background: #fdecec; padding: 6pt 8pt; border-radius: 4px; }
        img { max-width: 100%; break-inside: avoid; } blockquote { margin: 0 0 0.6em; padding-left: 10pt; border-left: 3px solid #ccc; color: #555; }
        table { border-collapse: collapse; margin: 0 0 0.6em; font-size: 8.5pt; } tr { break-inside: avoid; }
        th, td { border: 0.5pt solid #ccc; padding: 2pt 5pt; text-align: left; vertical-align: top; } th { background: #f0f1f3; }
        math[display=block] { margin: 0.5em 0; } a { color: #0b57d0; }
        """
}

extension ConversionError {
    static let oldNotebook = ConversionError("it's a very old kind of notebook. Open it in Jupyter, save it, and try again")
    static let emptyNotebook = ConversionError("the notebook is empty")
}
