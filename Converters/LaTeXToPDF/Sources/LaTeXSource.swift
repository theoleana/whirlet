import ConverterCore
import Foundation

/// What can be told from the document itself before typesetting. Works on bytes read as Latin-1, so that
/// documents in any encoding pass through unchanged.
struct LaTeXSource {
    enum Engine { case pdf, xe, lua }

    let engine: Engine
    /// Folders named in \include{chapters/one}: LaTeX wants to write there too.
    let includedFolders: [String]
    /// The document, with its references set to be sorted by BibTeX, which every TeX Live has. Biber often is missing.
    let prepared: Data

    init(_ data: Data) throws {
        guard !data.isEmpty else { throw ConversionError.empty }
        guard !data.contains(0), let text = String(data: data, encoding: .isoLatin1) else { throw ConversionError.damaged }
        guard text.contains(where: { !$0.isWhitespace }) else { throw ConversionError.empty }
        // Without comments, but the "% !TEX program" line counts.
        let code = text.replacingOccurrences(of: #"(?<!\\)%[^\r\n]*"#, with: "", options: .regularExpression)
        guard code.contains("\\documentclass") || code.contains("\\documentstyle") else {
            throw code.contains("\\") ? ConversionError.latexPart : ConversionError.notLaTeX
        }
        guard code.contains("\\begin{document}") else { throw ConversionError.latexPart }

        func matches(_ pattern: String, in text: String) -> [String] {
            let expression = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range(at: 1), in: text).map { String(text[$0]) }
            }
        }
        let wanted = matches(#"%\s*!\s*TEX\s+(?:TS-)?program\s*=\s*(\w+)"#, in: text).first?.lowercased()
        let packages = Set(matches(#"\\(?:usepackage|RequirePackage)\s*(?:\[[^\]]*\])?\s*\{([^}]*)\}"#, in: code)
            .flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } })
        if wanted == "lualatex" || code.contains("\\directlua") || !packages.isDisjoint(with: ["luacode", "luatexja", "luatexja-fontspec", "luamplib", "emoji"]) {
            engine = .lua
        } else if wanted == "xelatex" || !packages.isDisjoint(with: ["fontspec", "unicode-math", "polyglossia", "xeCJK", "xltxtra", "mathspec"]) {
            engine = .xe
        } else {
            engine = .pdf
        }

        includedFolders = Set(matches(#"\\include\s*\{([^}]*)/[^/}]*\}"#, in: code)).filter { !$0.hasPrefix("/") && !$0.contains("..") }.sorted()
        let changed = text.replacingOccurrences(of: #"backend\s*=\s*biber"#, with: "backend=bibtex", options: .regularExpression)
        prepared = changed.data(using: .isoLatin1) ?? data
    }
}

/// Reads LaTeX's own report.
struct LaTeXLog {
    /// Such as "Undefined control sequence (line 12)".
    let problems: [String]
    let wantsAnotherRun: Bool

    init(_ data: Data) {
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        var problems: [String] = []
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("! ") {
                problems.append(Self.plain(String(line.dropFirst(2))))
            } else if let match = line.range(of: #"^[^:\s][^:]*:\d+: "#, options: .regularExpression) {
                // With -file-line-error: "./chapter.tex:12: Undefined control sequence."
                let place = line[match].dropLast(2), number = place.split(separator: ":").last ?? ""
                let file = place.dropLast(number.count + 1).split(separator: "/").last.map(String.init) ?? ""
                var text = Self.plain(String(line[match.upperBound...]))
                // The unknown command is at the end of the next line.
                if text.hasPrefix("Undefined control sequence"), index + 1 < lines.count,
                   let command = lines[index + 1].range(of: #"\\[A-Za-z@]+\s*$"#, options: .regularExpression) {
                    text = "unknown command " + lines[index + 1][command].trimmingCharacters(in: .whitespaces)
                }
                problems.append("\(text) (\(file == "main.tex" ? "" : "\(file), ")line \(number))")
            }
        }
        // "==> Fatal error occurred" only sums up the ones before.
        self.problems = problems.filter { !$0.contains("==>") && !$0.hasPrefix("Emergency stop") }
        wantsAnotherRun = lines.contains { $0.contains("Rerun to get") || $0.contains("Rerun LaTeX") || $0.contains("(re)run") }
    }

    private static func plain(_ message: String) -> String {
        var text = message.replacingOccurrences(of: #"^(LaTeX|Package \S+|Class \S+) Error: "#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "`", with: "“").replacingOccurrences(of: "'", with: "”")
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    var note: String? {
        guard let first = problems.first else { return nil }
        return "LaTeX found \(problems.count == 1 ? "a problem" : "\(problems.count) problems"), so check the result: \(first)."
    }

    var failure: ConversionError {
        ConversionError(problems.first.map { "LaTeX couldn't finish it: \($0)" } ?? "LaTeX couldn't make any pages from it")
    }
}

extension ConversionError {
    static let latexPart = ConversionError("it's only a part of a LaTeX document. Drop the main .tex file, the one with \\documentclass")
    static let notLaTeX = ConversionError("it isn't a LaTeX document")
}
