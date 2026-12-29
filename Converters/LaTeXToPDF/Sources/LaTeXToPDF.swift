import ConverterCore
import CoreGraphics
import Foundation

public let converters: [any Converter] = [LaTeXToPDF()]

/// Typesets a LaTeX document with the TeX Live or MacTeX that is on this Mac, or else with TinyTeX. Pictures, chapters and references are read from the
/// document's own folder; everything LaTeX writes goes to a temporary folder. macOS's own sandbox enforces both, because
/// a document is a program that could otherwise read or change any of the owner's files.
struct LaTeXToPDF: FileConverter {
    var pdfLaTeX = Tool.download(.tinyTeX, program: "pdflatex")
    var xeLaTeX = Tool.download(.tinyTeX, program: "xelatex")
    var luaLaTeX = Tool.download(.tinyTeX, program: "lualatex")
    var xeToPDF = Tool.download(.tinyTeX, program: "xdvipdfmx")
    var bibTeX = Tool.download(.tinyTeX, program: "bibtex")
    var makeIndex = Tool.download(.tinyTeX, program: "makeindex")
    var timeout: TimeInterval = 180
    private static let sandbox = Tool.system("/usr/bin/sandbox-exec")

    var info: ConverterInfo {
        ConverterInfo(id: "latex-to-pdf", option: .pdf, accepts: ["tex", "ltx", "latex"], produces: ["pdf"],
                      tools: [pdfLaTeX, xeLaTeX, luaLaTeX, xeToPDF, bibTeX, makeIndex, Self.sandbox])
    }

    private static let most = 5  // Runs until page numbers and references settle.

    /// Later rules win. Looking up whether a folder exists stays allowed, or paths couldn't be followed.
    private static let rules = """
        (version 1)
        (allow default)
        (deny network*)
        (deny file-write*)
        (allow file-write* (subpath (param "WORK")) (literal "/dev/null") (literal "/dev/tty"))
        (deny file-read-data (subpath "/Users") (subpath "/Volumes") (subpath "/private/var/folders") (subpath "/private/tmp"))
        (allow file-read-data (subpath (param "WORK")) (subpath (param "DOCUMENTS")) (subpath (param "FONTS")) (subpath (param "TEX")))
        """

    func convert(_ file: URL, job: Job) throws -> Output {
        let source = try LaTeXSource(Data(contentsOf: file))
        let engine = try [.pdf: pdfLaTeX, .xe: xeLaTeX, .lua: luaLaTeX][source.engine]!.locate()
        let sandbox = try Self.sandbox.locate(), folder = file.deletingLastPathComponent().resolvingSymlinksInPath()

        // TinyTeX is in the owner's Library, which is otherwise closed to documents.
        let tex = realPath(Download.tinyTeX.find()?.tree ?? URL(fileURLWithPath: "/usr/bin")).path

        return try job.withTemporaryFolder { temporary in
            // /var is a link to /private/var, and LaTeX compares the paths it may write to.
            let temporary = realPath(temporary), folder = realPath(folder)
            let work = temporary.appendingPathComponent("out"), main = temporary.appendingPathComponent("main.tex")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            for name in source.includedFolders {
                try? FileManager.default.createDirectory(at: work.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            try source.prepared.write(to: main)

            let environment = [
                "PATH": "\(engine.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "en_US.UTF-8", "max_print_line": "10000",
                "openout_any": "p", "shell_escape": "f", "TEXMFOUTPUT": work.path, "TEXMFVAR": temporary.path + "/var", "TEXMFCACHE": temporary.path + "/var", // Documents can't run programs or write elsewhere.
                "TEXINPUTS": ".:\(work.path):", "BIBINPUTS": "\(work.path):\(folder.path):", "BSTINPUTS": "\(folder.path):",
            ]
            func run(_ program: URL, _ arguments: [String], in place: URL) throws {
                let fonts = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Fonts"
                _ = try job.run(sandbox, ["-D", "WORK=\(temporary.path)", "-D", "DOCUMENTS=\(folder.path)", "-D", "FONTS=\(fonts)", "-D", "TEX=\(tex)",
                                          "-p", Self.rules, program.path] + arguments,
                                in: place, environment: environment, timeout: timeout)
            }
            func result(_ type: String) -> URL { work.appendingPathComponent("document.\(type)") }
            func contents(_ type: String) -> Data { (try? Data(contentsOf: result(type))) ?? Data() }
            func typeset() throws {
                try run(engine, (source.engine == .xe ? ["-no-pdf"] : []) + [
                    "-interaction=nonstopmode", "-no-shell-escape", "-file-line-error", "-output-directory=\(work.path)", "-jobname=document",
                    "\\PassOptionsToPackage{backend=bibtex}{biblatex}\\input{\(main.path)}",
                ], in: folder)
                // XeLaTeX would start this second step itself, but without quotes, which fails in "Application Support".
                if source.engine == .xe, !contents("xdv").isEmpty { try run(xeToPDF.locate(), ["-q", "-E", "-o", result("pdf").path, result("xdv").path], in: folder) }
            }

            job.report(nil, "Typesetting")
            try typeset()
            guard !contents("pdf").isEmpty else { throw LaTeXLog(contents("log")).failure }
            if contents("aux").range(of: Data("\\bibdata".utf8)) != nil {
                try run(bibTeX.locate(), ["document"], in: work)
            }
            if !contents("idx").isEmpty {
                try run(makeIndex.locate(), ["document.idx"], in: work)
            }
            for round in 2...Self.most {
                let before = ["aux", "toc", "lof", "lot", "out", "bbl", "ind"].map(contents)
                try typeset()
                let after = ["aux", "toc", "lof", "lot", "out", "bbl", "ind"].map(contents)
                if round > 2 || !LaTeXLog(contents("log")).wantsAnotherRun, before == after { break }
            }

            let log = LaTeXLog(contents("log")), pdf = contents("pdf")
            guard !pdf.isEmpty, let document = CGPDFDocument(CGDataProvider(data: pdf as CFData)!), document.numberOfPages > 0
            else { throw log.failure }
            return Output(url: try job.save(pdf, beside: file, type: "pdf"), note: log.note)
        }
    }

    /// As the sandbox sees it: Foundation leaves /var alone, though it is a link to /private/var.
    private func realPath(_ url: URL) -> URL {
        guard let path = realpath(url.path, nil) else { return url }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }
}
