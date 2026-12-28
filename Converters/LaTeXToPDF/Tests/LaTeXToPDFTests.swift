import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import LaTeXToPDFConverter

final class LaTeXToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { LaTeXToPDFConverter.converters }

    private func document(_ body: String, _ preamble: String = "") -> String {
        "\\documentclass{article}\n\(preamble)\n\\begin{document}\n\(body)\n\\end{document}\n"
    }

    func testReferencesContentsPicturesAndChapters() throws {
        let chapters = folder.appendingPathComponent("chapters")
        try FileManager.default.createDirectory(at: chapters, withIntermediateDirectories: true)
        try Data("\\section{Second}\\label{sec:two} From the chapter file.".utf8).write(to: chapters.appendingPathComponent("two.tex"))
        try makePDF(pages: ["PictureWords"]).write(to: folder.appendingPathComponent("my picture.pdf"))
        _ = try write("@book{knuth, author={Donald Knuth}, title={The TeXbook}, year={1984}, publisher={Addison}}", "refs.bib")
        let file = try write(document("""
            \\tableofcontents \\section{First} See section \\ref{sec:two} and \\cite{knuth}. $\\int_0^1 x^2\\,dx$
            \\includegraphics[width=5cm]{{my picture}.pdf} \\include{chapters/two}
            \\bibliographystyle{plain}\\bibliography{refs}
            """, "\\usepackage{graphicx}\\usepackage{hyperref}"), "my paper.tex")
        let before = try names
        let output = try output(file)
        keep(output.url, "latex")
        XCTAssertEqual(output.url.lastPathComponent, "my paper.pdf")
        XCTAssertNil(output.note)
        let words = try text(output.url)
        for expected in ["Contents", "From the chapter file", "See section 2 and [1]", "PictureWords", "The TeXbook"] {
            XCTAssertTrue(words.contains(expected), "\(expected) in \(words)")
        }
        XCTAssertFalse(words.contains("??"))
        XCTAssertEqual(try names, (before + ["my paper.pdf"]).sorted(), "only the PDF is added")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: chapters.path), ["two.tex"])
    }

    func testBiblatexWithoutBiber() throws {
        _ = try write("@article{a, author={Ada Lovelace}, title={Notes}, journal={Memoirs}, year={1843}}", "refs.bib")
        let file = try write(document("As \\textcite{a} says. \\printbibliography", "\\usepackage[backend=biber,style=authoryear]{biblatex}\\addbibresource{refs.bib}"), "b.tex")
        let words = try text(convert(file))
        XCTAssertTrue(words.contains("Lovelace (1843)"), words)
        XCTAssertTrue(words.contains("Memoirs"), words)
    }

    func testIndex() throws {
        let words = try text(convert(write(document("Apple\\index{apple} \\printindex", "\\usepackage{makeidx}\\makeindex"), "i.tex")))
        XCTAssertTrue(words.contains("Index"), words)
    }

    func testOtherEngines() throws {
        let xe = try convert(write(document("Żółć ελληνικά", "\\usepackage{fontspec}\\setmainfont{Helvetica Neue}"), "xe.tex"))
        keep(xe, "xelatex")
        XCTAssertTrue(try text(xe).contains("ελληνικά"))
        let lua = try convert(write(document("\\directlua{tex.print(6*7)}"), "lua.tex"))
        XCTAssertTrue(try text(lua).contains("42"))
    }

    func testSmallMistakesStillGiveAPDFWithANote() throws {
        let output = try output(write(document("Hello \\nonsense world"), "m.tex"))
        XCTAssertEqual(output.note, "LaTeX found a problem, so check the result: unknown command \\nonsense (line 4).")
        XCTAssertTrue(try text(output.url).contains("world"))
    }

    func testMissingPackage() throws {
        let file = try write(document("Hi", "\\usepackage{no-such-package}"), "p.tex")
        XCTAssertThrowsError(try convert(file)) {
            XCTAssertTrue(($0 as? ConversionError)?.message.contains("no-such-package") == true, "\($0)")
        }
        XCTAssertEqual(try names, ["p.tex"])
    }

    /// A document can't look at or touch anything outside its own folder.
    func testStaysInItsFolder() throws {
        let inner = folder.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        _ = try write("TOPSECRET", "outside.txt")
        let target = folder.appendingPathComponent("written.txt").path
        let bodies = [
            "a": "Before \\input{\(folder.path)/outside.txt} after",
            "b": "Before \\newwrite\\f\\immediate\\openout\\f=\(target) \\immediate\\write\\f{x}\\immediate\\closeout\\f after",
            "c": "Before \\immediate\\write18{touch '\(target)'} after",
            "d": "Before \\directlua{local f = io.open('\(target)', 'w') if f then f:write('x') f:close() end local g = io.open('\(folder.path)/outside.txt') if g then tex.print(g:read('*a')) end pcall(os.execute, 'touch \(target)')} after",
            "e": "Before \\newwrite\\f\\immediate\\openout\\f=beside.txt \\immediate\\write\\f{x}\\immediate\\closeout\\f after",
        ]
        for (name, body) in bodies {
            let file = inner.appendingPathComponent("\(name).tex")
            try Data(document(body).utf8).write(to: file)
            if let output = try? output(file) { XCTAssertFalse(try text(output.url).contains("TOPSECRET"), name) }
        }
        XCTAssertEqual(try names, ["inner", "outside.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: inner.appendingPathComponent("beside.txt").path))
    }

    func testEndlessDocumentIsStopped() throws {
        let file = try write(document("\\def\\x{\\x}\\x"), "loop.tex")
        try checkStoppingLeavesNothing([file], after: 2)
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.pdf")
        XCTAssertEqual(try convert(write(document("Hello"), "a.tex")).lastPathComponent, "a 2.pdf")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        expectFailure(.empty, try save(Data(), "empty.tex"))
        expectFailure(.damaged, try save(Data([1, 0, 2, 0]), "binary.tex"))
        expectFailure(.latexPart, try write("\\section{Only a chapter}", "part.tex"))
        expectFailure(.notLaTeX, try write("just words", "words.tex"))
        XCTAssertEqual(try names, ["binary.tex", "empty.tex", "part.tex", "words.tex"])
    }
}
