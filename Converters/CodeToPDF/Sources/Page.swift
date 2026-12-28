import ConverterCore
import Foundation

/// The look shared by code and notebooks.
enum Page {
    static func escape(_ text: some StringProtocol) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func html(_ body: String, style: String = "") -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>
        body { font: 10.5pt/1.5 -apple-system, "Helvetica Neue", sans-serif; color: #1a1a1a; margin: 0; overflow-wrap: anywhere; }
        code, pre, .line { font-family: ui-monospace, Menlo, monospace; }
        .source > .line, pre { font-size: 8.5pt; line-height: 1.45; }
        .line { position: relative; } .line code { display: block; white-space: pre-wrap; tab-size: 4; min-height: 1.45em; }
        .line i { position: absolute; left: 0; text-align: right; font-style: normal; color: #a0a4aa; }
        h1 { font-size: 13pt; margin: 0 0 8pt; padding-bottom: 5pt; border-bottom: 0.5pt solid #ccc; }
        .hljs-doctag, .hljs-keyword, .hljs-template-tag, .hljs-template-variable, .hljs-type, .hljs-variable.language_ { color: #cf222e; }
        .hljs-title, .hljs-title.class_, .hljs-title.function_ { color: #6f42c1; }
        .hljs-attr, .hljs-attribute, .hljs-literal, .hljs-meta, .hljs-number, .hljs-operator, .hljs-selector-attr, .hljs-selector-class,
        .hljs-selector-id, .hljs-variable, .hljs-section { color: #0550ae; }
        .hljs-regexp, .hljs-string { color: #0a5c36; } .hljs-built_in, .hljs-symbol, .hljs-bullet { color: #b0500a; }
        .hljs-comment, .hljs-formula { color: #6a737d; } .hljs-name, .hljs-quote, .hljs-selector-pseudo, .hljs-selector-tag { color: #22763a; }
        .hljs-addition { color: #22763a; background: #f0fff4; } .hljs-deletion { color: #b31d28; background: #ffeef0; }
        .hljs-emphasis { font-style: italic; } .hljs-strong { font-weight: 700; }
        \(style)</style></head><body>\(body)</body></html>
        """
    }
}

enum SourceText {
    /// Reads text in the usual encodings. Binary data is rejected.
    static func read(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw ConversionError.empty }
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { text = String(data: data, encoding: .utf16) }
        else if data.contains(0) { text = nil }
        else { text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) }
        guard let text else { throw ConversionError.damaged }
        guard text.contains(where: { !$0.isWhitespace && $0 != "\u{FEFF}" }) else { throw ConversionError.empty }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}
