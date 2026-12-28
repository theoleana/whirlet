import Network
import PDFKit
import XCTest
@testable import ConverterCore

final class DocumentTests: SampleTestCase {
    // MARK: Text, Markdown, HTML, CSV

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

    // MARK: Office

    /// Samples written by LibreOffice itself and, for text documents, also by Apple's textutil.
    private func tool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) \(arguments)")
    }

    private func requireOffice() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: OfficeConverter.program.path), "LibreOffice is not installed")
    }

    private func officeSamples(from source: URL, to formats: [String]) throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("samples-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: profile) }
        for format in formats {
            try tool(OfficeConverter.program.path, ["-env:UserInstallation=\(profile.absoluteString)", "--headless", "--convert-to", format, "--outdir", folder.path, source.path])
        }
    }

    private static let odf = """
        xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0" \
        xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" \
        xmlns:of="urn:oasis:names:tc:opendocument:xmlns:of:1.2" office:version="1.2"
        """

    func testTextDocuments() throws {
        try requireOffice()
        let html = try write("""
            <html><head><meta charset=utf-8></head><body><h1>Quarterly report</h1><p>Some <b>bold</b> and <i>italic</i> words, naïve café.</p>
            <ul><li>First point</li><li>Second point</li></ul>
            <table border=1><tr><th>Item</th><th>Cost</th></tr><tr><td>Paper</td><td>£12</td></tr></table></body></html>
            """, "source.html")
        for format in ["docx", "doc", "odt", "rtf"] {
            let file = folder.appendingPathComponent("apple \(format).\(format)")
            try tool("/usr/bin/textutil", ["-convert", format, "-output", file.path, html.path])
            let pdf = try convert(file)
            keep(pdf, "word-\(format)")
            for part in ["Quarterly report", "naïve café", "Second point", "£12"] { XCTAssertTrue(try text(pdf).contains(part), "\(format): \(part)") }
        }
    }

    func testSpreadsheets() throws {
        try requireOffice()
        let cells = (1...30).map { """
            <table:table-row><table:table-cell office:value-type="string"><text:p>Item \($0)</text:p></table:table-cell>\
            <table:table-cell office:value-type="float" office:value="\($0 * 3)"/><table:table-cell table:formula="of:=[.B\($0)]*2" office:value-type="float" office:value="\($0 * 6)"/></table:table-row>
            """ }.joined()
        let source = try write("""
            <?xml version="1.0"?><office:document \(Self.odf) office:mimetype="application/vnd.oasis.opendocument.spreadsheet"><office:body><office:spreadsheet>
            <table:table table:name="Budget">\(cells)</table:table><table:table table:name="Two"><table:table-row><table:table-cell office:value-type="string"><text:p>Second sheet</text:p></table:table-cell></table:table-row></table:table>
            </office:spreadsheet></office:body></office:document>
            """, "budget.fods")
        try officeSamples(from: source, to: ["xlsx", "xls", "ods"])
        for format in ["xlsx", "xls", "ods"] {
            let pdf = try convert(folder.appendingPathComponent("budget.\(format)"))
            keep(pdf, "sheet-\(format)")
            for part in ["Item 30", "180", "Second sheet"] { XCTAssertTrue(try text(pdf).contains(part), "\(format): \(part)") }
        }
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, ["budget 2.pdf", "budget 3.pdf", "budget.pdf"])
    }

    func testPresentations() throws {
        try requireOffice()
        func slide(_ n: Int) -> String { """
            <draw:page draw:name="p\(n)" draw:master-page-name="M"><draw:frame svg:x="2cm" svg:y="1cm" svg:width="20cm" svg:height="3cm"><draw:text-box><text:p>Slide \(n) title</text:p></draw:text-box></draw:frame>\
            <draw:rect draw:style-name="blue" svg:x="3cm" svg:y="6cm" svg:width="8cm" svg:height="5cm"><text:p>Box \(n)</text:p></draw:rect></draw:page>
            """ }
        let source = try write("""
            <?xml version="1.0"?><office:document \(Self.odf) office:mimetype="application/vnd.oasis.opendocument.presentation">
            <office:automatic-styles><style:page-layout style:name="L"><style:page-layout-properties fo:page-width="28cm" fo:page-height="15.75cm"/></style:page-layout>
            <style:style style:name="blue" style:family="graphic"><style:graphic-properties draw:fill="solid" draw:fill-color="#3377cc"/></style:style></office:automatic-styles>
            <office:master-styles><style:master-page style:name="M" style:page-layout-name="L"/></office:master-styles>
            <office:body><office:presentation>\(slide(1))\(slide(2))</office:presentation></office:body></office:document>
            """, "talk.fodp")
        try officeSamples(from: source, to: ["pptx", "ppt", "odp"])
        for format in ["pptx", "ppt", "odp"] {
            let pdf = try convert(folder.appendingPathComponent("talk.\(format)"))
            keep(pdf, "slides-\(format)")
            XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 2, format)
            for part in ["Slide 1 title", "Box 2"] { XCTAssertTrue(try text(pdf).contains(part), "\(format): \(part)") }
        }
    }

    /// Written by hand, so neither LibreOffice nor Apple shaped them to its own liking.
    func testHandWrittenOfficeFiles() throws {
        try requireOffice()
        for (name, parts, expected) in [
            ("sample.docx", OfficeSamples.docx, ["Project summary", "Revenue", "£1,250", "Second page"]),
            ("sample.xlsx", OfficeSamples.xlsx, ["Item", "Notebook", "£12.50", "£37.50"]),
            ("sample.pptx", OfficeSamples.pptx, ["Quarterly results", "Up by 12%", "Blue box"]),
        ] {
            let source = folder.appendingPathComponent("parts \(name)")
            for (path, contents) in parts {
                let file = source.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents.write(to: file)
            }
            let file = folder.appendingPathComponent(name)
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            zip.currentDirectoryURL = source
            zip.arguments = ["-qrX", file.path, "."]
            try zip.run()
            zip.waitUntilExit()
            let pdf = try convert(file)
            keep(pdf, "hand-\(file.pathExtension)")
            for part in expected { XCTAssertTrue(try text(pdf).contains(part), "\(name): \(part)") }
        }
    }

    func testDamagedOfficeFiles() throws {
        try requireOffice()
        let html = try write("<h1>Hello</h1>" + (1...300).map { "<p>Paragraph \($0) \(UUID())</p>" }.joined(), "s.html")
        for format in ["docx", "doc", "odt", "rtf"] {
            let good = folder.appendingPathComponent("good.\(format)")
            try tool("/usr/bin/textutil", ["-convert", format, "-output", good.path, html.path])
            let data = try Data(contentsOf: good)
            let cut = folder.appendingPathComponent("cut.\(format)")
            try data.prefix(data.count / 2).write(to: cut)
            let result = run(.toPDF, [cut])[0].outcome
            XCTAssertThrowsError(try result.get(), "cut \(format)")
        }
        for kind in ["docx", "doc", "pptx", "ppt", "xlsx", "xls", "odt", "ods", "odp", "rtf"] {
            expectFailure(.damaged, try write("just some words", "junk.\(kind)"))
        }
        // A real ZIP that is not a document.
        try tool("/usr/bin/zip", ["-qj", folder.appendingPathComponent("archive.zip").path, html.path])
        let fake = folder.appendingPathComponent("fake.docx")
        try FileManager.default.copyItem(at: folder.appendingPathComponent("archive.zip"), to: fake)
        XCTAssertThrowsError(try convert(fake))
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, [])
    }

    func testMissingLibreOfficeAndTimeout() throws {
        let file = try write("{\\rtf1 hello}", "a.rtf")
        let program = OfficeConverter.program, timeout = OfficeConverter.timeout
        defer { OfficeConverter.program = program; OfficeConverter.timeout = timeout }
        OfficeConverter.program = URL(fileURLWithPath: "/nowhere/soffice")
        expectFailure(.officeMissing, file)
        // A stand-in that never finishes must be stopped.
        let slow = try write("#!/bin/sh\nexec sleep 60\n", "slow.sh")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)
        OfficeConverter.program = slow
        OfficeConverter.timeout = 1
        expectFailure(.timedOut, file)
    }
}
