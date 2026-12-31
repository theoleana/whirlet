import ConverterCore
import TestKit
import Network
import PDFKit
import XCTest
@testable import TextToPDFConverter

final class TextToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { TextToPDFConverter.converters }

    func testPlainTextKeepsEveryLineAndEncoding() throws {
        let lines = (1...200).map { "Line \($0): naïve café – ünï <b>not bold</b> & more" }.joined(separator: "\n")
        let pdf = try convert(write(lines, "notes.txt"))
        keep(pdf, "text")
        let result = try text(pdf)
        XCTAssertTrue(result.contains("Line 1: naïve café – ünï <b>not bold</b> & more"))
        XCTAssertTrue(result.contains("Line 200:"))
        XCTAssertGreaterThan(PDFDocument(url: pdf)!.pageCount, 2)
        XCTAssertTrue(try text(convert(write("Caf\u{E9} \u{A3}5", "old.txt", .windowsCP1252))).contains("Café £5"))
        XCTAssertTrue(try text(convert(write("Wide ünï", "wide.txt", .utf16))).contains("Wide ünï"))
    }

    func testTextSize() throws {
        let lines = (1...300).map { "Line \($0) of the notes" }
        for (file, option) in [(try write(lines.joined(separator: "\n"), "notes.txt"), "text"), (try write(lines.joined(separator: "\n\n"), "notes.md"), "markdown")] {
            var heights: [CGFloat] = [], counts: [Int] = []
            for choice in ["small", "standard", "large"] {
                let url = try output(file, option: "pdf", settings: ["text-to-pdf/text-size": choice]).url, document = try XCTUnwrap(PDFDocument(url: url))
                keep(url, "\(option)-\(choice)")
                let found = try XCTUnwrap(document.findString("Line 7 of the notes", withOptions: []).first)
                heights.append(found.bounds(for: found.pages[0]).width)
                counts.append(document.pageCount)
                XCTAssertTrue(try text(url).contains("Line 300 of the notes"), choice)
                XCTAssertEqual(document.page(at: 0)!.bounds(for: .mediaBox).width, 595, accuracy: 1)
            }
            XCTAssertEqual(heights[0] / heights[1], 0.85, accuracy: 0.05, option); XCTAssertEqual(heights[2] / heights[1], 1.25, accuracy: 0.05, option)
            XCTAssertEqual(counts, counts.sorted()); XCTAssertGreaterThan(counts[2], counts[0])
        }
    }

    func testMarkdown() throws {
        let source = """
            # Big title
            Some **bold**, *italic*, ~~gone~~ and `code` with a [link](https://example.com).

            - first
              - nested
            - second

            3. three
            4. four

            | Name | Empty | Amount |
            |------|-------|-------:|
            | Ada  |       | 12     |

            > quoted words

            ```swift
            let x = 1 < 2
            ```
            ---
            <div align="center">Inside HTML</div>
            """
        let html = try TextDocuments.markdown(write(source, "a.md"))
        for part in ["<h1>Big title</h1>", "<strong>bold</strong>", "<em>italic</em>", "<s>gone</s>", "<code>code</code>",
                     "<li value=\"3\">", "<th>Empty</th>", "<td>Ada</td><td></td><td>12</td>", "<blockquote>", "let x = 1 &lt; 2", "<hr>"] {
            XCTAssertTrue(html.contains(part), part)
        }
        let pdf = try convert(folder.appendingPathComponent("a.md"))
        keep(pdf, "markdown")
        let result = try text(pdf)
        for part in ["Big title", "nested", "quoted words", "Inside HTML"] { XCTAssertTrue(result.contains(part), part) }
        XCTAssertFalse(result.contains("**"))
    }

    func testCSV() throws {
        let rows = ["Name,City,Note"] + (1...150).map { "Person \($0),Zürich,\"likes a, b and c\"" }
        let pdf = try convert(write(rows.joined(separator: "\n"), "people.csv"))
        keep(pdf, "csv")
        let result = try text(pdf)
        XCTAssertTrue(result.contains("Person 150"))
        XCTAssertTrue(result.contains("Zürich"))
        let wide = (1...20).map { "Column \($0)" }.joined(separator: ",") + "\n" + (1...20).map { "v\($0)" }.joined(separator: ",")
        let widePDF = try convert(write(wide, "wide.csv"))
        keep(widePDF, "csv-wide")
        let page = try XCTUnwrap(PDFDocument(url: widePDF)?.page(at: 0))
        XCTAssertGreaterThan(page.bounds(for: .mediaBox).width, page.bounds(for: .mediaBox).height)
        XCTAssertTrue(page.string!.contains("v20"))
    }

    func testWebPagesStayOfflineAndScriptFree() throws {
        // A little web server that counts visitors. Nobody should come.
        let listener = try NWListener(using: .tcp, on: .any)
        let ready = expectation(description: "listening")
        let lock = NSLock()
        var visits = 0
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            lock.withLock { visits += 1 }
            connection.cancel()
        }
        listener.start(queue: .global())
        defer { listener.cancel() }
        wait(for: [ready], timeout: 5)
        let site = "http://127.0.0.1:\(listener.port!.rawValue)"

        // Check that the counter works.
        let visited = expectation(description: "control visit")
        URLSession.shared.dataTask(with: URL(string: "\(site)/control")!) { _, _, _ in visited.fulfill() }.resume()
        wait(for: [visited], timeout: 5)
        XCTAssertGreaterThan(lock.withLock { visits }, 0)
        lock.withLock { visits = 0 }

        _ = try write("body { color: rgb(200, 0, 0) }", "style.css")
        try Data(makePDF(pages: ["x"])).write(to: folder.appendingPathComponent("x.pdf"))
        let page = try write("""
            <html><head><link rel=preconnect href="\(site)"><link rel=dns-prefetch href="\(site)"><link rel=preload as=image href="\(site)/p.png">
            <link rel=stylesheet href="\(site)/a.css"><link rel=stylesheet href="style.css"><style>@import url(\(site)/b.css);
            @font-face { font-family: F; src: url(\(site)/f.woff) } p { font-family: F; background: url(\(site)/bg.png) }</style>
            <meta http-equiv=refresh content="0;url=\(site)/refresh"><script src="\(site)/s.js"></script></head>
            <body onload="document.body.innerHTML='SCRIPT RAN'"><p>Plain words ünï</p><img src="\(site)/i.png"><iframe src="\(site)/frame"></iframe>
            <video autoplay src="\(site)/v.mp4"></video><object data="\(site)/o"></object><iframe src="file:///etc/hosts"></iframe>
            <iframe src="../../../../../../../../etc/hosts"></iframe>
            <script>document.write('SCRIPT RAN'); fetch('\(site)/fetch')</script></body></html>
            """, "page.html")
        let pdf = try convert(page)
        keep(pdf, "html")
        let result = try text(pdf)
        XCTAssertTrue(result.contains("Plain words ünï"))
        XCTAssertFalse(result.contains("SCRIPT RAN"))
        XCTAssertFalse(result.contains("localhost"))
        _ = try convert(write("# Hi\n![remote](\(site)/m.png) <img src=\"\(site)/n.png\">", "remote.md"))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(lock.withLock { visits }, 0, "something was loaded from the network")
    }

    func testDamagedTextFiles() throws {
        let binary = Data((0..<4000).map { _ in UInt8.random(in: 0...255) } + [0, 0, 0])
        for name in ["a.txt", "a.md", "a.html", "a.csv"] {
            let url = folder.appendingPathComponent(name)
            try binary.write(to: url)
            expectFailure(.damaged, url)
            try Data().write(to: url)
            expectFailure(.empty, url)
        }
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, [])
    }

    func testCSVParsing() {
        XCTAssertEqual(TextDocuments.parseCSV("a,b\r\n\"x, \"\"y\"\"\n2\",é\r\n\r\nlast,"), [["a", "b"], ["x, \"y\"\n2", "é"], ["last", ""]])
        XCTAssertEqual(TextDocuments.parseCSV("a;b\n1,5;2"), [["a", "b"], ["1,5", "2"]])
    }
}
