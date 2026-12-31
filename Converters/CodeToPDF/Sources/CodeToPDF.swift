import ConverterCore
import Foundation
import WebPDF

public let converters: [any Converter] = [CodeToPDF(), NotebookToPDF()]

/// Source code with colours and line numbers.
struct CodeToPDF: FileConverter {
    let info = ConverterInfo(id: "code-to-pdf", option: .pdf, accepts: Self.languages.keys.sorted(), produces: ["pdf"], settings: [
        TextSize.setting("Text size of code"),
        ConverterSetting(id: "lines", title: "Line numbers in code", choices: [.init("on", "On", "beside every line"), .init("off", "Off", "only the code")], usual: "on"),
    ])

    func convert(_ file: URL, job: Job) throws -> Output {
        let code = try SourceText.read(file).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = try ScriptEngine().highlight(code, language: Self.language(of: file, code))
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        if job.isCancelled { throw ConversionError.cancelled }
        let digits = String(lines.count).count, isNumbered = job.setting("lines") != "off"
        let body = lines.enumerated().map { "<div class=\"line\">\(isNumbered ? "<i>\($0 + 1)</i>" : "")<code>\($1.isEmpty ? " " : $1)</code></div>" }.joined()
        let html = Page.html("<h1>\(Page.escape(file.lastPathComponent))</h1><div class=\"source\">\(body)</div>",
                             style: !isNumbered ? "" : ".line i { width: \(digits + 1)ch; } .line code { padding-left: \(digits + 3)ch; }")
        return Output(url: try job.save(WebRenderer.pdf(TextSize.apply(job.setting("text-size"), to: html), folder: nil, job: job), beside: file, type: "pdf"))
    }

    /// Extension → highlight.js language. "" means no colours. Text, Markdown, HTML and CSV belong to TextToPDF.
    static let languages: [String: String] = {
        var all: [String: String] = [:]
        for (language, types) in [
            "swift": "swift", "python": "py pyw pyi", "javascript": "js mjs cjs jsx", "typescript": "ts tsx", "java": "java", "kotlin": "kt kts",
            "c": "c h", "cpp": "cpp cc cxx hpp hh hxx", "arduino": "ino", "objectivec": "m mm", "csharp": "cs", "go": "go", "rust": "rs",
            "ruby": "rb", "php": "php", "perl": "pl pm", "lua": "lua", "r": "r", "julia": "jl", "scala": "scala", "dart": "dart", "haskell": "hs",
            "elixir": "ex exs", "clojure": "clj", "groovy": "groovy gradle", "fortran": "f90 f95 f", "vbnet": "vb", "powershell": "ps1",
            "bash": "sh bash zsh command", "sql": "sql", "css": "css", "scss": "scss", "less": "less", "json": "json jsonl geojson",
            "xml": "xml plist xsd xsl", "yaml": "yaml yml", "ini": "toml ini cfg conf", "properties": "properties", "cmake": "cmake",
            "makefile": "mk", "diff": "diff patch", "graphql": "graphql", "verilog": "v sv", "vhdl": "vhd vhdl", "x86asm": "asm s", "tcl": "tcl",
            "": "log",
        ] { for type in types.split(separator: " ") { all[String(type)] = language } }
        return all
    }()

    static func language(of file: URL, _ code: String) -> String? {
        let type = file.pathExtension.lowercased()
        // Both MATLAB and Objective-C use .m.
        if type == "m", code.range(of: #"(?m)^\s*(#import|#include|@interface|@implementation|@import)"#, options: .regularExpression) == nil { return "matlab" }
        return languages[type]
    }
}
