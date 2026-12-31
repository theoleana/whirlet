import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import CodeToPDFConverter

final class CodeToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { CodeToPDFConverter.converters }

    /// PDFKit starts a new line at an underscore, though the page doesn't.
    private func squeezed(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    func testCodeKeepsEveryLineAndGetsColours() throws {
        let code = "import Foundation\n\n/* a comment\n   over two lines */\nfunc greet(_ name: String) -> String {\n\treturn \"<b>Hi</b> & \\(name)\"  // żółć\n}\n"
        let pdf = try convert(write(code, "hello.swift"))
        keep(pdf, "code")
        let words = try text(pdf)
        for expected in ["hello.swift", "import Foundation", "over two lines */", "func greet(_ name: String) -> String {", "\"<b>Hi</b> & \\(name)\"", "// żółć"] {
            XCTAssertTrue(squeezed(words).contains(squeezed(expected)), "\(expected) in \(words)")
        }
        let lines = try ScriptEngine().highlight(code, language: "swift")
        XCTAssertEqual(lines.count, 8)
        XCTAssertEqual(lines[2], "<span class=\"hljs-comment\">/* a comment</span>")
        XCTAssertEqual(lines[3], "<span class=\"hljs-comment\">   over two lines */</span>")
    }

    func testCodeSettings() throws {
        let file = try write((1...90).map { "value = \($0 + 1000)" }.joined(separator: "\n"), "a.py")
        let plain = try output(file, option: "pdf", settings: ["code-to-pdf/lines": "off"]).url, usual = try convert(file)
        keep(plain, "code-plain")
        XCTAssertTrue(try text(usual).split(whereSeparator: \.isWhitespace).contains("42"))
        XCTAssertFalse(try text(plain).split(whereSeparator: \.isWhitespace).contains("42"))
        XCTAssertTrue(try text(plain).contains("value = 1042"))
        let widths = try ["small", "standard", "large"].map { choice -> CGFloat in
            let found = try XCTUnwrap(PDFDocument(url: output(file, option: "pdf", settings: ["code-to-pdf/text-size": choice]).url)?.findString("value = 1005", withOptions: []).first)
            return found.bounds(for: found.pages[0]).width
        }
        XCTAssertEqual(widths[0] / widths[1], 0.85, accuracy: 0.05); XCTAssertEqual(widths[2] / widths[1], 1.25, accuracy: 0.05)
    }

    func testLongFilesAndLongLines() throws {
        let code = (1...600).map { "value_\($0) = \($0)" }.joined(separator: "\n") + "\nlong = '" + String(repeating: "abcdefghij ", count: 60) + "THEEND'"
        let pdf = try convert(write(code, "long.py"))
        keep(pdf, "code-long")
        let words = try text(pdf)
        XCTAssertTrue(words.contains("value_600 = 600"))
        XCTAssertTrue(words.contains("THEEND"))
        XCTAssertGreaterThan(try XCTUnwrap(PDFDocument(url: pdf)).pageCount, 6)
    }

    func testEveryLanguageIsKnown() throws {
        let engine = try ScriptEngine()
        for language in Set(CodeToPDF.languages.values) where !language.isEmpty {
            // Unknown languages come back without any colours.
            let sample = "\"text\" 12 // x\n# y\n-- z\n<a b=\"c\">\nif else class end function return key = 1\nkey: 1\n+ add\n@@ -1 +1 @@\nmodule entity mov eax, 1"
            XCTAssertTrue(try engine.highlight(sample, language: language).joined().contains("hljs-"), language)
        }
        XCTAssertEqual(CodeToPDF.language(of: URL(fileURLWithPath: "/a.m"), "x = zeros(3);"), "matlab")
        XCTAssertEqual(CodeToPDF.language(of: URL(fileURLWithPath: "/a.m"), "#import <Foundation/Foundation.h>"), "objectivec")
    }

    private func notebook(_ cells: [[String: Any]]) throws -> URL {
        let all: [String: Any] = ["cells": cells, "metadata": ["language_info": ["name": "python"]], "nbformat": 4, "nbformat_minor": 5]
        return try save(JSONSerialization.data(withJSONObject: all), "work.ipynb")
    }

    private func png(_ side: Int) -> String {
        NSBitmapImageRep(cgImage: grainyPicture(side)).representation(using: .png, properties: [:])!.base64EncodedString()
    }

    func testNotebook() throws {
        let file = try notebook([
            ["cell_type": "markdown", "metadata": [:], "source": ["# My study\n", "Some *emphasis*, a_b_c and $E = mc^2$, costs $5 or `$x$`.\n\n", "$$\\int_0^1 \\frac{x_1^2}{\\sqrt{2}}\\,dx$$\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n![p](attachment:my%20pic.png)"],
             "attachments": ["my pic.png": ["image/png": png(60)]]],
            ["cell_type": "code", "execution_count": 3, "metadata": [:], "source": "import pandas as pd\nprint('hi')", "outputs": [
                ["output_type": "stream", "name": "stdout", "text": ["\u{1B}[31mred words\u{1B}[0m\n", "10%\r100% done\n"]],
                ["output_type": "execute_result", "data": ["text/html": ["<style>td{color:red}</style><table><tr><td>CellValue</td></tr></table>"], "text/plain": "hidden plain"]],
                ["output_type": "display_data", "metadata": [:], "data": ["image/png": png(120), "text/plain": "<Figure>"]],
                ["output_type": "display_data", "data": ["text/html": "<div><script>alert('ScriptText')</script></div>", "text/plain": "Fallback words"]],
                ["output_type": "execute_result", "data": ["text/latex": "$\\displaystyle \\alpha + \\beta$", "text/plain": "a+b"]],
                ["output_type": "error", "ename": "ValueError", "evalue": "bad", "traceback": ["\u{1B}[0;31mValueError\u{1B}[0m: bad value"]],
            ]],
        ])
        let pdf = try convert(file)
        keep(pdf, "notebook")
        let words = try text(pdf)
        for expected in ["My study", "emphasis", "a_b_c", "costs $5 or $x$", "[3]", "import pandas as pd", "red words", "100% done", "CellValue", "Fallback words", "ValueError: bad value"] {
            XCTAssertTrue(squeezed(words).contains(squeezed(expected)), "\(expected) in \(words)")
        }
        for unexpected in ["10%\n", "ScriptText", "hidden plain", "<Figure>", "\\frac", "\\int", "color:red"] {
            XCTAssertFalse(words.contains(unexpected), "\(unexpected) in \(words)")
        }
    }

    func testFormulas() throws {
        let engine = try ScriptEngine()
        XCTAssertTrue(try engine.markdown("\\begin{align}a_1&=b\\\\c&=d\\end{align}").contains("<mtable"))
        XCTAssertTrue(try engine.markdown("From \\(x\\) to \\[y\\]").contains("<math"))
        XCTAssertFalse(try engine.markdown("It cost $5 and then $10 more").contains("<math"))
        XCTAssertFalse(try engine.markdown("```\n$x$\n```").contains("<math"))
        _ = try engine.markdown("$\\newcommand{\\half}{\\frac12}$")
        XCTAssertTrue(try engine.markdown("$\\half$").contains("<mfrac"), "commands carry over to later cells")
    }

    /// The page asks a local web server for a picture, a style and a frame. Nothing may arrive there.
    func testNothingIsLoadedOrRun() throws {
        let server = try LocalServer()
        let address = "http://127.0.0.1:\(server.port)"
        let file = try notebook([
            ["cell_type": "markdown", "source": "Words ![x](\(address)/a.png) <img src=\"\(address)/b.png\"> <script>fetch('\(address)/c')</script><iframe src=\"\(address)/d\"></iframe>"],
            ["cell_type": "code", "source": "1", "outputs": [["output_type": "display_data", "data": ["text/html": "Shown <img src=x onerror=\"fetch('\(address)/e')\"><link rel=stylesheet href=\"\(address)/f\">"]]]],
        ])
        XCTAssertTrue(try text(convert(file)).contains("Shown"))
        XCTAssertEqual(server.connections, 0)
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.pdf")
        XCTAssertEqual(try convert(write("x = 1", "a.py")).lastPathComponent, "a 2.pdf")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        expectFailure(.empty, try save(Data(), "empty.py"))
        expectFailure(.empty, try write("\n  \n", "blank.py"))
        expectFailure(.damaged, try save(Data([0x47, 0, 1, 0, 9]), "video.ts"))
        expectFailure(.empty, try save(Data(), "empty.ipynb"))
        expectFailure(.damaged, try write("{\"cells\": [", "cut.ipynb"))
        expectFailure(.damaged, try write("[1]", "list.ipynb"))
        expectFailure(.oldNotebook, try write("{\"worksheets\": [], \"nbformat\": 3}", "old.ipynb"))
        expectFailure(.emptyNotebook, try write("{\"cells\": []}", "none.ipynb"))
        XCTAssertFalse(try names.contains { $0.hasSuffix(".pdf") })
    }
}

/// Counts who knocks, on this Mac only.
final class LocalServer {
    private let descriptor: Int32
    let port: UInt16

    init() throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        descriptor = listener
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 && getsockname(listener, $0, &length) == 0 }
        }
        guard bound, listen(descriptor, 8) == 0 else { throw URLError(.cannotConnectToHost) }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        port = UInt16(bigEndian: address.sin_port)
    }

    /// Waiting connections; the system accepts them on its own.
    var connections: Int {
        var count = 0
        while case let client = accept(descriptor, nil, nil), client >= 0 { close(client); count += 1 }
        return count
    }

    deinit { close(descriptor) }
}
