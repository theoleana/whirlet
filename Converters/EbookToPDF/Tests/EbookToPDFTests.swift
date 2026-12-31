import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import EbookToPDFConverter

final class EbookToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { EbookToPDFConverter.converters }

    private var parts: [String: String] {
        [
            "mimetype": "application/epub+zip",
            "META-INF/container.xml": "<?xml version=\"1.0\"?><container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\"><rootfiles><rootfile full-path=\"OEBPS/package.opf\"/></rootfiles></container>",
            "OEBPS/package.opf": """
                <?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>The Test Book</dc:title><dc:creator>Ann Author</dc:creator></metadata>
                <manifest><item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/><item id="one" href="text/chapter%20one.xhtml" media-type="application/xhtml+xml"/>
                <item id="two" href="text/two.xhtml" media-type="application/xhtml+xml"/><item id="css" href="style.css" media-type="text/css"/></manifest>
                <spine><itemref idref="nav" linear="no"/><itemref idref="one"/><itemref idref="two"/></spine></package>
                """,
            "OEBPS/nav.xhtml": "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><body><nav epub:type=\"toc\"><ol><li><a href=\"text/chapter%20one.xhtml\">Beginning</a></li><li><a href=\"text/two.xhtml#mid\">Ending</a></li></ol></nav></body></html>",
            "OEBPS/style.css": "h1 { color: rgb(200, 0, 0); }",
            "OEBPS/text/chapter one.xhtml": """
                <?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title/><link rel="stylesheet" href="../style.css"/></head>
                <body><h1><a id="top"/>Chapter One</h1><p>Zażółć first words.</p><p><img src="../images/pic.png" alt="p"/></p><p><a href="two.xhtml">Go on</a></p><script src="x.js"/><p>After the script.</p></body></html>
                """,
            "OEBPS/text/two.xhtml": "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>t</title></head><body><h1>Chapter Two</h1><p>Last words.</p></body></html>",
        ]
    }

    private func epub(_ parts: [String: String], _ name: String = "book.epub") throws -> URL {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("epub-\(UUID().uuidString)"), file = folder.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: source) }
        for (path, text) in parts {
            let target = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: target)
        }
        let images = source.appendingPathComponent("OEBPS/images")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: grainyPicture(90)).representation(using: .png, properties: [:])!.write(to: images.appendingPathComponent("pic.png"))
        try tool("/usr/bin/zip", ["-qry", file.path, "."], in: source)
        return file
    }

    private func check(_ words: String, has expected: [String], not unexpected: [String] = [], line: UInt = #line) {
        for text in expected { XCTAssertTrue(words.contains(text), "\(text) in \(words)", line: line) }
        for text in unexpected { XCTAssertFalse(words.contains(text), "\(text) in \(words)", line: line) }
    }

    func testBook() throws {
        let file = try epub(parts), pdf = try convert(file)
        keep(pdf, "ebook")
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        XCTAssertEqual(document.pageCount, 2)
        check(try XCTUnwrap(document.page(at: 0)?.string), has: ["Chapter One", "Zażółć first words.", "After the script."])
        check(try XCTUnwrap(document.page(at: 1)?.string), has: ["Chapter Two", "Last words."])
        XCTAssertEqual(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "The Test Book")
        let outline = try XCTUnwrap(document.outlineRoot)
        XCTAssertEqual((0..<outline.numberOfChildren).map { outline.child(at: $0)!.label }, ["Beginning", "Ending"])
        XCTAssertEqual(outline.child(at: 1)?.destination?.page.map(document.index), 1)
        let links = try XCTUnwrap(document.page(at: 0)).annotations.filter { $0.type == "Link" }
        XCTAssertEqual(links.count, 1)
        let jump = (links.first?.action as? PDFActionGoTo)?.destination ?? links.first?.destination
        XCTAssertEqual(jump?.page.map(document.index), 1, "the link goes to chapter two")
        XCTAssertGreaterThan(try Data(contentsOf: pdf).count, 15_000, "the picture is in it")
        XCTAssertEqual(progress.last?.text, "Laying out the pages")
    }

    func testTextSize() throws {
        let file = try epub(parts)
        let widths = try ["small", "standard", "large"].map { choice -> CGFloat in
            let url = try output(file, option: "pdf", settings: ["ebook-to-pdf/text-size": choice]).url
            keep(url, "ebook-\(choice)")
            let found = try XCTUnwrap(PDFDocument(url: url)?.findString("After the script.", withOptions: []).first)
            return found.bounds(for: found.pages[0]).width
        }
        XCTAssertEqual(widths[0] / widths[1], 0.85, accuracy: 0.05); XCTAssertEqual(widths[2] / widths[1], 1.25, accuracy: 0.05)
    }

    func testOlderContentsList() throws {
        var parts = parts
        parts["OEBPS/package.opf"] = parts["OEBPS/package.opf"]!.replacingOccurrences(of: "<item id=\"nav\" href=\"nav.xhtml\" properties=\"nav\" media-type=\"application/xhtml+xml\"/>", with: "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>")
            .replacingOccurrences(of: "<spine>", with: "<spine toc=\"ncx\">")
        parts["OEBPS/toc.ncx"] = "<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\"><navMap><navPoint><navLabel><text>Old Two</text></navLabel><content src=\"text/two.xhtml\"/></navPoint></navMap></ncx>"
        let document = try XCTUnwrap(PDFDocument(url: convert(epub(parts))))
        XCTAssertEqual(document.outlineRoot?.child(at: 0)?.label, "Old Two")
    }

    func testLockedBook() throws {
        var parts = parts
        parts["META-INF/encryption.xml"] = "<encryption xmlns:enc=\"http://www.w3.org/2001/04/xmlenc#\"><enc:EncryptedData><enc:EncryptionMethod Algorithm=\"http://www.w3.org/2001/04/xmlenc#aes128-cbc\"/></enc:EncryptedData></encryption>"
        expectFailure(.lockedBook, try epub(parts, "locked.epub"))
        parts["META-INF/encryption.xml"] = "<encryption xmlns:enc=\"http://www.w3.org/2001/04/xmlenc#\"><enc:EncryptedData><enc:EncryptionMethod Algorithm=\"http://www.idpf.org/2008/embedding\"/></enc:EncryptedData></encryption>"
        XCTAssertNoThrow(try convert(epub(parts, "fonts.epub")))
    }

    /// A book can't show other files of this Mac, nor load or run anything.
    func testStaysInsideAndOffline() throws {
        let server = try LocalServer(), address = "http://127.0.0.1:\(server.port)"
        let secret = try write("TOPSECRET", "secret.txt")
        var parts = parts
        parts["OEBPS/text/two.xhtml"] = """
            <html><head><link rel="stylesheet" href="\(address)/a.css"/></head><body><p>Shown</p><img src="\(address)/b.png"/><script>fetch("\(address)/c"); document.body.innerText = "RAN"</script>
            <iframe src="../../../../secret.txt"></iframe><iframe src="/link.txt"></iframe><iframe src="file://\(secret.path)"></iframe><iframe src="\(address)/d"></iframe></body></html>
            """
        parts["OEBPS/package.opf"] = parts["OEBPS/package.opf"]!.replacingOccurrences(of: "<spine>", with: "<spine><itemref idref=\"out\"/><itemref idref=\"link\"/>")
            .replacingOccurrences(of: "<manifest>", with: "<manifest><item id=\"out\" href=\"../../../secret.txt\"/><item id=\"link\" href=\"../link.txt\"/>")
        check(try text(convert(epub(parts))), has: ["Shown"], not: ["TOPSECRET", "RAN"])
        // With a link to a file outside, unzip may refuse the whole book. That's fine too.
        let file = try epub(parts, "linked.epub")
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.txt"), withDestinationURL: secret)
        try tool("/usr/bin/zip", ["-qy", file.path, "link.txt"], in: folder)
        if let pdf = try? convert(file) { check(try text(pdf), has: ["Shown"], not: ["TOPSECRET", "RAN"]) }
        XCTAssertEqual(server.connections, 0)
    }

    func testXMLTagsAreClosed() {
        let page = Book.page("<?xml version='1.0'?><html><head><title/></head><body><p class=\"a/b\"/><br/><a id='x' />text</body></html>", "a/b c.xhtml")
        XCTAssertTrue(page.contains("<p class=\"a/b\"></p><br/><a id='x'></a>text"), page)
        XCTAssertTrue(page.contains("<base href=\"/a/\">"), page)
        XCTAssertEqual(Book.resolve("../x%20y/z.html#q", from: "a/b/c.html"), "a/x y/z.html")
        XCTAssertEqual(Book.resolve("../../../../etc/passwd", from: "a/b.html"), "etc/passwd")
    }

    /// The simplest Kindle book: a header record and plain text.
    private func kindle(_ html: String, locked: Bool = false) -> Data {
        func big(_ value: Int, _ size: Int) -> Data { Data((0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        func join(_ parts: [Data]) -> Data { parts.reduce(Data(), +) }
        let text = Data(html.utf8), title = Data("Kindle Test".utf8), nothing = Data(repeating: 0xFF, count: 40)
        let start: [Data] = [big(1, 2), big(0, 2), big(text.count, 4), big(1, 2), big(4096, 2), big(locked ? 2 : 0, 2), big(0, 2)]
        let mobi: [Data] = [Data("MOBI".utf8), big(232, 4), big(2, 4), big(65001, 4), big(1, 4), big(6, 4), nothing, big(2, 4), big(16 + 232, 4),
                            big(title.count, 4), big(9, 4), big(0, 8), big(6, 4), nothing.prefix(4), Data(count: 232 - 100), nothing.prefix(4)]
        let header = join(start) + join(mobi) + title + Data(count: 4)
        let first = 78 + 2 * 8 + 2
        let list: [Data] = [Data("Kindle_Test".utf8), Data(count: 21 + 28), Data("BOOKMOBI".utf8), big(0, 8), big(2, 2),
                            big(first, 4), big(0, 4), big(first + header.count, 4), big(2, 4), Data(count: 2)]
        return join(list) + header + text
    }

    func testKindleBook() throws {
        let body = "<html><head></head><body><h1>Kindle chapter</h1><p>Zażółć Kindle words.</p></body></html>"
        let pdf = try convert(save(kindle(body), "k.mobi"))
        keep(pdf, "kindle")
        check(try text(pdf), has: ["Kindle chapter", "Zażółć Kindle words."])
        expectFailure(.lockedBook, try save(kindle(body, locked: true), "locked.azw3"))
    }

    func testCancel() throws {
        var parts = parts, items = "", order = ""
        for number in 1...60 {
            parts["OEBPS/c\(number).xhtml"] = "<html><head></head><body><h1>\(number)</h1></body></html>"
            items += "<item id=\"c\(number)\" href=\"c\(number).xhtml\"/>"; order += "<itemref idref=\"c\(number)\"/>"
        }
        parts["OEBPS/package.opf"] = parts["OEBPS/package.opf"]!.replacingOccurrences(of: "<manifest>", with: "<manifest>" + items).replacingOccurrences(of: "</spine>", with: order + "</spine>")
        try checkStoppingLeavesNothing([epub(parts)])
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "book.pdf")
        XCTAssertEqual(try convert(epub(parts)).lastPathComponent, "book 2.pdf")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        let whole = try Data(contentsOf: epub(parts, "whole.epub"))
        expectFailure(.empty, try save(Data(), "empty.epub"))
        expectFailure(.damaged, try write("not a book", "junk.epub"))
        expectFailure(.damaged, try save(whole.prefix(whole.count / 2), "cut.epub"))
        expectFailure(.damaged, try write(String(repeating: "junk ", count: 100), "junk.mobi"))
        expectFailure(.damaged, try epub(["mimetype": "x"], "nothing.epub"))
        let kindle = kindle("<html><body><p>Hello</p></body></html>")
        expectFailure(.damaged, try save(kindle.prefix(120), "cut.mobi"))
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
